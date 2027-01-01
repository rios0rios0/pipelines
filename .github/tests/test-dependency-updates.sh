#!/usr/bin/env bash
# shellcheck disable=SC2016  # single-quoted `${...}` and backticks are the expected TEXT, never expansions
set -e

# Validate the dependency-update tool's wiring.
#
# WHY THIS EXISTS
#
# The tool's BEHAVIOUR -- discovery, the security policy, `--apply`, `verify`,
# `guard` -- is covered by the Go tests beside the code (`make
# test-go-helpers`), which drive the real command line against fixture
# upstreams and in-memory doubles. What those tests cannot see is how the tool
# is reached and wired, and every way THAT goes wrong is silent:
#
#   - a `run.sh` that no longer builds or runs the tool from a checkout leaves
#     the scheduled job failing as "lookup error" rather than as a broken script;
#   - a mode that cleans the wrong report directory deletes the pull request
#     body the next workflow step opens the pull request from;
#   - a workflow step that drops a security property -- credentials persisted
#     for the updater, a verification that no longer fails the check, a guard
#     that no longer runs -- keeps every job green while the gate is gone.
#
# Nothing here needs the network or Python: fixtures are static JSON, and the
# tool is built by `run.sh` exactly as a runner builds it.

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RUN="$SCRIPTS_DIR/global/scripts/tools/dependency-updates/run.sh"
WORKFLOW="$SCRIPTS_DIR/.github/workflows/dependency-updates.yaml"
VERIFY_WORKFLOW="$SCRIPTS_DIR/.github/workflows/dependency-updates-verify.yaml"
PIPELINE_WORKFLOW="$SCRIPTS_DIR/.github/workflows/default.yaml"

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'
TESTS_PASSED=0
TESTS_FAILED=0

pass() { echo -e "${GREEN}  PASS: $1${NC}"; TESTS_PASSED=$((TESTS_PASSED + 1)); }
fail() { echo -e "${RED}  FAIL: $1${NC}"; [[ -n "${2:-}" ]] && echo "        $2"; TESTS_FAILED=$((TESTS_FAILED + 1)); }

assert_eq() {
  local description="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then pass "$description"
  else fail "$description" "expected '$expected', got '$actual'"; fi
}

assert_contains() {
  local description="$1" haystack="$2" needle="$3"
  if [[ "$haystack" == *"$needle"* ]]; then pass "$description"
  else fail "$description" "missing '$needle'"; fi
}

assert_not_contains() {
  local description="$1" haystack="$2" needle="$3"
  if [[ "$haystack" != *"$needle"* ]]; then pass "$description"
  else fail "$description" "unexpectedly found '$needle'"; fi
}

WORK="$(mktemp -d)" || exit 1
trap 'rm -rf "$WORK"' EXIT
# The tool confines `--report` and `--fixture` to the working directory, so the
# suite runs from inside its sandbox, as a job runs from its workspace.
cd "$WORK" || exit 1

DIGEST_A="$(printf 'a%.0s' $(seq 64))"
mkdir -p repo/global/scripts/shared repo/.github/workflows
cat > repo/global/scripts/shared/pinned-versions.sh <<'EOS'
# upstream: pypi examplepkg
EXAMPLEPKG_SPEC="${EXAMPLEPKG_SPEC:-examplepkg==2.0.0}"
EOS
cat > repo/.github/workflows/ci.yaml <<EOS
jobs:
  build:
    container:
      image: 'someimage:1.0@sha256:${DIGEST_A}'
EOS
cat > fixture.json <<EOS
{
  "osv:*": [],
  "pypi:examplepkg": "2.0.0",
  "image:someimage:1.0@sha256:${DIGEST_A}": "sha256:${DIGEST_A}"
}
EOS

echo "=========================================="
echo "Dependency update tool wiring"
echo "=========================================="
echo ""

# --------------------------------------------------------------------------- #
echo "1. run.sh builds the tool from its checkout and runs it"
# --------------------------------------------------------------------------- #
set +e
OUT="$("$RUN" --repo-dir repo --fixture fixture.json 2>&1)"; STATUS=$?
set -e
assert_eq "a repository whose pins are current exits 0" "0" "$STATUS"
assert_contains "and says so" "$OUT" "Every pinned dependency is current"
assert_contains "after checking both pins" "$OUT" "Checking 2 pinned dependencies"
if [[ -f build/reports/dependency-updates/dependency-updates.json ]]; then
  pass "the reports land under build/reports/dependency-updates"
