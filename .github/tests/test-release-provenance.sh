#!/usr/bin/env bash
# Regression test for the draft-first Go binary release, its build provenance attestation, and the
# refusal to cut an immutable release again:
#
#   global/scripts/shared/release-state.sh       reads the tag's published release; an immutable
#                                                one fails the job with the one fix that exists
#   global/scripts/shared/attestation-gate.sh    decides whether the job can attest, and says why
#                                                not in a notice
#   global/scripts/shared/release-publish.sh     publishes the tag's draft once it is complete
#   global/scripts/shared/attestation-asset.sh   attaches the attestation to the release as
#                                                `attestation.jsonl`, before it is published
#   global/scripts/languages/golang/goreleaser/draft-config.sh         GoReleaser's draft config
#   global/scripts/languages/golang/goreleaser/attestation-subjects.sh the checksums to attest
#
# and their wiring in the release action, the Go binary action and `go-binary.yaml`.
#
# GitHub's immutable releases lock a release the moment it is published, assets included. The
# Go binary delivery used to publish first and upload afterwards, which that lock refuses, so it
# now creates a draft, uploads into it, attests the archives, attaches the attestation, and
# publishes last. Three classes of assertion pin that:
#
#   1. FUNCTIONAL -- each script runs against a stub `curl` on PATH that answers a scripted
#      sequence of statuses and bodies and records every request, so what is asserted is what the
#      API is told and what the step decides from what it is answered: which release is
#      published, which answers mean "immutable", "cannot attest", "already published".
#
#   2. SECURITY -- the token never reaches curl's argv (it travels in a config on stdin), and
#      every request is pinned to HTTPS.
#
#   3. STRUCTURAL -- the actions run the steps in the one order that works (read the release,
#      upload, attest, attach the attestation, publish), the attestation is never
#      `continue-on-error`, the shared workflows never ask for `id-token` or `attestations`
#      themselves (a called workflow that asks for a permission its caller did not grant fails
#      the whole run at startup), and only `go-binary.yaml` asks the release step for a draft.
set -euo pipefail

PUBLIC_REPOSITORY='public'

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STATE="$REPO_ROOT/global/scripts/shared/release-state.sh"
PUBLISH="$REPO_ROOT/global/scripts/shared/release-publish.sh"
ASSET="$REPO_ROOT/global/scripts/shared/attestation-asset.sh"
GATE="$REPO_ROOT/global/scripts/shared/attestation-gate.sh"
DRAFT_CONFIG="$REPO_ROOT/global/scripts/languages/golang/goreleaser/draft-config.sh"
SUBJECTS="$REPO_ROOT/global/scripts/languages/golang/goreleaser/attestation-subjects.sh"
TEMPLATE="$REPO_ROOT/global/scripts/languages/golang/goreleaser/.goreleaser.yaml"
RELEASE_ACTION="$REPO_ROOT/github/global/stages/40-delivery/release/action.yaml"
BINARY_ACTION="$REPO_ROOT/github/golang/stages/40-delivery/binary/action.yaml"
WORKFLOWS="$REPO_ROOT/.github/workflows"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m'

TESTS_PASSED=0
TESTS_FAILED=0

assert_true() {
  local description="$1" condition="$2"
  if eval "$condition"; then
    echo -e "${GREEN}  PASS: $description${NC}"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo -e "${RED}  FAIL: $description${NC}"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

assert_equals() {
  local description="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo -e "${GREEN}  PASS: $description${NC}"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo -e "${RED}  FAIL: $description (expected='$expected', actual='$actual')${NC}"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

WORK="$(mktemp -d)" || exit 1
trap 'rm -rf "$WORK"' EXIT

# ---------------------------------------------------------------------------------------------
# The stub. `curl` on PATH ahead of the real one: each request takes the next line of the
# answers file, `<status> <body file>` (`-` for no body); writes the body where `--output` says,
# prints the status as `--write-out '%{http_code}'` would, and exits 7 with a `000` for a
# scripted transport failure. It records argv, the config it read on stdin, and one
# `<method> <url> <data>` line per request (an upload's data is its `--data-binary @<file>`), so a
# test can count requests as well as read them.
# ---------------------------------------------------------------------------------------------
STUB_BIN="$WORK/bin"
mkdir -p "$STUB_BIN" "$WORK/bodies"
cat > "$STUB_BIN/curl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$STUB_LOG.argv"
config='' url='' data='' method='GET' output='' prev=''
for arg in "$@"; do
  case "$prev" in
    --config) [[ "$arg" == '-' ]] && config="$(cat)" ;;
    --data | --data-binary) data="$arg" ;;
    --request) method="$arg" ;;
    --output) output="$arg" ;;
  esac
  case "$arg" in
    http://*|https://*) url="$arg" ;;
  esac
  prev="$arg"
done
printf '%s\n' "$config" >> "$STUB_LOG.config"
printf '%s %s %s\n' "$method" "$url" "$data" >> "$STUB_LOG.calls"
answer="$(head -n 1 "$STUB_LOG.answers")"
tail -n +2 "$STUB_LOG.answers" > "$STUB_LOG.answers.next"
mv "$STUB_LOG.answers.next" "$STUB_LOG.answers"
if [[ -z "$answer" ]]; then
  echo 'stub curl: no answer scripted for this request' >&2
  printf '000'
  exit 7
fi
status="${answer%% *}"
body="${answer#* }"
if [[ "$status" == '000' ]]; then
  echo 'curl: (7) Failed to connect to api.example.test port 443' >&2
  printf '000'
  exit 7
fi
if [[ -n "$output" && "$body" != '-' ]]; then
  cat "$body" > "$output"
fi
printf '%s' "$status"
STUB
chmod +x "$STUB_BIN/curl"

# answers '<status> <body>' ... -- what the stub answers, one line per request, in order.
answers() {
  STUB_LOG="$WORK/stub-$RANDOM$RANDOM"
  : > "$STUB_LOG.answers"
  local line
  for line in "$@"; do
    printf '%s\n' "$line" >> "$STUB_LOG.answers"
  done
  : > "$STUB_LOG.calls"
  : > "$STUB_LOG.argv"
  : > "$STUB_LOG.config"
}

# body <name> <json> -- a response body file, by name.
body() {
  local body_name="$1" content="$2"
  printf '%s\n' "$content" > "$WORK/bodies/$body_name"
  printf '%s' "$WORK/bodies/$body_name"
}

# run_script <script> [NAME=value ...] -- runs a script under the stub in a scrubbed environment
# (a CI host has GITHUB_* set, and those are what the scripts read) that any argument may
# override. Leaves the exit code in RUN_EXIT, the combined output in $STUB_LOG.out, the requests
# in $STUB_LOG.calls and what the step wrote for later steps in $WORK/github-output.
run_script() {
  local script="$1"
  shift
  : > "$WORK/github-output"
  set +e
  env -i PATH="$STUB_BIN:$PATH" HOME="$WORK" ${LD_PRELOAD:+LD_PRELOAD="$LD_PRELOAD"} \
    GH_TOKEN='sentinel-token-7c2e' \
    GITHUB_REPOSITORY='acme/widgets' \
    GITHUB_API_URL='https://api.example.test' \
    GITHUB_SERVER_URL='https://github.example.test' \
    GITHUB_API_RETRY_DELAY='0' \
    GITHUB_OUTPUT="$WORK/github-output" \
    RUNNER_TEMP="$WORK/runner-temp" \
    SCRIPTS_DIR="$REPO_ROOT" \
    STUB_LOG="$STUB_LOG" \
    "$@" \
    sh "$script" > "$STUB_LOG.out" 2>&1
  RUN_EXIT=$?
  set -e
}