else
  fail "the reports land under build/reports/dependency-updates"
fi
if [[ -x "$RUN" ]]; then pass "run.sh is executable"; else fail "run.sh is executable"; fi
echo ""

# --------------------------------------------------------------------------- #
echo "2. Each mode keeps to its own reports"
# --------------------------------------------------------------------------- #
# The workflow opens the pull request from the check's reports in the step
# AFTER the guard runs; a guard that cleaned them would open nothing.
set +e
"$RUN" guard --repository 'owner/repo' > /dev/null 2>&1
set -e
if [[ -f build/reports/dependency-updates/dependency-updates.json ]]; then
  pass "the guard leaves the check's reports alone"
else
  fail "the guard leaves the check's reports alone"
fi
cp -R repo base
set +e
OUT="$("$RUN" verify --base-dir base --repo-dir repo --fixture fixture.json 2>&1)"; STATUS=$?
set -e
assert_eq "verifying a pull request that moves no pin exits 0" "0" "$STATUS"
assert_contains "and says there was nothing to verify" "$OUT" "nothing to verify"
assert_not_contains "a fixture run installs no scanner -- the fixture answers the scans" "$OUT" "OSV-Scanner"
assert_contains "while a real run hands the command the pinned installer" "$(cat "$RUN")" "osv-scanner/install.sh"
assert_eq "verify writes into its own report directory" "0" \
  "$(cat build/reports/dependency-updates-verify/changes.txt 2>/dev/null || echo missing)"
if [[ -f build/reports/dependency-updates/dependency-updates.json ]]; then
  pass "and leaves the check's reports alone"
else
  fail "and leaves the check's reports alone"
fi
# The verification is a required check on EVERY pull request, so one that
# moves no pin must not depend on anything outside the runner: a lookup there
# would block every pull request while the advisory database is down. This run
# is live -- no fixture -- with every connection sent to a proxy that refuses
# it and a HOME with no scanner in it, so any lookup fails the run and any
# install leaves a binary behind. The build itself needs no network.
mkdir -p offline-home
set +e
OUT="$(env -u NO_PROXY -u no_proxy HOME="$WORK/offline-home" \
  GOCACHE="$(go env GOCACHE)" GOMODCACHE="$(go env GOMODCACHE)" GOPATH="$(go env GOPATH)" \
  HTTPS_PROXY=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 \
  "$RUN" verify --base-dir base --repo-dir repo 2>&1)"; STATUS=$?
set -e
assert_eq "a live verify of a pull request that moves no pin passes with the network refused" "0" "$STATUS"
assert_contains "and says there was nothing to verify" "$OUT" "nothing to verify"
if [[ -e "$WORK/offline-home/.local/bin/osv-scanner" ]]; then
  fail "and installs no scanner -- one is installed only when an image needs scanning"
else
  pass "and installs no scanner -- one is installed only when an image needs scanning"
fi
echo ""

# --------------------------------------------------------------------------- #
echo "3. No Python is left in the tool"
# --------------------------------------------------------------------------- #
PYTHON_FILES="$(find "$SCRIPTS_DIR/global/scripts/tools/dependency-updates" -name '*.py' 2>/dev/null)"
assert_eq "the tool ships no Python" "" "$PYTHON_FILES"
assert_not_contains "the scheduled workflow runs no Python" "$(cat "$WORKFLOW")" "python3"
assert_not_contains "the verification workflow runs no Python" "$(cat "$VERIFY_WORKFLOW")" "python3"
echo ""

# --------------------------------------------------------------------------- #
echo "4. The scheduled workflow opens a pull request, safely"
# --------------------------------------------------------------------------- #
SCHEDULED="$(cat "$WORKFLOW")"
assert_eq "it runs twice a week" "2" "$(grep -c "cron:" "$WORKFLOW")"
assert_eq "on Sunday and Thursday, never on Monday, when AutoBump opens the version bumps" \
  "0 6 * * 0,0 6 * * 4" "$(sed -n "s/^ *- cron: '\(.*\)'$/\1/p" "$WORKFLOW" | paste -sd, -)"