calls() { wc -l < "$STUB_LOG.calls" | tr -d ' '; }
call() { sed -n "${1}p" "$STUB_LOG.calls"; }
said() { local text="$1"; grep -q -- "$text" "$STUB_LOG.out"; }
wrote() { local line_text="$1"; grep -qx -- "$line_text" "$WORK/github-output"; }

mkdir -p "$WORK/runner-temp"

RELEASE_IMMUTABLE="$(body release-immutable '{"id":7,"tag_name":"1.2.3","draft":false,"immutable":true,"html_url":"https://github.example.test/acme/widgets/releases/tag/1.2.3"}')"
RELEASE_MUTABLE="$(body release-mutable '{"id":7,"tag_name":"1.2.3","draft":false,"immutable":false,"html_url":"https://github.example.test/acme/widgets/releases/tag/1.2.3"}')"
RELEASE_NO_FIELD="$(body release-no-field '{"id":7,"tag_name":"1.2.3","draft":false,"html_url":"https://github.example.test/acme/widgets/releases/tag/1.2.3"}')"
NOT_FOUND="$(body not-found '{"message":"Not Found","status":"404"}')"
NOT_A_RELEASE="$(body not-a-release '[]')"

echo "=== Release state: what the tag's release is, and an immutable one refused ==="

answers "404 $NOT_FOUND"
run_script "$STATE" RELEASE_TAG='1.2.3'
assert_equals "a tag with no published release exits 0" '0' "$RUN_EXIT"
assert_true "...and reports state=none, immutable=false" "wrote 'state=none' && wrote 'immutable=false'"
assert_equals "...after exactly one request" '1' "$(calls)"
assert_equals "...for the tag's release, at the API the runner names" \
  'GET https://api.example.test/repos/acme/widgets/releases/tags/1.2.3 ' "$(call 1)"
assert_true "the token travels in the config on stdin" "grep -q 'Authorization: Bearer sentinel-token-7c2e' '$STUB_LOG.config'"
assert_true "the token never reaches argv" "! grep -q 'sentinel-token-7c2e' '$STUB_LOG.argv'"
assert_true "the token is not echoed in the output" "! said 'sentinel-token-7c2e'"
assert_true "the transport is pinned to HTTPS, redirects included: the token is on the request" \
  "grep -q -- '--proto =https --proto-redir =https' '$STUB_LOG.argv'"

answers "200 $RELEASE_IMMUTABLE"
run_script "$STATE" RELEASE_TAG='1.2.3'
assert_equals "an immutable release fails the step" '1' "$RUN_EXIT"
assert_true "...as an error annotation" "said '::error::'"
assert_true "...saying it is immutable because immutable releases are enabled on this repository" \
  "said \"release '1.2.3' is immutable because immutable releases are enabled on acme/widgets\""
assert_true "...saying its tag and assets can no longer change" "said 'its tag and its assets can no longer change'"
assert_true "...saying the fix is to release a new version" "said 'The fix is to release a new version'"
assert_true "...never advising to delete the tag and re-run" "! said 'delete the tag (and its release'"
assert_true "...and reports state=published, immutable=true" "wrote 'state=published' && wrote 'immutable=true'"

answers "200 $RELEASE_MUTABLE"
run_script "$STATE" RELEASE_TAG='1.2.3'
assert_equals "a published release that is not immutable exits 0: today's flow, unchanged" '0' "$RUN_EXIT"
assert_true "...and reports state=published, immutable=false" "wrote 'state=published' && wrote 'immutable=false'"

answers "200 $RELEASE_NO_FIELD"
run_script "$STATE" RELEASE_TAG='1.2.3'
assert_equals "a release object without the field (a server with no immutable releases) is mutable" '0' "$RUN_EXIT"

answers "200 $NOT_A_RELEASE"
run_script "$STATE" RELEASE_TAG='1.2.3'
assert_equals "an answer that is not a release fails the step: immutability is unknown" '1' "$RUN_EXIT"

answers "500 -" "000 -" "404 $NOT_FOUND"
run_script "$STATE" RELEASE_TAG='1.2.3'
assert_equals "a 5xx, then a transport failure, then a 404 is a tag with no release" '0' "$RUN_EXIT"
assert_equals "...after three requests" '3' "$(calls)"

answers "502 -" "503 -" "504 -"
run_script "$STATE" RELEASE_TAG='1.2.3'
assert_equals "three 5xx in a row fail the step" '1' "$RUN_EXIT"
assert_equals "...after exactly GITHUB_API_ATTEMPTS requests" '3' "$(calls)"

answers "403 -"
run_script "$STATE" RELEASE_TAG='1.2.3'
assert_equals "403 fails the step" '1' "$RUN_EXIT"
assert_true "...naming the permission" "said 'contents: read'"
assert_equals "...and is not retried" '1' "$(calls)"

answers "301 -"
run_script "$STATE" RELEASE_TAG='1.2.3'
assert_equals "a redirect fails the step rather than being followed" '1' "$RUN_EXIT"
assert_true "...naming the rename that causes it" "said 'RENAMED'"

answers "404 $NOT_FOUND"
run_script "$STATE" RELEASE_TAG='app/1.2.3'
assert_equals "a prefixed tag holding a slash is one path segment" \
  'GET https://api.example.test/repos/acme/widgets/releases/tags/app%2F1.2.3 ' "$(call 1)"

answers "404 $NOT_FOUND"
run_script "$STATE" RELEASE_TAG=''
assert_true "an empty tag is refused before any request" "[[ $RUN_EXIT -ne 0 ]] && [[ $(calls) -eq 0 ]]"
run_script "$STATE" RELEASE_TAG='1.2.3' GH_TOKEN=''
assert_true "a missing token is refused before any request" "[[ $RUN_EXIT -ne 0 ]] && [[ $(calls) -eq 0 ]]"

# A runner without jq: the common path (no release yet) never needs it, and the path that does
# fails by name rather than reading an immutable release as an open one.
NOJQ_BIN="$WORK/nojq-bin"
mkdir -p "$NOJQ_BIN"
for tool in bash sh sed mktemp rm cat head tail tr sleep dirname realpath grep cut wc mv env; do
  if path="$(command -v "$tool")"; then
    ln -sf "$path" "$NOJQ_BIN/$tool"
  fi
done
answers "404 $NOT_FOUND"
run_script "$STATE" RELEASE_TAG='1.2.3' PATH="$STUB_BIN:$NOJQ_BIN"
assert_equals "without jq, a tag with no release still exits 0" '0' "$RUN_EXIT"
answers "200 $RELEASE_MUTABLE"
run_script "$STATE" RELEASE_TAG='1.2.3' PATH="$STUB_BIN:$NOJQ_BIN"
assert_equals "without jq, an existing release fails the step" '1' "$RUN_EXIT"
assert_true "...naming jq" "said \"'jq' is required\""

echo ""
echo "=== Release publish: the draft, published last ==="