assert_contains "it applies the updates" "$SCHEDULED" "args='--apply'"
assert_contains "it provisions Go to build the tool" "$SCHEDULED" "actions/setup-go@"
assert_contains "the job may push the update branch" "$SCHEDULED" "contents: 'write'"
assert_contains "and open the pull request" "$SCHEDULED" "pull-requests: 'write'"
assert_contains "through a SHA-pinned create-pull-request" "$SCHEDULED" "peter-evans/create-pull-request@"
assert_contains "the optional signing key is a declared secret" "$SCHEDULED" "dependency_updates_signing_key:"
assert_contains "which reaches the signing step through the environment" "$SCHEDULED" \
  'DEPENDENCY_UPDATES_SIGNING_KEY: "${{ secrets.dependency_updates_signing_key }}"'
assert_contains "signing.sh decides how the commit is signed" "$SCHEDULED" \
  '"$GITHUB_WORKSPACE/.pipelines/global/scripts/tools/dependency-updates/signing.sh" \'
assert_contains "and keeps the key outside the checkout the action commits" "$SCHEDULED" \
  '"$GITHUB_WORKSPACE/repository" "$RUNNER_TEMP/dependency-updates-signing" >> "$GITHUB_OUTPUT"'
assert_contains "the action signs as that step decided" "$SCHEDULED" \
  'sign-commits: "${{ steps.signing.outputs.sign-commits }}"'
assert_contains "and names the committer it decided" "$SCHEDULED" \
  'committer: "${{ steps.signing.outputs.committer }}"'
assert_contains "and the author" "$SCHEDULED" 'author: "${{ steps.signing.outputs.author }}"'
SIGNING_LINE="$(grep -n "name: 'Prepare the commit signature'" "$WORKFLOW" | cut -d: -f1)"
PULL_REQUEST_LINE="$(grep -n "name: 'Open or update the pull request'" "$WORKFLOW" | cut -d: -f1)"
if [[ -n "$SIGNING_LINE" && -n "$PULL_REQUEST_LINE" && "$SIGNING_LINE" -lt "$PULL_REQUEST_LINE" ]]; then
  pass "the signature is prepared before the pull request step commits"
else
  fail "the signature is prepared before the pull request step commits" \
    "signing step at line '${SIGNING_LINE}', pull request step at line '${PULL_REQUEST_LINE}'"
fi
assert_eq "and under the same condition, so the outputs exist whenever that step runs" "2" \
  "$(grep -cF "if: \"steps.mode.outputs.mode == 'pull-request' && steps.check.outputs.status != '2' && steps.guard.outputs.proceed == 'true'\"" "$WORKFLOW")"
assert_contains "built only from the scanned repository's own checkout" "$SCHEDULED" "path: 'repository'"
assert_contains "after the guard has had its say" "$SCHEDULED" "run.sh\" guard"
assert_eq "neither checkout leaves credentials behind for the updater" "2" \
  "$(grep -c "persist-credentials: false" <<< "$SCHEDULED")"
assert_contains "a failed lookup leaves the pull request alone" "$SCHEDULED" \
  "steps.check.outputs.status != '2' && steps.guard.outputs.proceed == 'true'"
assert_contains "and still fails the job" "$SCHEDULED" "advisory database could not be reached"
assert_contains "a known vulnerability in a pin in use keeps the job red" "$SCHEDULED" "has a known vulnerability"
assert_contains "the optional token is a declared secret" "$SCHEDULED" "dependency_updates_token:"
echo ""

# --------------------------------------------------------------------------- #
echo "5. The verification workflow is a gate on every pull request"
# --------------------------------------------------------------------------- #
VERIFY="$(cat "$VERIFY_WORKFLOW")"
PIPELINE="$(cat "$PIPELINE_WORKFLOW")"
assert_contains "this repository's pipeline calls it" "$PIPELINE" "uses: './.github/workflows/dependency-updates-verify.yaml'"
assert_contains "on pull requests" "$VERIFY" "github.event_name == 'pull_request'"
assert_not_contains "with no path filter, so a required check always reports" "$VERIFY$PIPELINE" "paths:"
assert_contains "and can be called by a consumer" "$VERIFY" "workflow_call:"
assert_contains "it checks out the pull request's base" "$VERIFY" "github.event.pull_request.base.sha"
assert_contains "and proves the diff between the two" "$VERIFY" "run.sh\" verify"
assert_eq "no checkout leaves credentials behind" "3" "$(grep -c "persist-credentials: false" <<< "$VERIFY")"
assert_contains "it reads the repository and nothing more" "$VERIFY" "contents: 'read'"
assert_contains "it fails the check when verification fails" "$VERIFY" "steps.verify.outputs.status != '0'"
assert_contains "the proof is posted where the reviewer reads" "$VERIFY" "marocchino/sticky-pull-request-comment@"
assert_contains "only on a pull request that moves a pin" "$VERIFY" "steps.verify.outputs.changes != '0'"
echo ""

# --------------------------------------------------------------------------- #
echo "6. The pull request's commit is signed by the token's owner"
# --------------------------------------------------------------------------- #
# `create-pull-request` never signs a personal access token's commits, so a rule
# requiring signed commits held every pull request the scheduled job opened.
# `signing.sh` signs them with the owner's SSH key instead. A stub `gh` plays the
# GitHub API: the token's owner, and the signing keys GitHub lists for them. The
# keys are generated here and never leave this directory.
SIGNING="$SCRIPTS_DIR/global/scripts/tools/dependency-updates/signing.sh"
SIGN_WORK="$WORK/signing"
# The token's stand-in. The stub reads it from its environment, so it can tell
# where the token arrived without the suite repeating the value.
FIXTURE_TOKEN='fixture-token-placeholder'
export FIXTURE_TOKEN
mkdir -p "$SIGN_WORK/bin"
ssh-keygen -q -t ed25519 -N '' -C 'fixture owner' -f "$SIGN_WORK/owner_key"
ssh-keygen -q -t ed25519 -N '' -C 'fixture stranger' -f "$SIGN_WORK/stranger_key"
ssh-keygen -q -t ed25519 -N 'fixture-passphrase' -f "$SIGN_WORK/locked_key"
cat > "$SIGN_WORK/bin/gh" << 'STUB'
#!/usr/bin/env bash
# The token must arrive in the environment, never on the command line.
[[ "${GH_TOKEN:-}" == "${FIXTURE_TOKEN:?}" ]] || { echo "gh stub: GH_TOKEN is not the token" >&2; exit 1; }
for argument in "$@"; do
  [[ "$argument" == *"$FIXTURE_TOKEN"* ]] && { echo "gh stub: the token is on the command line" >&2; exit 1; }
done
# A gateway error answers with its HTML page on stdout, as `gh api` prints an
# error's body, and a non-zero exit: once, when FIXTURE_FAIL_ONCE names a file
# that does not exist yet.
if [[ -n "${FIXTURE_FAIL_ONCE:-}" && ! -e "$FIXTURE_FAIL_ONCE" ]]; then
  : > "$FIXTURE_FAIL_ONCE"
  echo '<html><body><h1>502 Bad Gateway</h1></body></html>'
  echo "gh: HTTP 502" >&2
  exit 1
fi
case "$*" in
  'api user') printf '{"login":"fixture-bot","id":42,"name":%s}\n' "${FIXTURE_NAME:-\"Fixture Bot\"}" ;;
  'api users/fixture-bot/ssh_signing_keys?per_page=100')
    printf '[{"id":1,"key":"%s"}]\n' "$(cut -d' ' -f1,2 "$FIXTURE_REGISTERED")" ;;
  *) echo "gh stub: unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$SIGN_WORK/bin/gh"