LIST_ONE_DRAFT="$(body list-one-draft '[{"id":11,"tag_name":"1.2.3","name":"1.2.3","draft":true,"assets":[{},{},{},{},{},{},{}]},{"id":10,"tag_name":"1.2.2","name":"1.2.2","draft":false,"assets":[{}]}]')"
LIST_TWO_DRAFTS="$(body list-two-drafts '[{"id":12,"tag_name":"1.2.3","name":"1.2.3","draft":true,"assets":[]},{"id":11,"tag_name":"1.2.3","name":"1.2.3","draft":true,"assets":[{},{}]}]')"
LIST_OTHER_DRAFT="$(body list-other-draft '[{"id":13,"tag_name":"1.2.4","name":"1.2.4","draft":true,"assets":[]},{"id":10,"tag_name":"1.2.2","name":"1.2.2","draft":false,"assets":[{}]}]')"
PUBLISHED="$(body published '{"id":11,"tag_name":"1.2.3","draft":false,"immutable":false,"html_url":"https://github.example.test/acme/widgets/releases/tag/1.2.3"}')"
PUBLISHED_IMMUTABLE="$(body published-immutable '{"id":11,"tag_name":"1.2.3","draft":false,"immutable":true,"html_url":"https://github.example.test/acme/widgets/releases/tag/1.2.3"}')"
STILL_DRAFT="$(body still-draft '{"id":11,"tag_name":"1.2.3","draft":true,"immutable":false}')"
UNPROCESSABLE="$(body unprocessable '{"message":"Validation Failed"}')"

answers "200 $LIST_ONE_DRAFT" "200 $PUBLISHED"
run_script "$PUBLISH" RELEASE_TAG='1.2.3'
assert_equals "the tag's one draft is published" '0' "$RUN_EXIT"
assert_equals "...after listing the releases" \
  'GET https://api.example.test/repos/acme/widgets/releases?per_page=100&page=1 ' "$(call 1)"
assert_equals "...by setting draft=false on that release, and nothing else" \
  'PATCH https://api.example.test/repos/acme/widgets/releases/11 {"draft":false}' "$(call 2)"
assert_true "...saying how many assets it published with" "said \"Published release '1.2.3' with 7 assets\""
assert_true "...and reports its URL and that it is not immutable" \
  "wrote 'url=https://github.example.test/acme/widgets/releases/tag/1.2.3' && wrote 'immutable=false'"
assert_true "the token never reaches argv" "! grep -q 'sentinel-token-7c2e' '$STUB_LOG.argv'"

answers "200 $LIST_ONE_DRAFT" "200 $PUBLISHED_IMMUTABLE"
run_script "$PUBLISH" RELEASE_TAG='1.2.3'
assert_equals "a release that is immutable once published is a success" '0' "$RUN_EXIT"
assert_true "...reported as immutable, with the command that verifies it" \
  "wrote 'immutable=true' && said 'gh release verify 1.2.3 --repo acme/widgets'"

answers "200 $LIST_OTHER_DRAFT" "200 $PUBLISHED"
run_script "$PUBLISH" RELEASE_TAG='1.2.3'
assert_equals "no draft, and the release already published (a re-run), exits 0" '0' "$RUN_EXIT"
assert_true "...saying so" "said 'already published'"
assert_equals "...and publishes nothing" '0' "$(grep -c '^PATCH ' "$STUB_LOG.calls" || true)"

answers "200 $LIST_OTHER_DRAFT" "404 $NOT_FOUND"
run_script "$PUBLISH" RELEASE_TAG='1.2.3'
assert_equals "no draft and no release fails the step: publishing nothing is no success" '1' "$RUN_EXIT"
assert_true "...and a draft of another tag is never taken for it" "! grep -q '/releases/13' '$STUB_LOG.calls'"

answers "200 $LIST_TWO_DRAFTS"
run_script "$PUBLISH" RELEASE_TAG='1.2.3'
assert_equals "two drafts of the tag fail the step: which one is never guessed" '1' "$RUN_EXIT"
assert_true "...listing both" "said '12' && said '11'"
assert_equals "...and publishing neither" '0' "$(grep -c '^PATCH ' "$STUB_LOG.calls" || true)"

answers "200 $LIST_ONE_DRAFT" "422 $UNPROCESSABLE"
run_script "$PUBLISH" RELEASE_TAG='1.2.3'
assert_equals "a refused publication fails the step" '1' "$RUN_EXIT"
assert_true "...saying the draft and its assets are left as they are" "said 'are left as they are'"

answers "200 $LIST_ONE_DRAFT" "200 $STILL_DRAFT"
run_script "$PUBLISH" RELEASE_TAG='1.2.3'
assert_equals "a 200 that returns a release still drafted fails the step" '1' "$RUN_EXIT"

# A repository with more than a page of releases: the draft is on page 2.
jq -n '[range(100) | {id: (1000 + .), tag_name: "0.0.\(.)", name: "0.0.\(.)", draft: false, assets: []}]' > "$WORK/bodies/page-full"
answers "200 $WORK/bodies/page-full" "200 $LIST_ONE_DRAFT" "200 $PUBLISHED"
run_script "$PUBLISH" RELEASE_TAG='1.2.3'
assert_equals "a draft on the second page of releases is found" '0' "$RUN_EXIT"
assert_equals "...on page 2" 'GET https://api.example.test/repos/acme/widgets/releases?per_page=100&page=2 ' "$(call 2)"

answers "500 -" "500 -" "500 -"
run_script "$PUBLISH" RELEASE_TAG='1.2.3'
assert_equals "releases that cannot be listed fail the step" '1' "$RUN_EXIT"

echo ""
echo "=== Attestation asset: the bundle attached before the release is published ==="

# The file actions/attest writes: one Sigstore bundle on one line.
BUNDLE="$WORK/attestation.json"
printf '%s\n' '{"mediaType":"application/vnd.dev.sigstore.bundle.v0.3+json","verificationMaterial":{"certificate":{}},"dsseEnvelope":{"payload":"e30=","payloadType":"application/vnd.in-toto+json","signatures":[]}}' > "$BUNDLE"
BUNDLE_SIZE="$(wc -c < "$BUNDLE" | tr -d ' ')"
UPLOAD_11="POST https://uploads.example.test/repos/acme/widgets/releases/11/assets?name=attestation.jsonl @$BUNDLE"

ASSET_LIST_DRAFT="$(body asset-list-draft '[{"id":11,"tag_name":"1.2.3","name":"1.2.3","draft":true,"upload_url":"https://uploads.example.test/repos/acme/widgets/releases/11/assets{?name,label}","assets":[{"id":90,"name":"widgets-1.2.3-linux-amd64.tar.gz"},{"id":91,"name":"checksums.txt"}]},{"id":10,"tag_name":"1.2.2","name":"1.2.2","draft":false,"upload_url":"https://uploads.example.test/repos/acme/widgets/releases/10/assets{?name,label}","assets":[{"id":80,"name":"attestation.jsonl"}]}]')"
ASSET_LIST_DRAFT_BUNDLED="$(body asset-list-draft-bundled '[{"id":11,"tag_name":"1.2.3","name":"1.2.3","draft":true,"upload_url":"https://uploads.example.test/repos/acme/widgets/releases/11/assets{?name,label}","assets":[{"id":90,"name":"widgets-1.2.3-linux-amd64.tar.gz"},{"id":99,"name":"attestation.jsonl"}]}]')"
ASSET_LIST_TWO_DRAFTS="$(body asset-list-two-drafts '[{"id":12,"tag_name":"1.2.3","name":"1.2.3","draft":true,"upload_url":"https://uploads.example.test/repos/acme/widgets/releases/12/assets{?name,label}","assets":[]},{"id":11,"tag_name":"1.2.3","name":"1.2.3","draft":true,"upload_url":"https://uploads.example.test/repos/acme/widgets/releases/11/assets{?name,label}","assets":[{},{}]}]')"
ASSET_LIST_OTHER_DRAFT="$(body asset-list-other-draft '[{"id":13,"tag_name":"1.2.4","name":"1.2.4","draft":true,"upload_url":"https://uploads.example.test/repos/acme/widgets/releases/13/assets{?name,label}","assets":[]}]')"
ASSET_RELEASE_MUTABLE="$(body asset-release-mutable '{"id":7,"tag_name":"1.2.3","draft":false,"immutable":false,"html_url":"https://github.example.test/acme/widgets/releases/tag/1.2.3","upload_url":"https://uploads.example.test/repos/acme/widgets/releases/7/assets{?name,label}","assets":[{"id":70,"name":"widgets-1.2.3-linux-amd64.tar.gz"}]}')"
ASSET_RELEASE_IMMUTABLE="$(body asset-release-immutable '{"id":7,"tag_name":"1.2.3","draft":false,"immutable":true,"html_url":"https://github.example.test/acme/widgets/releases/tag/1.2.3","upload_url":"https://uploads.example.test/repos/acme/widgets/releases/7/assets{?name,label}","assets":[]}')"
UPLOADED="$(body uploaded '{"id":100,"name":"attestation.jsonl","state":"uploaded","size":'"$BUNDLE_SIZE"',"browser_download_url":"https://github.example.test/acme/widgets/releases/download/untagged-0a1b2c3d/attestation.jsonl"}')"
ASSETS_LANDED="$(body assets-landed '[{"id":90,"name":"widgets-1.2.3-linux-amd64.tar.gz","state":"uploaded","size":5},{"id":100,"name":"attestation.jsonl","state":"uploaded","size":'"$BUNDLE_SIZE"',"browser_download_url":"https://github.example.test/acme/widgets/releases/download/untagged-0a1b2c3d/attestation.jsonl"}]')"
ASSETS_PARTIAL="$(body assets-partial '[{"id":101,"name":"attestation.jsonl","state":"starter","size":0}]')"
ASSETS_NONE="$(body assets-none '[{"id":90,"name":"widgets-1.2.3-linux-amd64.tar.gz","state":"uploaded","size":5}]')"
posts() { grep -c '^POST ' "$STUB_LOG.calls" || true; }

answers "200 $ASSET_LIST_DRAFT" "201 $UPLOADED"
run_script "$ASSET" RELEASE_TAG='1.2.3' ATTESTATION_BUNDLE="$BUNDLE"
assert_equals "the bundle is attached to the tag's one draft" '0' "$RUN_EXIT"
assert_equals "...after listing the releases" \
  'GET https://api.example.test/repos/acme/widgets/releases?per_page=100&page=1 ' "$(call 1)"
assert_equals "...uploaded as attestation.jsonl to the draft's upload URL, its URL template dropped" "$UPLOAD_11" "$(call 2)"
assert_equals "...in two requests: nothing deleted, and another release's bundle left alone" '2' "$(calls)"
assert_true "...as bytes, not as a JSON request body" "grep -q -- '--header Content-Type: application/octet-stream' '$STUB_LOG.argv'"
assert_true "...and reports the asset's name and the URL it is downloaded from once the release is published" \
  "wrote 'name=attestation.jsonl' && wrote 'url=https://github.example.test/acme/widgets/releases/download/1.2.3/attestation.jsonl'"
assert_true "...never the draft's own untagged URL, which stops working once it is published" "! said 'untagged-0a1b2c3d' && ! grep -q 'untagged-' '$WORK/github-output'"
assert_true "...saying how to verify an archive with it, with no token" \
  "said 'gh attestation verify <archive> --bundle attestation.jsonl --repo acme/widgets --signer-workflow rios0rios0/pipelines/.github/workflows/go-binary.yaml'"
assert_true "the token travels in the config on stdin, the upload's too" \
  "[[ \"\$(grep -c 'Authorization: Bearer sentinel-token-7c2e' '$STUB_LOG.config')\" == '2' ]]"
assert_true "the token never reaches argv" "! grep -q 'sentinel-token-7c2e' '$STUB_LOG.argv'"
assert_true "every request, the upload's included, is pinned to HTTPS, redirects included" \
  "[[ \"\$(grep -c -- '--proto =https --proto-redir =https' '$STUB_LOG.argv')\" == '2' ]]"

answers "200 $ASSET_LIST_DRAFT_BUNDLED" "204 -" "201 $UPLOADED"
run_script "$ASSET" RELEASE_TAG='1.2.3' ATTESTATION_BUNDLE="$BUNDLE"
assert_equals "a bundle an earlier attempt attached is replaced" '0' "$RUN_EXIT"
assert_equals "...by deleting it first: the API refuses a second asset of one name" \
  'DELETE https://api.example.test/repos/acme/widgets/releases/assets/99 ' "$(call 2)"
assert_equals "...then uploading this run's" "$UPLOAD_11" "$(call 3)"
assert_true "...saying so" "said 'Replacing the attestation bundle an earlier attempt attached'"

answers "200 $ASSET_LIST_DRAFT" "000 -" "200 $ASSETS_LANDED"
run_script "$ASSET" RELEASE_TAG='1.2.3' ATTESTATION_BUNDLE="$BUNDLE"
assert_equals "an upload whose answer was lost, but whose bundle landed whole, is a success" '0' "$RUN_EXIT"
assert_equals "...read from the release's assets" \
  'GET https://api.example.test/repos/acme/widgets/releases/11/assets?per_page=100 ' "$(call 3)"
assert_equals "...and never uploaded twice" '1' "$(posts)"
assert_true "...reporting the URL the bundle is downloaded from" \
  "wrote 'url=https://github.example.test/acme/widgets/releases/download/1.2.3/attestation.jsonl'"

answers "200 $ASSET_LIST_DRAFT" "502 -" "200 $ASSETS_NONE" "201 $UPLOADED"
run_script "$ASSET" RELEASE_TAG='1.2.3' ATTESTATION_BUNDLE="$BUNDLE"
assert_equals "a 5xx with nothing stored is uploaded again" '0' "$RUN_EXIT"
assert_equals "...twice in all" '2' "$(posts)"

answers "200 $ASSET_LIST_DRAFT" "500 -" "200 $ASSETS_PARTIAL" "204 -" "201 $UPLOADED"
run_script "$ASSET" RELEASE_TAG='1.2.3' ATTESTATION_BUNDLE="$BUNDLE"
assert_equals "a bundle left half-stored is deleted before the next upload" '0' "$RUN_EXIT"
assert_equals "...the partial asset" 'DELETE https://api.example.test/repos/acme/widgets/releases/assets/101 ' "$(call 4)"
assert_equals "...and the upload made again" "$UPLOAD_11" "$(call 5)"
assert_true "...the retry naming the upload's answer, not the deletion's" \
  "said 'HTTP 500 uploading the attestation bundle (attempt 1 of 3)' && ! said 'HTTP 204'"