# run_signing <case> <token> <key>: a fresh repository per case; the script's
# stdout lands in <case>/out, its stderr in <case>/err, its status in STATUS.
run_signing() {
  local case_name="$1" token="$2" signing_key="$3"
  local case_dir="$SIGN_WORK/$case_name"
  mkdir -p "$case_dir/repository"
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$case_dir/repository" init -q
  STATUS=0
  PATH="$SIGN_WORK/bin:$PATH" GITHUB_ACTOR='fixture-actor' GITHUB_ACTOR_ID='7' SIGNING_RETRY_DELAY=0 \
    DEPENDENCY_UPDATES_TOKEN="$token" DEPENDENCY_UPDATES_SIGNING_KEY="$signing_key" \
    "$SIGNING" "$case_dir/repository" "${KEY_DIR:-$case_dir/key}" > "$case_dir/out" 2> "$case_dir/err" || STATUS=$?
}
FIXTURE_REGISTERED="$SIGN_WORK/owner_key.pub"
export FIXTURE_REGISTERED
OWNER="Fixture Bot <42+fixture-bot@users.noreply.github.com>"
DEFAULT_COMMITTER='committer=github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com>'

run_signing job-token '' ''
assert_eq "the job's own token: the script succeeds" "0" "$STATUS"
assert_contains "and GitHub signs the commit" "$(cat "$SIGN_WORK/job-token/out")" "sign-commits=true"
assert_contains "under the action's default committer" "$(cat "$SIGN_WORK/job-token/out")" "$DEFAULT_COMMITTER"
assert_contains "and author, which it parses even then" "$(cat "$SIGN_WORK/job-token/out")" \
  "author=fixture-actor <7+fixture-actor@users.noreply.github.com>"

run_signing token-without-key "$FIXTURE_TOKEN" ''
assert_eq "a token without a key: the script succeeds" "0" "$STATUS"
assert_contains "and leaves the commit to the API, as before" "$(cat "$SIGN_WORK/token-without-key/out")" "sign-commits=true"
assert_contains "saying the commit is unsigned and how to sign it" "$(cat "$SIGN_WORK/token-without-key/err")" \
  "Pass 'dependency_updates_signing_key'"

run_signing key-without-token '' "$(cat "$SIGN_WORK/owner_key")"
assert_contains "a key without a token is ignored" "$(cat "$SIGN_WORK/key-without-token/out")" "sign-commits=true"
assert_contains "with a warning" "$(cat "$SIGN_WORK/key-without-token/err")" "::warning::"
assert_eq "and configures no signing" "" "$(git -C "$SIGN_WORK/key-without-token/repository" config --local --get gpg.format || true)"

# A secret pasted on Windows: carriage returns, and no newline after the last line.
run_signing owner-key "$FIXTURE_TOKEN" "$(awk '{ printf "%s\r\n", $0 }' "$SIGN_WORK/owner_key")"
OWNER_OUT="$(cat "$SIGN_WORK/owner-key/out")"
assert_eq "the owner's key, pasted with CRLF: the script succeeds" "0" "$STATUS"
assert_contains "the action commits through git" "$OWNER_OUT" "sign-commits=false"
assert_contains "as the owner, at the no-reply address GitHub verifies against" "$OWNER_OUT" "committer=$OWNER"
assert_contains "who is the author too" "$OWNER_OUT" "author=$OWNER"
assert_eq "and nothing else reaches the step's outputs" "3" "$(wc -l < "$SIGN_WORK/owner-key/out" | tr -d ' ')"
assert_eq "the key sits outside the repository, readable by its owner alone" "$SIGN_WORK/owner-key/key/signing_key" \
  "$(find "$SIGN_WORK/owner-key/key/signing_key" -perm 600 2> /dev/null)"
assert_eq "git signs with it" "ssh $SIGN_WORK/owner-key/key/signing_key true" \
  "$(git -C "$SIGN_WORK/owner-key/repository" config --local --get gpg.format) $(git -C "$SIGN_WORK/owner-key/repository" config --local --get user.signingkey) $(git -C "$SIGN_WORK/owner-key/repository" config --local --get commit.gpgsign)"
# The commit the action makes: its identity in `-c` options, as `git commit` is run there.
# Away from the global configuration and hooks of whoever runs this suite.
GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$SIGN_WORK/owner-key/repository" -c author.name='Fixture Bot' -c author.email='42+fixture-bot@users.noreply.github.com' \
  -c committer.name='Fixture Bot' -c committer.email='42+fixture-bot@users.noreply.github.com' \
  commit -q --no-verify --allow-empty -m 'chore(deps): fixture' > /dev/null 2>&1 || true