answers "200 $ASSET_LIST_DRAFT" "502 -" "200 $ASSETS_PARTIAL" "204 -" "502 -" "200 $ASSETS_PARTIAL" "204 -" \
  "502 -" "200 $ASSETS_PARTIAL" "204 -"
run_script "$ASSET" RELEASE_TAG='1.2.3' ATTESTATION_BUNDLE="$BUNDLE"
assert_equals "uploads that each leave a bundle half-stored fail the step" '1' "$RUN_EXIT"
assert_equals "...each half-stored bundle deleted" '3' "$(grep -c '^DELETE ' "$STUB_LOG.calls" || true)"
assert_true "...the error naming the last upload's answer, not the deletion's" \
  "said 'the last of 3 uploads was answered HTTP 502' && ! said 'HTTP 204'"

answers "200 $ASSET_LIST_DRAFT" "500 -" "200 $ASSETS_NONE" "500 -" "200 $ASSETS_NONE" "500 -" "200 $ASSETS_NONE"
run_script "$ASSET" RELEASE_TAG='1.2.3' ATTESTATION_BUNDLE="$BUNDLE"
assert_equals "uploads that keep failing fail the step" '1' "$RUN_EXIT"
assert_equals "...after exactly GITHUB_API_ATTEMPTS uploads" '3' "$(posts)"
assert_true "...as an error saying the release is left as it is" "said '::error::' && said 'The release is left as it is'"

answers "200 $ASSET_LIST_DRAFT" "422 $UNPROCESSABLE"
run_script "$ASSET" RELEASE_TAG='1.2.3' ATTESTATION_BUNDLE="$BUNDLE"
assert_equals "a refused upload fails the step at once" '1' "$RUN_EXIT"
assert_equals "...without trying again" '1' "$(posts)"
assert_true "...quoting GitHub's answer" "said 'Validation Failed'"

answers "200 $ASSET_LIST_OTHER_DRAFT" "200 $ASSET_RELEASE_MUTABLE" "201 $UPLOADED"
run_script "$ASSET" RELEASE_TAG='1.2.3' ATTESTATION_BUNDLE="$BUNDLE"
assert_equals "with no draft, the tag's published release that is not immutable takes the bundle" '0' "$RUN_EXIT"
assert_equals "...read by its tag" 'GET https://api.example.test/repos/acme/widgets/releases/tags/1.2.3 ' "$(call 2)"
assert_equals "...and uploaded into" \
  "POST https://uploads.example.test/repos/acme/widgets/releases/7/assets?name=attestation.jsonl @$BUNDLE" "$(call 3)"
assert_true "...and a draft of another tag is never taken for it" "! grep -q '/releases/13' '$STUB_LOG.calls'"

answers "200 $ASSET_LIST_OTHER_DRAFT" "200 $ASSET_RELEASE_IMMUTABLE"
run_script "$ASSET" RELEASE_TAG='1.2.3' ATTESTATION_BUNDLE="$BUNDLE"
assert_equals "a release published and immutable before the bundle was attached fails the step" '1' "$RUN_EXIT"
assert_true "...saying nothing can be added to it" "said 'it is immutable, so nothing can be added to it'"
assert_true "...and that its archives still verify through the API" "said \"'gh attestation verify' still verifies\""
assert_equals "...uploading nothing" '0' "$(posts)"

answers "200 $ASSET_LIST_OTHER_DRAFT" "404 $NOT_FOUND"
run_script "$ASSET" RELEASE_TAG='1.2.3' ATTESTATION_BUNDLE="$BUNDLE"
assert_equals "no draft and no release fails the step" '1' "$RUN_EXIT"
assert_equals "...uploading nothing" '0' "$(posts)"

answers "200 $ASSET_LIST_TWO_DRAFTS"
run_script "$ASSET" RELEASE_TAG='1.2.3' ATTESTATION_BUNDLE="$BUNDLE"
assert_equals "two drafts of the tag fail the step: which one is never guessed" '1' "$RUN_EXIT"
assert_true "...listing both" "said '12' && said '11'"
assert_equals "...and uploading to neither" '0' "$(posts)"

answers "500 -" "500 -" "500 -"
run_script "$ASSET" RELEASE_TAG='1.2.3' ATTESTATION_BUNDLE="$BUNDLE"
assert_equals "releases that cannot be listed fail the step" '1' "$RUN_EXIT"
assert_equals "...uploading nothing" '0' "$(posts)"

# Two bundles, one a line: what gh reads from a `.jsonl` file.
{ cat "$BUNDLE"; cat "$BUNDLE"; } > "$WORK/two-bundles.jsonl"
answers "200 $ASSET_LIST_DRAFT" "201 $UPLOADED"
run_script "$ASSET" RELEASE_TAG='1.2.3' ATTESTATION_BUNDLE="$WORK/two-bundles.jsonl"
assert_equals "a file of two bundles, one a line, is attached" '0' "$RUN_EXIT"

: > "$WORK/empty-bundle.json"
printf '%s\n' '{"hello":"world"}' > "$WORK/not-a-bundle.json"
jq . "$BUNDLE" > "$WORK/pretty-bundle.json"
printf '%s\n' 'not json' > "$WORK/garbage-bundle.json"
for bad_bundle in "no-such-bundle.json:a missing bundle" "empty-bundle.json:an empty bundle" \
  "not-a-bundle.json:JSON that is not a Sigstore bundle" \
  "pretty-bundle.json:a bundle spread over several lines, which gh cannot read as JSON Lines" \
  "garbage-bundle.json:a file that is not JSON"; do
  answers "200 $ASSET_LIST_DRAFT" "201 $UPLOADED"
  run_script "$ASSET" RELEASE_TAG='1.2.3' ATTESTATION_BUNDLE="$WORK/${bad_bundle%%:*}"
  assert_equals "${bad_bundle#*:} fails the step" '1' "$RUN_EXIT"
  assert_equals "...before any request" '0' "$(calls)"
done

answers "200 $ASSET_LIST_DRAFT" "201 $UPLOADED"
run_script "$ASSET" RELEASE_TAG='1.2.3'
assert_equals "no ATTESTATION_BUNDLE fails the step" '1' "$RUN_EXIT"
assert_true "...naming the output it comes from" "said \"'bundle-path' output\""
assert_equals "...before any request" '0' "$(calls)"

echo ""
echo "=== Attestation gate: whether this job can attest, and why not ==="

PROBE_FORBIDDEN="$(body probe-forbidden '{"message":"Resource not accessible by integration","status":"403"}')"
PROBE_INVALID="$(body probe-invalid '{"message":"Invalid request.","status":"422"}')"
REPOSITORY_PUBLIC="$(body repository-public '{"full_name":"acme/widgets","private":false,"visibility":"public"}')"
REPOSITORY_PRIVATE="$(body repository-private '{"full_name":"acme/widgets","private":true,"visibility":"private"}')"
OIDC='https://token.actions.example.test/id?api-version=2.0'

answers
run_script "$GATE" REPOSITORY_VISIBILITY='private' ACTIONS_ID_TOKEN_REQUEST_URL="$OIDC"
assert_equals "a private repository does not attest" '0' "$RUN_EXIT"
assert_true "...decided as attest=false" "wrote 'attest=false'"
assert_true "...in a notice naming the reason" "said '::notice::' && said 'is private' && said 'GitHub Enterprise Cloud'"
assert_equals "...without a request" '0' "$(calls)"

answers
run_script "$GATE" REPOSITORY_VISIBILITY='internal' ACTIONS_ID_TOKEN_REQUEST_URL="$OIDC"
assert_true "an internal repository does not attest" "[[ $RUN_EXIT -eq 0 ]] && wrote 'attest=false'"

answers
run_script "$GATE" REPOSITORY_VISIBILITY="$PUBLIC_REPOSITORY"
assert_equals "a job without an OIDC token does not attest, and does not fail" '0' "$RUN_EXIT"
assert_true "...decided as attest=false" "wrote 'attest=false'"
assert_true "...in a notice naming both grants a caller adds" \
  "said '::notice::' && said \"'id-token: write'\" && said \"'attestations: write'\""
assert_equals "...without a request" '0' "$(calls)"

answers "403 $PROBE_FORBIDDEN"
run_script "$GATE" REPOSITORY_VISIBILITY="$PUBLIC_REPOSITORY" ACTIONS_ID_TOKEN_REQUEST_URL="$OIDC"
assert_equals "an OIDC token without leave to store attestations does not attest, and does not fail" '0' "$RUN_EXIT"
assert_true "...decided as attest=false" "wrote 'attest=false'"
assert_true "...in a notice naming the HTTP 403" "said '::notice::' && said 'HTTP 403'"
assert_equals "...asked with an empty body the API cannot store" \
  'POST https://api.example.test/repos/acme/widgets/attestations {}' "$(call 1)"
assert_true "...the token kept off argv" "! grep -q 'sentinel-token-7c2e' '$STUB_LOG.argv'"

answers "422 $PROBE_INVALID"
run_script "$GATE" REPOSITORY_VISIBILITY="$PUBLIC_REPOSITORY" ACTIONS_ID_TOKEN_REQUEST_URL="$OIDC"
assert_true "a public repository whose job holds both grants attests" "[[ $RUN_EXIT -eq 0 ]] && wrote 'attest=true'"

answers "400 -"
run_script "$GATE" REPOSITORY_VISIBILITY="$PUBLIC_REPOSITORY" ACTIONS_ID_TOKEN_REQUEST_URL="$OIDC"
assert_true "a 400 to the probe is leave too: the body was refused, not the token" "wrote 'attest=true'"

answers "500 -" "500 -" "500 -"
run_script "$GATE" REPOSITORY_VISIBILITY="$PUBLIC_REPOSITORY" ACTIONS_ID_TOKEN_REQUEST_URL="$OIDC"
assert_true "a probe that says neither yes nor no attests, so a failure is the attestation step's" \
  "[[ $RUN_EXIT -eq 0 ]] && wrote 'attest=true' && said 'neither yes nor no'"

answers "200 $REPOSITORY_PUBLIC" "422 $PROBE_INVALID"
run_script "$GATE" REPOSITORY_VISIBILITY='' ACTIONS_ID_TOKEN_REQUEST_URL="$OIDC"
assert_true "a visibility missing from the event is read from the API" \
  "wrote 'attest=true' && [[ \"\$(call 1)\" == 'GET https://api.example.test/repos/acme/widgets ' ]]"

answers "200 $REPOSITORY_PRIVATE"
run_script "$GATE" REPOSITORY_VISIBILITY='' ACTIONS_ID_TOKEN_REQUEST_URL="$OIDC"
assert_true "...and a private one read there does not attest" "wrote 'attest=false'"

answers "404 $NOT_FOUND" "422 $PROBE_INVALID"
run_script "$GATE" REPOSITORY_VISIBILITY='' ACTIONS_ID_TOKEN_REQUEST_URL="$OIDC"
assert_true "a visibility that cannot be read attests: skipping would ship a release without one" \
  "[[ $RUN_EXIT -eq 0 ]] && wrote 'attest=true'"

echo ""
echo "=== Attestation subjects: GoReleaser's checksums file ==="

SUBJECTS_DIR="$WORK/subjects"
mkdir -p "$SUBJECTS_DIR/dist"
printf '%s  %s\n' \
  "$(printf 'a%.0s' $(seq 64))" 'tool-1.2.3-linux-amd64.tar.gz' \
  "$(printf 'b%.0s' $(seq 64))" 'tool-1.2.3-windows-amd64.zip' > "$SUBJECTS_DIR/dist/checksums.txt"
# The second file deliberately lacks its final newline: joined naively, its line would run into
# the next file's first line.
printf '%s  %s' "$(printf 'c%.0s' $(seq 64))" 'tool_1.2.3_manifest.json' > "$SUBJECTS_DIR/dist/extra.sha256sums"
ARTIFACTS_ONE='[{"name":"tool-1.2.3-linux-amd64.tar.gz","path":"dist/tool-1.2.3-linux-amd64.tar.gz","type":"Archive"},{"name":"checksums.txt","path":"dist/checksums.txt","type":"Checksum"}]'
ARTIFACTS_TWO='[{"name":"checksums.txt","path":"dist/checksums.txt","type":"Checksum"},{"name":"extra.sha256sums","path":"dist/extra.sha256sums","type":"Checksum"}]'

run_subjects() {
  answers
  : > "$WORK/github-output"
  set +e
  (
    cd "$SUBJECTS_DIR" || exit 1
    env -i PATH="$PATH" HOME="$WORK" RUNNER_TEMP="$WORK/runner-temp" GITHUB_OUTPUT="$WORK/github-output" "$@" \
      sh "$SUBJECTS"
  ) > "$STUB_LOG.out" 2>&1
  RUN_EXIT=$?
  set -e
}

run_subjects GORELEASER_ARTIFACTS="$ARTIFACTS_ONE"
assert_equals "one checksums file is the attestation's subjects" '0' "$RUN_EXIT"
assert_true "...handed over as it is" "wrote 'checksums=dist/checksums.txt'"
assert_true "...and listed in the log" "said 'tool-1.2.3-windows-amd64.zip'"

run_subjects GORELEASER_ARTIFACTS="$ARTIFACTS_TWO"
assert_equals "several checksums files are joined" '0' "$RUN_EXIT"
assert_true "...into one file outside the checkout" "wrote 'checksums=$WORK/runner-temp/attestation-subjects.txt'"
assert_equals "...one line per artifact, the last line of each file ended" '3' \
  "$(grep -c '^[0-9a-f]\{64\}  [^ ]*$' "$WORK/runner-temp/attestation-subjects.txt" || true)"

run_subjects GORELEASER_ARTIFACTS='[{"name":"tool.tar.gz","path":"dist/tool.tar.gz","type":"Archive"}]'
assert_equals "no checksums file fails the step: an attestation was decided and cannot be made" '1' "$RUN_EXIT"
assert_true "...saying what to change" "said 'checksum: disable: true'"

run_subjects GORELEASER_ARTIFACTS='[{"name":"gone.txt","path":"dist/gone.txt","type":"Checksum"}]'
assert_equals "a checksums file GoReleaser lists but did not write fails the step" '1' "$RUN_EXIT"

run_subjects GORELEASER_ARTIFACTS='{"not":"a list"}'
assert_equals "an artifact list that is not a list fails the step" '1' "$RUN_EXIT"