printf '42+fixture-bot@users.noreply.github.com %s\n' "$(cut -d' ' -f1,2 "$SIGN_WORK/owner_key.pub")" > "$SIGN_WORK/allowed_signers"
if GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$SIGN_WORK/owner-key/repository" -c gpg.ssh.allowedSignersFile="$SIGN_WORK/allowed_signers" \
  verify-commit HEAD > /dev/null 2>&1; then
  pass "the commit made there carries the owner's verifiable signature"
else
  fail "the commit made there carries the owner's verifiable signature"
fi
assert_eq "and the key is not among the files the action would commit" "" \
  "$(git -C "$SIGN_WORK/owner-key/repository" status --porcelain --untracked-files=all)"

FIXTURE_REGISTERED="$SIGN_WORK/stranger_key.pub" run_signing stranger-key "$FIXTURE_TOKEN" "$(cat "$SIGN_WORK/owner_key")"
assert_eq "a key the owner never registered fails the step" "1" "$STATUS"
assert_contains "naming the owner it is not a signing key of" "$(cat "$SIGN_WORK/stranger-key/err")" \
  "is not a signing key of 'fixture-bot'"
assert_eq "and takes the key with it" "" "$(find "$SIGN_WORK/stranger-key/key" -type f 2> /dev/null)"
assert_eq "and configures no signing" "" "$(git -C "$SIGN_WORK/stranger-key/repository" config --local --get gpg.format || true)"

run_signing not-a-key "$FIXTURE_TOKEN" 'fixture-key-placeholder'
assert_eq "a value that is no private key fails the step" "1" "$STATUS"
assert_contains "saying what to store" "$(cat "$SIGN_WORK/not-a-key/err")" "is not a passphrase-free OpenSSH private key"

run_signing locked-key "$FIXTURE_TOKEN" "$(cat "$SIGN_WORK/locked_key")"
assert_eq "a key behind a passphrase fails rather than prompting" "1" "$STATUS"

KEY_DIR="$SIGN_WORK/key-inside/repository/.signing" run_signing key-inside "$FIXTURE_TOKEN" "$(cat "$SIGN_WORK/owner_key")"
assert_eq "a key directory inside the repository is refused" "1" "$STATUS"
assert_contains "because the action would commit the key" "$(cat "$SIGN_WORK/key-inside/err")" "inside the repository"
assert_eq "and nothing is written there" "" "$(find "$SIGN_WORK/key-inside/repository/.signing" -type f 2> /dev/null)"

FIXTURE_NAME='"Evil <evil@example.com>"' run_signing odd-name "$FIXTURE_TOKEN" "$(cat "$SIGN_WORK/owner_key")"
assert_contains "a display name the action could misread gives way to the login" "$(cat "$SIGN_WORK/odd-name/out")" \
  "committer=fixture-bot <42+fixture-bot@users.noreply.github.com>"
FIXTURE_NAME='null' run_signing no-name "$FIXTURE_TOKEN" "$(cat "$SIGN_WORK/owner_key")"
assert_contains "and so does no display name at all" "$(cat "$SIGN_WORK/no-name/out")" \
  "committer=fixture-bot <42+fixture-bot@users.noreply.github.com>"

FIXTURE_FAIL_ONCE="$SIGN_WORK/failed-once" run_signing gateway-blip "$FIXTURE_TOKEN" "$(cat "$SIGN_WORK/owner_key")"
assert_eq "a gateway error the retry outlives does not fail the step" "0" "$STATUS"
assert_contains "and the answer read is the one that succeeded" "$(cat "$SIGN_WORK/gateway-blip/out")" "committer=$OWNER"
echo ""

echo "=========================================="
echo -e "Passed: ${GREEN}${TESTS_PASSED}${NC}"
echo -e "Failed: ${RED}${TESTS_FAILED}${NC}"
echo "=========================================="
[[ "$TESTS_FAILED" -gt 0 ]] && exit 1
echo -e "${GREEN}Dependency update tool wiring validated${NC}"