printf '%s' "$ARTIFACTS_ONE" > "$SUBJECTS_DIR/dist/artifacts.json"
run_subjects GORELEASER_ARTIFACTS=''
assert_true "without the action's output, dist/artifacts.json is read" \
  "[[ $RUN_EXIT -eq 0 ]] && wrote 'checksums=dist/checksums.txt'"

echo ""
echo "=== Draft config: GoReleaser uploads into the release step's draft ==="

# mikefarah/yq, the one the script resolves: on PATH, or the pinned release. Offline on a
# developer's machine the section is skipped; under CI it must run.
YQ=''
# shellcheck source=/dev/null
. "$REPO_ROOT/global/scripts/shared/pinned-versions.sh"
# shellcheck source=/dev/null
. "$REPO_ROOT/global/scripts/shared/verify-download.sh"
# shellcheck source=/dev/null
. "$REPO_ROOT/global/scripts/shared/resolve-yq.sh"
if resolve_yq "$WORK/yq-bin" > /dev/null 2>&1; then
  YQ_DIR="$(dirname "$YQ")"

  # new_project <name> <config file> <content> -- a git checkout holding one GoReleaser config,
  # committed, so a run that dirties the tree shows in `git status`. The commit runs no hook: a
  # developer's global core.hooksPath (a secret scanner, say) is not part of the fixture.
  mkdir -p "$WORK/no-hooks"
  new_project() {
    local project_name="$1" config_file="$2" config_text="$3"
    local dir="$WORK/projects/$project_name"
    mkdir -p "$dir/$(dirname "$config_file")"
    printf '%s\n' "$config_text" > "$dir/$config_file"
    git -C "$dir" init --quiet
    git -C "$dir" add -A
    git -C "$dir" -c user.name='fixture' -c user.email='fixture@example.test' -c commit.gpgSign=false \
      -c core.hooksPath="$WORK/no-hooks" commit --quiet -m 'fixture'
    printf '%s' "$dir"
  }

  run_draft_config() {
    local dir="$1"
    shift
    answers
    : > "$WORK/github-output"
    rm -rf "$WORK/runner-temp" && mkdir -p "$WORK/runner-temp"
    set +e
    (
      cd "$dir" || exit 1
      env -i PATH="$YQ_DIR:$PATH" HOME="$WORK" RUNNER_TEMP="$WORK/runner-temp" GITHUB_OUTPUT="$WORK/github-output" \
        SCRIPTS_DIR="$REPO_ROOT" "$@" sh "$DRAFT_CONFIG"
    ) > "$STUB_LOG.out" 2>&1
    RUN_EXIT=$?
    set -e
  }

  OUT="$WORK/runner-temp/goreleaser-draft.yaml"
  release_key() { local wanted_key="$1"; "$YQ" eval ".release.$wanted_key" "$OUT"; }
  # The configuration with the five keys this flow sets removed: equal on both sides means
  # nothing else was touched.
  without_draft_keys() {
    local config_file="$1"
    "$YQ" eval -o=json 'del(.release.draft) | del(.release.use_existing_draft) | del(.release.name_template)
      | del(.release.replace_existing_artifacts) | del(.release.replace_existing_draft)
      | (select(.release == {}) | del(.release)) // .' "$config_file"
  }

  project="$(new_project template .goreleaser.yaml "$(sed -e 's|__BINARY_NAME__|tool|g' -e 's|__BINARY_PATH__|./cmd/tool|g' "$TEMPLATE")")"
  run_draft_config "$project"
  assert_equals "the shared template's configuration is turned into a draft one" '0' "$RUN_EXIT"
  assert_equals "...that leaves the release a draft" 'true' "$(release_key draft)"
  assert_equals "...uploads into the release step's draft" 'true' "$(release_key use_existing_draft)"
  assert_equals "...finds it by the name the release step gives it, its tag" '{{ .Tag }}' "$(release_key name_template)"
  assert_equals "...replaces what a failed attempt uploaded" 'true' "$(release_key replace_existing_artifacts)"
  assert_equals "...never deletes the release step's draft" 'false' "$(release_key replace_existing_draft)"
  assert_equals "...keeps the release notes the release step wrote" 'keep-existing' "$(release_key mode)"
  assert_equals "...and changes nothing else" "$(without_draft_keys "$project/.goreleaser.yaml")" "$(without_draft_keys "$OUT")"
  assert_true "...hands GoReleaser the file through --config" "wrote 'args=--config \"$OUT\"' && wrote 'config=$OUT'"
  assert_equals "...and leaves the checkout clean: GoReleaser refuses a dirty tree" '' "$(git -C "$project" status --porcelain)"
  assert_true "...without a warning" "! said '::warning::'"

  project="$(new_project own .goreleaser.yml "version: 2
project_name: 'provider'
checksum:
  name_template: '{{ .ProjectName }}_{{ .Version }}_SHA256SUMS'
release:
  name_template: 'v{{ .Version }}'
  replace_existing_draft: true
  extra_files:
    - glob: 'terraform-registry-manifest.json'
      name_template: '{{ .ProjectName }}_{{ .Version }}_manifest.json'")"
  run_draft_config "$project"
  assert_equals "a project's own configuration is turned into a draft one" '0' "$RUN_EXIT"
  assert_equals "...whose release name is the tag, as the draft is named" '{{ .Tag }}' "$(release_key name_template)"
  assert_true "...saying the project's own release name is not applied" "said '::warning::' && said 'v{{ .Version }}'"
  assert_equals "...whose replace_existing_draft is turned off, so the draft survives" 'false' "$(release_key replace_existing_draft)"
  assert_true "...saying so" "said 'replace_existing_draft'"
  assert_equals "...and whose extra files are kept" 'terraform-registry-manifest.json' "$(release_key 'extra_files[0].glob')"
  assert_equals "...like its checksums name" '{{ .ProjectName }}_{{ .Version }}_SHA256SUMS' \
    "$("$YQ" eval '.checksum.name_template' "$OUT")"

  project="$(new_project order .config/goreleaser.yaml "version: 2
project_name: 'chosen'")"
  printf '%s\n' "version: 2
project_name: 'ignored'" > "$project/.goreleaser.yaml"
  run_draft_config "$project"
  assert_equals "the file GoReleaser itself would read is the one turned into a draft config" 'chosen' \
    "$("$YQ" eval '.project_name' "$OUT")"

  empty="$WORK/projects/empty"
  mkdir -p "$empty"
  run_draft_config "$empty"
  assert_equals "a checkout with no GoReleaser configuration fails the step" '1' "$RUN_EXIT"
else
  if [[ -n "${CI:-}" ]]; then
    echo -e "${RED}  FAIL: mikefarah/yq could not be resolved, so the draft config was not tested${NC}"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  else
    echo -e "${YELLOW}  SKIP: mikefarah/yq is not on PATH and could not be downloaded; the draft config is tested under CI${NC}"
  fi
fi

echo ""
echo "=== The actions run the steps in the one order that works ==="

# line <file> <text> -- the line number of the first line holding <text>, or 0.
line() { local document="$1" text="$2"; grep -n -F -- "$text" "$document" | head -n 1 | cut -d: -f1 || true; }
before() { local document="$1" first_text="$2" second_text="$3"; [[ -n "$(line "$document" "$first_text")" && -n "$(line "$document" "$second_text")" && "$(line "$document" "$first_text")" -lt "$(line "$document" "$second_text")" ]]; }

for script in "$STATE" "$PUBLISH" "$ASSET" "$GATE" "$DRAFT_CONFIG" "$SUBJECTS"; do
  assert_true "${script#"$REPO_ROOT"/} is executable" "[[ -x '$script' ]]"
done
assert_true "the sourced API helper is not" "[[ ! -x '$REPO_ROOT/global/scripts/shared/github-api.sh' ]]"

assert_true "the binary action reads the release before GoReleaser runs" \
  "before '$BINARY_ACTION' \"name: 'Read the release'\" \"name: 'Run GoReleaser'\""
assert_true "...with the release-state script and the tag it delivers" \
  "grep -q 'shared/release-state.sh' '$BINARY_ACTION' && grep -q 'RELEASE_TAG: \"\${{ inputs.tag_name }}\"' '$BINARY_ACTION'"
assert_true "the draft config is prepared after the project's, and only for a release not yet published" \
  "before '$BINARY_ACTION' \"name: 'Prepare GoReleaser config'\" \"name: 'Prepare the draft release config'\" && grep -q \"if: \\\"steps.release.outputs.state == 'none'\\\"\" '$BINARY_ACTION'"
assert_true "GoReleaser is handed the draft config's arguments" \
  "grep -q 'args: \"release --clean \${{ steps.draft.outputs.args }}\"' '$BINARY_ACTION'"
assert_true "the archives are attested after GoReleaser uploads them" \
  "before '$BINARY_ACTION' \"name: 'Run GoReleaser'\" \"name: 'Attest build provenance'\""
assert_true "...and before the release is published" \
  "before '$BINARY_ACTION' \"name: 'Attest build provenance'\" \"name: 'Publish the release'\""
assert_true "the attestation is attached to the release after it is made" \
  "before '$BINARY_ACTION' \"name: 'Attest build provenance'\" \"name: 'Attach the attestation bundle'\""
assert_true "...and before the release is published: an immutable release refuses every upload" \
  "before '$BINARY_ACTION' \"name: 'Attach the attestation bundle'\" \"name: 'Publish the release'\""
awk "/name: 'Attach the attestation bundle'/,/GH_TOKEN:/" "$BINARY_ACTION" > "$WORK/attach-step"
assert_true "...with the attestation-asset script" "grep -q 'shared/attestation-asset.sh' '$WORK/attach-step'"
assert_true "...handed the bundle actions/attest wrote, read from the attestation step's id" \
  "grep -q 'ATTESTATION_BUNDLE: \"\${{ steps.attest.outputs.bundle-path }}\"' '$WORK/attach-step' && awk \"/name: 'Attest build provenance'/,/uses:/\" '$BINARY_ACTION' | grep -q \"id: 'attest'\""
assert_true "...and the tag it delivers" "grep -q 'RELEASE_TAG: \"\${{ inputs.tag_name }}\"' '$WORK/attach-step'"
assert_true "the attestation is actions/attest, pinned to a commit with its version" \
  "grep -Eq \"uses: 'actions/attest@[0-9a-f]{40}' # v[0-9]+\\.[0-9]+\\.[0-9]+\" '$BINARY_ACTION'"
assert_true "...taking its subjects from GoReleaser's checksums" \
  "grep -q 'subject-checksums: \"\${{ steps.subjects.outputs.checksums }}\"' '$BINARY_ACTION'"
assert_equals "...and runs, like the subjects step and the bundle's attachment, only where the gate decided the job can attest" '3' \
  "$(grep -c "if: \"steps.attestation.outputs.attest == 'true'\"" "$BINARY_ACTION")"
assert_true "the gate is handed the repository's visibility from the event" \
  "grep -q 'REPOSITORY_VISIBILITY: \"\${{ github.event.repository.visibility }}\"' '$BINARY_ACTION'"
assert_true "no step of the binary action is continue-on-error: an attestation failure is a failure" \
  "! grep -Eq '^[[:space:]]*continue-on-error:' '$BINARY_ACTION'"
assert_equals "the release is published only when it was not published already" '2' \
  "$(grep -c "if: \"steps.release.outputs.state == 'none'\"" "$BINARY_ACTION")"

section_of() {
  local document="$1" indent="$2" wanted_key="$3"
  awk -v ind="$indent" -v key="$wanted_key" '
    { match($0, /^ */); depth = RLENGTH }
    !p && depth == ind && $0 == sprintf("%" ind "s", "") key ":" { p = 1; print; next }
    p && depth <= ind && $0 ~ /^ *[A-Za-z_-]+:$/ { exit }
    p { print }
  ' "$document"
}
section_of "$RELEASE_ACTION" 2 draft > "$WORK/draft-input"
assert_true "the release action declares a 'draft' input" "[[ -s '$WORK/draft-input' ]]"
assert_true "...that defaults to 'false': every other caller still publishes here" "grep -q \"default: 'false'\" '$WORK/draft-input'"
assert_true "...and hands it to the release it creates" "grep -q \"draft: \\\"\\\${{ inputs.draft == 'true' }}\\\"\" '$RELEASE_ACTION'"
assert_true "the release action checks the release before it creates the tag" \
  "before '$RELEASE_ACTION' \"name: 'Check Release'\" \"name: 'Create Tag'\""
assert_true "...with the scripts fetched first" "before '$RELEASE_ACTION' \"name: 'Get Scripts'\" \"name: 'Check Release'\""
assert_true "...on branch and tag refs alike: a dispatch on an immutable release's tag is refused too" \
  "awk \"/name: 'Check Release'/,/^      if:/\" '$RELEASE_ACTION' | grep -q \"if: \\\"steps.extract.outputs.skip_release != 'true'\\\"\$\""
assert_true "...for the tag it would cut, prefix included" \
  "awk \"/name: 'Check Release'/,/^      if:/\" '$RELEASE_ACTION' | grep -q 'RELEASE_TAG: \"\${{ inputs.tag_prefix }}\${{ steps.extract.outputs.tag_name }}\"'"

assert_true "go-binary.yaml asks the release step for a draft" \
  "awk '/^  delivery-release:/,/^  delivery-binary:/' '$WORKFLOWS/go-binary.yaml' | grep -q \"draft: 'true'\""
others="$(grep -l -E "^[[:space:]]+draft: " "$WORKFLOWS"/*.yaml | grep -v '/go-binary.yaml$' || true)"
assert_equals "...and no other workflow does: they attach nothing to their release" '' "$others"
for workflow in go-binary.yaml go.yaml; do
  assert_true "$workflow asks for neither id-token nor attestations: its caller grants them" \
    "! grep -Eq '^[[:space:]]+(id-token|attestations):' '$WORKFLOWS/$workflow'"
done
assert_true "go-binary.yaml documents both grants for its callers" \
  "grep -q \"#     id-token: 'write' # delivery-binary\" '$WORKFLOWS/go-binary.yaml' && grep -q \"#     attestations: 'write' # delivery-binary\" '$WORKFLOWS/go-binary.yaml'"

echo ""
echo "Passed: $TESTS_PASSED"
echo "Failed: $TESTS_FAILED"
[[ $TESTS_FAILED -eq 0 ]]
