#!/usr/bin/env bash
# shellcheck disable=SC2034  # OUT is read inside the conditions `holds` evaluates

# Regression test for the pipeline of a site made of plain files: `static.yaml`,
# `static-cloudflare.yaml` and the scripts they run.
#
# Offline, like every suite here: Cloudflare, npm and Docker are stubs. What needs a browser is
# proven against a real page, not here; what is held here is what decides whether a site is
# published at all, and that no key ever reaches a command line.

VERSION_BEFORE='version-before'
STAGING_NAME='staging'

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export SCRIPTS_DIR
WORKFLOWS="$SCRIPTS_DIR/.github/workflows"
STATIC="$SCRIPTS_DIR/global/scripts/languages/static"
WORKER="$SCRIPTS_DIR/global/scripts/deploy/cloudflare/worker/run.sh"

PASS=0
FAIL=0
pass() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
holds() { local description="$1" condition="$2"; if eval "$condition"; then pass "$description"; else fail "$description"; fi; }

WORK="$(mktemp -d)" || exit 1
# In a subshell, because the shared scripts set variables of their own.
YQ="$(
  # shellcheck source=/dev/null
  . "$SCRIPTS_DIR/global/scripts/shared/pinned-versions.sh"
  # shellcheck source=/dev/null
  . "$SCRIPTS_DIR/global/scripts/shared/verify-download.sh"
  # shellcheck source=/dev/null
  . "$SCRIPTS_DIR/global/scripts/shared/resolve-yq.sh"
  resolve_yq "$WORK/yq" >&2 && printf '%s' "$YQ"
)"
[[ -n "$YQ" ]] || { echo 'could not resolve mikefarah/yq; cannot run this suite' >&2; exit 1; }
# The hosts below run in the background, and end with this script.
# shellcheck disable=SC2046  # one argument for each of them
trap 'kill $(jobs -p) 2> /dev/null; rm -rf "$WORK"' EXIT
trap 'exit 130' INT TERM HUP
mkdir -p "$WORK/bin" "$WORK/home" "$WORK/site/public"

echo "1. The guard of the Worker"

# Answers what CURL_ANSWER holds, and records its arguments and what it read.
cat > "$WORK/bin/curl" <<'STUB'
#!/usr/bin/env sh
printf '%s\n' "$*" >> "$WORK/curl.argv"
asked="$(cat)"
printf '%s\n' "$asked" >> "$WORK/curl.stdin"
case "$asked" in
  *'/accounts/fixture-account/pages/projects"'*) printf '%s' "$PAGES_STATUS" ;;
  *'/accounts/fixture-account/workers/subdomain"'*) printf '%s' "$WORKERS_STATUS" ;;
  *'"https://example.com/"'*) printf 'HTTP/2 %s\r\n%s\r\n\r\nstatus %s\n' "${SITE_STATUS:-200}" "${SITE_ANSWERS:-server: fixture}" "${SITE_STATUS:-200}" ;;
  *) printf '%s' "$CURL_ANSWER" ;;
esac
STUB
chmod +x "$WORK/bin/curl"

LIVE='{"success":true,"result":{"deployments":[{"versions":[{"version_id":"version-live","percentage":100}]},{"versions":[{"version_id":"version-older","percentage":100}]}]}}'

# guard <subcommand> [NAME=value]...: runs the script, leaves OUT, CODE and $WORK/output.
guard() {
  local subcommand="$1"; shift
  rm -f "$WORK/curl.argv" "$WORK/curl.stdin" "$WORK/site/wrangler.json"; : > "$WORK/output"
  OUT="$(cd "$WORK/site" && env WORK="$WORK" PATH="$WORK/bin:$PATH" GITHUB_OUTPUT="$WORK/output" CURL_ANSWER="$LIVE" \
    PAGES_STATUS='403' WORKERS_STATUS='403' \
    CLOUDFLARE_API_TOKEN='fixture-token-placeholder' CLOUDFLARE_ACCOUNT_ID='fixture-account' \
    CLOUDFLARE_STAGING_WORKER='example-staging' CLOUDFLARE_PRODUCTION_WORKER='example' STATIC_SITE_DIRECTORY='public' \
    SITE_URL='https://example.com' SITE_ENVIRONMENT='production' SITE_VERSION='1.2.3' \
    "$@" "$WORKER" "$subcommand" 2>&1)"
  CODE=$?
}
refused() { local description="$1" sentence="$2"; if [[ "$CODE" -ne 0 ]] && grep -qF -- "$sentence" <<< "$OUT"; then pass "refuses $description"; else fail "refuses $description"; fi; }

guard check
holds "accepts a Worker and a token limited to it" "[ $CODE -eq 0 ] && grep -q '/workers/scripts/example/deployments' '$WORK/curl.stdin'"
holds "notes the version that is live before" "grep -qx 'version_id=version-live' '$WORK/output'"
holds "keeps the token off the command line" \
  "! grep -q 'fixture-token' '$WORK/curl.argv' && grep -q 'fixture-token' '$WORK/curl.stdin'"
guard check SITE_ENVIRONMENT="$STAGING_NAME" SITE_VERSION='0.0.0-abc' SITE_URL='https://example-staging.account.workers.dev'
holds "asks for the staging Worker on staging" "[ $CODE -eq 0 ] && grep -q '/workers/scripts/example-staging/deployments' '$WORK/curl.stdin'"
guard check CURL_ANSWER='{"success":true,"result":{"deployments":[]}}'
holds "accepts a Worker nothing was published to yet" "[ $CODE -eq 0 ] && grep -qx 'version_id=' '$WORK/output'"

guard check CLOUDFLARE_API_TOKEN=''
refused 'an empty token, naming it' 'cloudflare_api_token is empty'
guard check CLOUDFLARE_ACCOUNT_ID=''
refused 'an empty account, naming it' 'cloudflare_account_id is empty'
guard check CLOUDFLARE_STAGING_WORKER=''
refused 'an empty staging Worker, naming it' 'staging_worker is empty'
guard check CLOUDFLARE_PRODUCTION_WORKER=''
refused 'an empty production Worker, naming it' 'production_worker is empty'
guard check CLOUDFLARE_STAGING_WORKER='example'
refused 'one Worker for both' "are both 'example'"
guard check SITE_URL=''
refused 'an empty address, naming it' 'production_url is empty'
guard check SITE_HEADERS='X-Fixture: '
refused 'a header without its value, naming it' 'X-Fixture without a value'
guard check SITE_VERSION='nightly'
refused 'a production release that is no version' "'nightly' is not one"
guard check CURL_ANSWER='{"success":false,"errors":[{"message":"This Worker does not exist on your account."}]}'
refused 'a Worker that does not exist' 'This Worker does not exist'
guard check PAGES_STATUS='200'
refused 'a token that opens Pages, saying how to make the right one' "too wide: it opens every Pages project of the account, and must change nothing but 'example-staging' and 'example'. Make another one: "
guard check WORKERS_STATUS='200'
refused 'a token that opens every Worker' 'too wide: it opens the Workers of the whole account'
guard check PAGES_STATUS='500'
refused 'a token it could not judge' 'Cloudflare answered HTTP 500 for pages/projects'
guard check SITE_ENVIRONMENT="$STAGING_NAME" SITE_URL='https://other.account.workers.dev'
refused 'the address of another Worker' "is not the address of the Worker 'example-staging'"
guard check SITE_URL='https://example.account.workers.dev'
holds "accepts a site whose address is the Worker's own" "[ $CODE -eq 0 ]"

guard configure
holds "publishes production from its folder, at no second address and with the 404 page" \
  "jq -e '.name == \"example\" and .workers_dev == false and .preview_urls == false and .assets.directory == \"./public\" and .assets.not_found_handling == \"404-page\"' '$WORK/site/wrangler.json' > /dev/null"
holds "names no route and no domain" "! grep -qE 'route|domain|pattern' '$WORK/site/wrangler.json'"
guard configure SITE_ENVIRONMENT="$STAGING_NAME" SITE_URL='https://staging.example.com'
holds "publishes staging to its own Worker, at its own host alone" \
  "jq -e '.name == \"example-staging\" and .workers_dev == false and (has(\"env\") | not)' '$WORK/site/wrangler.json' > /dev/null"
guard configure SITE_ENVIRONMENT="$STAGING_NAME" SITE_URL='https://example-staging.account.workers.dev'
holds "and at its workers.dev address when that is the one named" \
  "jq -e '.workers_dev' '$WORK/site/wrangler.json' > /dev/null"
rm -f "$WORK/site/wrangler.json"; : > "$WORK/site/wrangler.toml"
guard configure
refused "to replace the project's own configuration" 'has a wrangler.toml of its own'
rm -f "$WORK/site/wrangler.toml"

# The Worker as the run of 1.2.3 left it, and as it is when the run of 1.2.4 came after.
OURS='{"success":true,"result":{"deployments":[{"annotations":{"workers/message":"1.2.3"},"versions":[{"version_id":"version-ours","percentage":100}]}]}}'
NEWER="${OURS//1.2.3/1.2.4}"
guard rollback CLOUDFLARE_VERSION_ID="$VERSION_BEFORE" CURL_ANSWER="$OURS"
holds "goes back to the version noted before" \
  "[ $CODE -eq 0 ] && grep -qF 'data = \"{\\\"strategy\\\":\\\"percentage\\\",\\\"versions\\\":[{\\\"version_id\\\":\\\"version-before\\\",\\\"percentage\\\":100}]' '$WORK/curl.stdin'"
guard rollback CLOUDFLARE_VERSION_ID="$VERSION_BEFORE" CURL_ANSWER="$NEWER"
holds "leaves a newer release of another run alone, and says so" \
  "[ $CODE -eq 0 ] && ! grep -q 'POST' '$WORK/curl.stdin' && grep -qF \"serves '1.2.4' and not '1.2.3'\" <<< \"\$OUT\""
guard rollback CLOUDFLARE_VERSION_ID="$VERSION_BEFORE"
holds "leaves a version without a message alone" "[ $CODE -eq 0 ] && ! grep -q 'POST' '$WORK/curl.stdin'"
guard rollback CLOUDFLARE_VERSION_ID='version-ours' CURL_ANSWER="$OURS"
holds "takes nothing back when the run published nothing" \
  "[ $CODE -eq 0 ] && ! grep -q 'POST' '$WORK/curl.stdin' && grep -qF 'published nothing' <<< \"\$OUT\""
KEY='X-Fixture: fixture-key-placeholder'
guard rollback CLOUDFLARE_VERSION_ID="$VERSION_BEFORE" CURL_ANSWER="$OURS" SITE_HEADERS="$KEY" SITE_STATUS='403'
holds "keeps a release its check could not see, because the firewall refused the machine" \
  "[ $CODE -eq 0 ] && ! grep -q 'POST' '$WORK/curl.stdin' && grep -qF 'saw the firewall and not the page' <<< \"\$OUT\""
holds "reads which version is live after the site had its time to answer" \
  "[ \"\$(grep -E '^url = ' '$WORK/curl.stdin' | sed 's/.*example.com.*/site/;s/.*deployments.*/live/' | tr '\n' ' ')\" = 'site live ' ]"
guard rollback CLOUDFLARE_VERSION_ID="$VERSION_BEFORE" CURL_ANSWER="$OURS" SITE_HEADERS="$KEY" SITE_STATUS='403' \
  SITE_ANSWERS="$(printf 'cf-mitigated: challenge\r\ncontent-security-policy: fixture')"
holds "takes a challenge for the firewall, whatever headers it has" "[ $CODE -eq 0 ] && ! grep -q 'POST' '$WORK/curl.stdin'"
for own in 'Content-Security-Policy: fixture' 'x-content-type-options: nosniff'; do
  guard rollback CLOUDFLARE_VERSION_ID="$VERSION_BEFORE" CURL_ANSWER="$OURS" SITE_HEADERS="$KEY" SITE_STATUS='403' SITE_ANSWERS="$own"
  holds "goes back from a page that answers 403 by itself (${own%%:*})" "[ $CODE -eq 0 ] && grep -q 'POST' '$WORK/curl.stdin'"
  guard check SITE_HEADERS="$KEY" SITE_STATUS='403' SITE_ANSWERS="$own"
  holds "and publishes its repair" "[ $CODE -eq 0 ]"
done
guard check SITE_HEADERS="$KEY" SITE_STATUS='403' SITE_ROLLBACK='true'
holds "publishes a rollback on purpose without asking the firewall" "[ $CODE -eq 0 ] && ! grep -q 'example.com/' '$WORK/curl.stdin'"
guard check SITE_HEADERS="$KEY" SITE_STATUS='403' SITE_ROLLBACK='false'
refused 'to publish past the firewall on any other run' 'nothing was published'
for answered in 200 404 500 000; do
  guard rollback CLOUDFLARE_VERSION_ID="$VERSION_BEFORE" CURL_ANSWER="$OURS" SITE_HEADERS="$KEY" SITE_STATUS="$answered"
  holds "goes back from a broken page that answers $answered" "[ $CODE -eq 0 ] && grep -q 'POST' '$WORK/curl.stdin'"
done
guard check SITE_HEADERS="$KEY" SITE_STATUS='403'
refused 'to publish what the check afterwards could not see' 'nothing was published'
holds "shows the site its key on stdin alone" \
  "grep -qxF 'header = \"$KEY\"' '$WORK/curl.stdin' && ! grep -q 'fixture-key' '$WORK/curl.argv'"
guard check SITE_HEADERS="$KEY" SITE_STATUS='404'
holds "publishes to an address that shows nothing yet" "[ $CODE -eq 0 ]"
guard check SITE_STATUS='403'
holds "asks no firewall that was given no key" "[ $CODE -eq 0 ]"
guard rollback CLOUDFLARE_VERSION_ID='' CURL_ANSWER="$OURS"
refused 'to go back when there is nothing before' "no earlier version of 'example'"
guard rollback CLOUDFLARE_VERSION_ID='x' CURL_ANSWER='{"success":false,"errors":[{"message":"nope"}]}'
refused 'to change what it could not read' 'nothing was changed: nope'

# A project with code of its own keeps its `wrangler.toml`; `complete` adds what differs between the two.
OWN_CONFIG=$'main = \'worker.js\'\n\n[assets]\ndirectory = \'public\'\nbinding = \'ASSETS\'\n\n[observability.logs]\nenabled = true'
complete() { printf '%s\n' "$OWN_CONFIG" > "$WORK/site/wrangler.toml"; guard complete "$@"; }
# toml <jq expression>: a value of the completed file, read by a real TOML parser.
toml() { local filter="$1"; "$YQ" -p toml -o json '.' "$WORK/site/wrangler.toml" | jq -c "$filter"; }

complete CLOUDFLARE_WORKER_VARS='API_URL NOTE' API_URL='https://api.example.com' NOTE='a "quoted" \ value'
holds "completes the project's own configuration for production, at no second address" \
  "[ $CODE -eq 0 ] && [ '$(toml '[.name, .workers_dev, .preview_urls, has("env")]')' = '[\"example\",false,false,false]' ]"
holds "keeps what the project wrote" \
  "[ '$(toml '[.main, .assets.binding, .observability.logs.enabled]')' = '[\"worker.js\",\"ASSETS\",true]' ]"
if [[ "$(toml '.vars.API_URL + "|" + .vars.NOTE' | jq -r .)" = 'https://api.example.com|a "quoted" \ value' ]]; then
  pass "gives the code the variables it reads, whatever they hold"
else
  fail "gives the code the variables it reads, whatever they hold"
fi
holds "prints no value" "! grep -q 'api.example.com' <<< \"\$OUT\""
complete SITE_ENVIRONMENT="$STAGING_NAME" SITE_URL='https://staging.example.com' CLOUDFLARE_WORKER_VARS='API_URL' API_URL='https://api.example.com'
holds "completes it for staging" \
  "[ '$(toml '[.name, .vars.API_URL, has("env")]')' = '[\"example-staging\",\"https://api.example.com\",false]' ]"
# What a Worker gets is the part of the file that the command selects: with `--env`, wrangler leaves out
# the bindings and `define` of the top level, and only warns.
published() {
  local environment="$1"
  printf '%s\n\n[define]\nFLAG = "1"\n\n[[kv_namespaces]]\nbinding = "CACHE"\nid = "fixture"\n' "$OWN_CONFIG" > "$WORK/site/wrangler.toml"
  guard complete SITE_ENVIRONMENT="$environment" SITE_URL="https://$environment.example.com"
  (cd "$WORK/site" && env SCRIPTS_DIR="$SCRIPTS_DIR" DEPLOY_DRY_RUN='true' DEPLOY_ENVIRONMENT="$environment" CLOUDFLARE_TARGET='workers' \
    CLOUDFLARE_STAGING_WORKER='example-staging' CLOUDFLARE_PRODUCTION_WORKER='example' \
    CLOUDFLARE_API_TOKEN='fixture-token-placeholder' CLOUDFLARE_ACCOUNT_ID='fixture' \
    sh "$SCRIPTS_DIR/global/scripts/deploy/cloudflare/run.sh") > /dev/null 2>&1
  selected="$(sed -n 's/.* --env \([^ ]*\).*/\1/p' "$WORK/site/build/reports/deploy-cloudflare/command.txt")"
  toml "$([[ -z "$selected" ]] || echo ".env[\"$selected\"] | ")[.name, .kv_namespaces[0].binding, .define.FLAG]"
}
holds "gives both Workers the bindings and constants of the project" \
  "[ '$(published staging) $(published production)' = '[\"example-staging\",\"CACHE\",\"1\"] [\"example\",\"CACHE\",\"1\"]' ]"
rm -rf "$WORK/site/build"
complete CLOUDFLARE_WORKER_VARS='API_URL' API_URL=''
refused 'a variable that is empty, naming it' 'worker_vars names API_URL, which is empty'
complete CLOUDFLARE_WORKER_VARS='API-URL'
refused 'a name that is no variable' "holds 'API-URL'"
for taken in "route = 'example.com/*'" "name = 'other'" "vars = { A = 'b' }" "build.command = 'make'"; do
  printf '%s\n%s\n' "$taken" "$OWN_CONFIG" > "$WORK/site/wrangler.toml"
  guard complete
  refused "a configuration that sets this itself: $taken" 'sets what this pipeline writes itself'
done
for taken in '[vars]' '[env.staging]' '[[routes]]' '[build]'; do
  printf '%s\n%s\n' "$OWN_CONFIG" "$taken" > "$WORK/site/wrangler.toml"
  guard complete
  refused "a configuration with the table $taken" 'sets what this pipeline writes itself'
done
rm -f "$WORK/site/wrangler.toml"
guard complete
refused 'a project without a configuration' 'has no wrangler.toml'

# The files another job built. The folder of the project must take nothing else from that job.
git -C "$WORK/site" init -q
built() { # built <output_directory>: completes the project with a file the other job built
  local output_directory="$1"
  rm -rf "$WORK/built" "$WORK/site/dist"; mkdir -p "$WORK/built/.well-known" "$WORK/site/dist" "$WORK/site/code"
  echo new > "$WORK/built/index.html"; echo new > "$WORK/built/.well-known/a"; echo old > "$WORK/site/dist/old.js"
  echo commit > "$WORK/site/code/worker.js"; git -C "$WORK/site" add code
  [[ -z "${LINK:-}" ]] || ln -s "$LINK" "$WORK/built/a.txt"
  complete CLOUDFLARE_BUILT_SITE="$WORK/built" STATIC_SITE_DIRECTORY="$output_directory"
}
built dist
holds "publishes the files another job built, and nothing that was there before" \
  "[ $CODE -eq 0 ] && [ \"\$(cd '$WORK/site/dist' && find . -type f | LC_ALL=C sort | tr '\n' ' ')\" = './.well-known/a ./index.html ' ] && [ '$(toml .name)' = '\"example\"' ]"
for folder in code . ''; do
  built "$folder"
  refused "a build that would replace the code of the commit ('$folder')" 'output_directory'
  holds "and leaves that code as it was" "[ \"\$(cat '$WORK/site/code/worker.js')\" = 'commit' ]"
done
built ../outside
refused 'a folder outside the project' 'is not a folder of the project'
LINK=/proc/self/environ built dist
refused 'a link, behind which wrangler could read the key' 'handed over a link'
rm -rf "$WORK/site/dist" "$WORK/site/code" "$WORK/site/.git" "$WORK/site/wrangler.toml"
complete CLOUDFLARE_BUILT_SITE="$WORK/missing"
refused 'to publish without the files of the build' 'are not here'
rm -f "$WORK/site/wrangler.toml"

wait_for() {
  guard wait SITE_COMMIT='new' STATIC_VERSION_FILE='assets/version.json' SITE_WAIT_SECONDS='0' SITE_WAIT_ATTEMPTS='9' \
    SITE_HEADERS=$'X-Fixture: fixture-key-placeholder\n' "$@"
}
wait_for CURL_ANSWER='{"commit":"new"}'
holds "waits until the address answers the new version five times in a row" \
  "[ $CODE -eq 0 ] && [ \"\$(grep -c 'url = \"https://example.com/assets/version.json\"' '$WORK/curl.stdin')\" -eq 5 ]"
holds "sends the site its header, off the command line, and follows no redirect" \
  "grep -qxF 'header = \"X-Fixture: fixture-key-placeholder\"' '$WORK/curl.stdin' && ! grep -q 'fixture-key' '$WORK/curl.argv' && ! grep -q 'location' '$WORK/curl.stdin'"
wait_for CURL_ANSWER='{"commit":"old"}'
refused 'an address that keeps the old version' "the last answer named 'old'"
wait_for CURL_ANSWER='<!doctype html>'
refused 'an address that answers a page for the file' "the last answer named 'nothing'"
wait_for CURL_ANSWER='{"commit":"new"}' SITE_URL='https://example.account.workers.dev'
holds "sends a workers.dev address no key" "[ $CODE -eq 0 ] && ! grep -q 'fixture-key' '$WORK/curl.stdin'"

echo "2. The folder is completed before it is used"

prepare() {
  rm -f "$WORK/site/public/version.json"
  OUT="$(cd "$WORK/site" && env STATIC_VERSION_FILE='version.json' SITE_VERSION='1.2.3' SITE_COMMIT='abc' \
    "$@" "$STATIC/prepare/run.sh" 2>&1)"
  CODE=$?
}
prepare
holds "writes the version and the commit" \
  "[ $CODE -eq 0 ] && [ \"\$(jq -r '.version + \" \" + .commit' '$WORK/site/public/version.json')\" = '1.2.3 abc' ]"
prepare STATIC_PREPARE_COMMAND='printf "{\"commit\":\"%s\",\"own\":true}" "$SITE_COMMIT" > public/version.json'
holds "keeps the version file the project wrote" "[ $CODE -eq 0 ] && jq -e '.own' '$WORK/site/public/version.json' > /dev/null"
prepare STATIC_PREPARE_COMMAND='echo "{}" > public/version.json'
holds "refuses a version file without this commit" "[ $CODE -ne 0 ]"
prepare STATIC_PREPARE_COMMAND='false'
holds "stops when the project's command fails" "[ $CODE -ne 0 ] && [ ! -f '$WORK/site/public/version.json' ]"
prepare STATIC_SITE_DIRECTORY='built' STATIC_PREPARE_COMMAND='mkdir -p built'
holds "takes a folder the project's command creates" "[ $CODE -eq 0 ] && [ -f '$WORK/site/built/version.json' ]"
prepare STATIC_SITE_DIRECTORY='missing'
holds "refuses a folder that does not exist" "[ $CODE -ne 0 ] && grep -q \"'missing' does not exist\" <<< \"\$OUT\""

# A branch or a pull request ("123/merge") is no version, and its slash breaks a file name or an address.
SITE_VERSIONS="$(cd "$SCRIPTS_DIR" && grep -rhoE 'SITE_VERSION: .*' .github/workflows/static*.yaml github/static)"
VERSION_EXPRESSION="SITE_VERSION: \"\${{ github.ref_type == 'tag' && github.ref_name || format('0.0.0-{0}', github.sha) }}\""
holds "every job names the version the same way: the tag, or 0.0.0 and the commit" \
  "[ \"\$(sort -u <<< \"\$SITE_VERSIONS\")\" = \"\$VERSION_EXPRESSION\" ]"

echo "3. The browser gets its settings without showing them"

cat > "$WORK/bin/docker" <<'STUB'
#!/usr/bin/env sh
printf '%s\n' "$@" >> "$WORK/docker.argv"
[ "$1" != 'run' ] || echo 'arm64'
if [ "$1" = 'create' ]; then
  printf '%s' "$STATIC_HEADERS" > "$WORK/docker.headers"
  echo 'fixture-container'
fi
[ "$1" != 'start' ] || exit 7
STUB
cat > "$WORK/bin/npm" <<'STUB'
#!/usr/bin/env sh
mkdir -p "$3/node_modules"
printf '%s\n' "$*" > "$WORK/npm.argv"
STUB
# As on macOS, which has no `-T`.
cat > "$WORK/bin/mv" <<'STUB'
#!/usr/bin/env sh
[ "$1" != '-T' ] || { echo 'mv: illegal option -- T' >&2; exit 64; }
exec "$REAL_MV" "$@"
STUB
REAL_MV="$(command -v mv)"
export REAL_MV
chmod +x "$WORK/bin/docker" "$WORK/bin/npm" "$WORK/bin/mv"
(cd "$WORK/site" && env -u GITHUB_ACTIONS -u STATIC_BROWSER -u XDG_CACHE_HOME WORK="$WORK" HOME="$WORK/home" PATH="$WORK/bin:$PATH" \
  STATIC_SITE_URL='https://example.com' STATIC_HEADERS='X-Fixture: fixture-key-placeholder' "$STATIC/browser/run.sh") > "$WORK/browser.out" 2>&1
CODE=$?
holds "runs the pinned image" "grep -qE '^mcr.microsoft.com/playwright:v[0-9.]+-[a-z]+@sha256:[0-9a-f]{64}\$' '$WORK/docker.argv'"
holds "passes the headers through the environment" "[ \"\$(cat '$WORK/docker.headers')\" = 'X-Fixture: fixture-key-placeholder' ]"
holds "never writes them on a command line or in the log" "! grep -q 'fixture-key' '$WORK/docker.argv' '$WORK/browser.out'"
holds "mounts nothing: a daemon may not see the folders of the job" "! grep -qE '^(-v|--volume|--mount)' '$WORK/docker.argv'"
holds "answers with the browser's own exit code" "[ $CODE -eq 7 ]"
holds "removes the container, which holds the headers" "tail -n 3 '$WORK/docker.argv' | tr '\n' ' ' | grep -qx 'rm --force fixture-container '"
holds "installs its tools without lifecycle scripts" "grep -q -- '--ignore-scripts' '$WORK/npm.argv'"
holds "and for the container they run in, whatever this machine is" \
  "grep -q -- ' --os=linux --libc=glibc --cpu=arm64 ' '$WORK/npm.argv'"
(cd "$WORK/site" && env -u XDG_CACHE_HOME WORK="$WORK" HOME="$WORK/home" PATH="$WORK/bin:$PATH" \
  STATIC_BROWSER='/fixture-browser' STATIC_SITE_URL='https://example.com' "$STATIC/browser/run.sh") > /dev/null 2>&1
holds "but for this machine when the browser is its own" "! grep -qE -- '--(os|cpu|libc)' '$WORK/npm.argv'"

# install <what another job does meanwhile>: leaves OUT, CODE and the folder of the tools' sets.
install() {
  rm -rf "$WORK/cache"
  # shellcheck disable=SC2016  # expanded by the inner shell
  OUT="$(env XDG_CACHE_HOME="$WORK/cache" PATH="$WORK/bin:$PATH" MEANWHILE="$1" sh -c '
    . "$SCRIPTS_DIR/global/scripts/languages/static/common.sh"
    npm() { local folder="$3"; mkdir -p "$folder/node_modules/ours"; eval "$MEANWHILE"; }
    static_install fixture@1.0.0' 2>&1)"
  CODE=$?
}
installed() { (cd "$WORK/cache/pipelines/static" && find . -mindepth 2 | sed 's|^\./[0-9]*/||' | sort | tr '\n' ' '); }
install ':'
holds "puts a set of tools in its place" "[ $CODE -eq 0 ] && [ \"\$(installed)\" = 'node_modules node_modules/ours ' ]"
# shellcheck disable=SC2016  # expanded by the inner shell
install 'mkdir -p "$STATIC_TOOLS/node_modules/theirs"'
holds "keeps the copy of a job that finished first, whole and alone" \
  "[ $CODE -eq 0 ] && [ \"\$(installed)\" = 'node_modules node_modules/theirs ' ]"
# shellcheck disable=SC2016  # expanded by the inner shell
install ': > "$STATIC_TOOLS"'
holds "says so when it cannot" "[ $CODE -ne 0 ] && grep -q '^ERROR: could not put fixture@1.0.0 in ' <<< \"\$OUT\""
# shellcheck source=/dev/null
image_version="$(sed -n 's/^FROM .*playwright:v\([0-9.]*\)-.*/\1/p' "$STATIC/browser/Dockerfile")"
library_version="$(unset PLAYWRIGHT_SPEC; . "$SCRIPTS_DIR/global/scripts/shared/pinned-versions.sh"; echo "${PLAYWRIGHT_SPEC##*@}")"
holds "drives the browser its library was made for" "[ '$image_version' = '$library_version' ]"

MASKED="$(cd "$WORK/site" && env -u STATIC_BROWSER -u XDG_CACHE_HOME WORK="$WORK" HOME="$WORK/home" PATH="$WORK/bin:$PATH" \
  GITHUB_ACTIONS='true' STATIC_HEADERS="$(printf 'X-Fixture:  fixture-50%%-placeholder \nX-Empty:')" \
  "$STATIC/browser/run.sh" 2>&1 | grep -n '')"
holds "hides each value alone on GitHub, before anything else is printed" \
  "[ \"\$(grep 'add-mask' <<< \"\$MASKED\")\" = '1:::add-mask::fixture-50%25-placeholder' ]"

echo "4. The Lighthouse floors"

cat > "$WORK/floors.mjs" <<'SCRIPT'
import assert from 'node:assert/strict';
const { missedFloors, readFloors } = await import(process.argv[2]);
const report = (seo, failing) => ({
  categories: Object.fromEntries(['performance', 'accessibility', 'best-practices', 'seo'].map((name) => [name, {
    score: name === 'seo' ? seo : 1,
    auditRefs: name === 'seo' ? [{ id: 'is-crawlable', weight: 4 }, { id: 'meta-description', weight: 1 }] : [],
  }])),
  audits: Object.fromEntries(['is-crawlable', 'meta-description'].map((id) => [id, { score: failing.includes(id) ? 0 : 1 }])),
});
const floors = readFloors('');
assert.equal(floors.performance, 95);
assert.equal(readFloors('performance=80').performance, 80);
assert.throws(() => readFloors('speed=80'));
assert.throws(() => readFloors('performance=fast'));
assert.equal(missedFloors(report(1, []), floors, false).length, 0);
assert.equal(missedFloors(report(0.69, ['is-crawlable']), floors, true).length, 0);
assert.equal(missedFloors(report(0.69, ['is-crawlable']), floors, false).length, 1);
assert.equal(missedFloors(report(0.6, ['is-crawlable', 'meta-description']), floors, true).length, 1);
SCRIPT
holds "excuse the one SEO audit of a closed site, and nothing else" \
  "node '$WORK/floors.mjs' '$STATIC/browser/lighthouse.mjs'"

echo "5. The two workflows agree"

inputs_of() { local workflow_file="$1"; awk '/^    inputs:/ { on = 1; next } on && /^    [a-z]/ { exit } on && /^      [a-z_]+:$/ { sub(/:/, ""); print $1 }' "$workflow_file"; }
missing=''
while IFS= read -r name; do
  # shellcheck disable=SC2016  # the expression is looked for as it is written
  grep -qF "      $name: \${{ inputs.$name }}" "$WORKFLOWS/static-cloudflare.yaml" || missing="$missing $name"
done < <(inputs_of "$WORKFLOWS/static.yaml")
holds "static-cloudflare.yaml passes every input of static.yaml on (missing:$missing)" "[ -z '$missing' ]"
holds "static-cloudflare.yaml: only the job with the key can go to a runner of its own, and by default it does not" \
  "[ \"\$('$YQ' -o json . '$WORKFLOWS/static-cloudflare.yaml' | jq -c '[(.on.workflow_call.inputs.deployment_runs_on | .required, .default), (.jobs | to_entries[] | select(tojson | contains(\"deployment_runs_on\")) | .key, .value[\"runs-on\"])]')\" = '[false,\"\",\"deployment-cloudflare\",\"\${{ fromJSON(inputs.deployment_runs_on || inputs.runs_on) }}\"]' ]"
holds "static-cloudflare.yaml: no other job reads the API token or the key of the firewall" \
  "[ \"\$('$YQ' -o json . '$WORKFLOWS/static-cloudflare.yaml' | jq -c '[.jobs | to_entries[] | select((tojson | test(\"secrets[.]\")) or (.value | has(\"secrets\"))) | .key]')\" = '[\"deployment-cloudflare\"]' ]"

unknown=''
while IFS= read -r name; do
  grep -qF "name: '$name'" "$WORKFLOWS/static.yaml" || unknown="$unknown [$name]"
done < <(awk '/deployment_required_checks:/ { on = 1 } on && /description:/ { exit } on && / > / { sub(/^ +/, ""); print }' "$WORKFLOWS/static-cloudflare.yaml")
holds "a deployment requires only checks that exist (unknown:$unknown)" "[ -z '$unknown' ]"

# shellcheck disable=SC2016  # the expression is looked for as it is written
holds "no key is sent to a workers.dev address" \
  "grep -E '^ +headers: ' '$WORKFLOWS/static-cloudflare.yaml' | grep -qF \"inputs.staging_url, '.workers.dev') && secrets.smoke_headers\""
# shellcheck disable=SC2016  # the expression is looked for as it is written
for workflow in yarn dart static; do
  holds "$workflow: every way back can ask the firewall" \
    "[ \"\$(grep -A14 'worker/run.sh rollback' '$WORKFLOWS/$workflow-cloudflare.yaml' | grep -c 'SITE_HEADERS:')\" -eq \"\$(grep -c 'worker/run.sh rollback' '$WORKFLOWS/$workflow-cloudflare.yaml')\" ]"
done
# Every step that goes back, in every job, and what follows from its condition.
for workflow in yarn dart static; do
  JOBS="$("$YQ" -o json '.jobs' "$WORKFLOWS/$workflow-cloudflare.yaml")"
  CONDITIONS="$(jq -c '[.[].steps[]? | select((.run // "") | endswith("run.sh rollback")) | .if]' <<< "$JOBS")"
  holds "$workflow: a rollback somebody asked for is never undone" \
    "jq -e 'length == 1 and all(endswith(\" && inputs.rollback_on_failure && !inputs.allow_rollback\") or endswith(\" && inputs.rollback_on_failure && github.ref_type == \u0027tag\u0027 && !inputs.allow_rollback\"))' <<< \"\$CONDITIONS\" > /dev/null"
  # A job that runs out of time is cancelled, not failed.
  holds "$workflow: a cancelled run and a broken publication are taken back too" \
    "jq -e 'all(startswith(\"(failure() || cancelled()) && steps.publish.outcome != \u0027skipped\u0027 && \"))' <<< \"\$CONDITIONS\" > /dev/null"
  # shellcheck disable=SC2016  # the expression is looked for as it is written
  holds "$workflow: the guard is told of a rollback somebody asked for" \
    "jq -e '[.[].steps[]? | select((.run // \"\") | contains(\"run.sh check\")) | .env.SITE_ROLLBACK] == [\"\${{ inputs.allow_rollback }}\"]' <<< \"\$JOBS\" > /dev/null"
  # Outside that job another run could take a version for the one before that is about to be taken back.
  holds "$workflow: publishes, checks and goes back in the one job that no other deployment runs beside" \
    "jq -e '[to_entries[] | select(.value.steps[]? | (.run // \"\") | test(\"worker/run.sh|VERIFY_COMMAND\")) | .key] | unique == [\"deployment-cloudflare\"]' <<< \"\$JOBS\" > /dev/null"
  # The gate's answer is old after a wait, and "Re-run failed jobs" does not ask the gate again.
  # shellcheck disable=SC2016  # the expression is looked for as it is written
  holds "$workflow: asks the release guard once more before it publishes, as the gate does, and fails on a no" \
    "jq -e '
      [.[\"deployment-release-guard\"].steps[] | select((.uses // \"\") | contains(\"/release-guard@\"))][0] as \$gate
      | .[\"deployment-cloudflare\"].steps as \$steps
      | def at(f): [\$steps | to_entries[] | select(.value | f) | .key][0];
        at((.uses // \"\") | contains(\"/release-guard@\")) as \$asks
      | \$steps[\$asks] as \$ask | \$steps[\$asks + 1] as \$refuse
      | \$asks < at((.run // \"\") | contains(\"run.sh check\")) and \$ask.uses == \$gate.uses and \$ask.with == \$gate.with
        and \$ask.if == \"github.ref_type == \u0027tag\u0027\"
        and \$refuse.if == \"github.ref_type == \u0027tag\u0027 && steps.\" + \$ask.id + \".outputs.deploy != \u0027true\u0027\"
        and (\$refuse.run | contains(\"A newer release exists\") and endswith(\"&& exit 1\"))
    ' <<< \"\$JOBS\" > /dev/null"
  # A hanging step would hold the group of the Worker for hours.
  holds "$workflow: publishing and the project's check end by themselves" \
    "jq -e '[.[\"deployment-cloudflare\"].steps[] | select(.id == \"publish\" or ((.run // \"\") | contains(\"VERIFY_COMMAND\"))) | .[\"timeout-minutes\"]] == [60, 30]' <<< \"\$JOBS\" > /dev/null"
done
STATIC_JOBS="$JOBS"
holds "static: checks the published site after publishing and before it goes back" \
  "jq -e '[.[\"deployment-cloudflare\"].steps[] | if .id == \"publish\" then \"publish\" elif (.uses // \"\") | endswith(\"/30-tests/browser\") then \"check\" elif (.run // \"\") | endswith(\"rollback\") then \"back\" else empty end] == [\"publish\", \"check\", \"back\"]' <<< \"\$STATIC_JOBS\" > /dev/null"
# shellcheck disable=SC2016  # the expression is looked for as it is written
holds "one Worker gets one deployment at a time" \
  "jq -e '.[\"deployment-cloudflare\"].concurrency | .[\"cancel-in-progress\"] == false and (.group | startswith(\"cloudflare-worker-\") and contains(\"inputs.production_worker || inputs.staging_worker\"))' <<< \"\$STATIC_JOBS\" > /dev/null"

echo "6. Hosts that misbehave, in a real browser"

# Two hosts: ours, which misbehaves, and another, which must never see the key.
cat > "$WORK/hosts.mjs" <<'SCRIPT'
import { appendFileSync, readFileSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
const [mode, folder] = process.argv.slice(2);
const listen = (name, answer) => new Promise((resolve) => {
  const server = createServer((request, response) => {
    appendFileSync(`${folder}/${name}.log`, `${request.url} key=${request.headers['x-fixture'] ?? 'none'}\n`);
    answer(request, response);
  });
  server.listen(0, '127.0.0.1', () => resolve(server.address().port));
});
const page = (response, status, file) => {
  const policy = mode === 'running' ? "script-src 'unsafe-inline'" : "default-src 'self'";
  response.writeHead(status, { 'content-type': 'text/html', 'content-security-policy': policy });
  let html = readFileSync(`${folder}/public/${file}`, 'utf8');
  if (['script', 'running'].includes(mode)) {
    html = html.replace('</body>', '<script>console.log("added by the network")</script></body>');
  }
  if (mode === 'running' && status === 404) {
    html = html.replace('home', 'elsewhere');
  }
  response.end(html);
};
let asked = false;
const another = await listen('another', (request, response) => response.end('another host'));
const ours = await listen('ours', (request, response) => {
  // The check first asks once for every file and goes on when it has them all: that request is answered.
  const isWaiting = request.url === '/' && !asked;
  asked ||= isWaiting;
  if (!isWaiting && mode === 'redirect' && request.url === '/') {
    response.writeHead(302, { location: `http://127.0.0.1:${another}/elsewhere` }).end();
  } else if (request.url === '/fonts/a.woff2') {
    response.end('a font');
  } else if (mode === 'keep' && request.url.startsWith('/fonts/')) {
    response.writeHead(404, { 'cache-control': 'public, max-age=31536000, immutable' }).end();
  } else if (isWaiting || mode !== 'hang' || request.url !== '/') {
    page(response, request.url === '/' ? 200 : 404, request.url === '/' ? 'index.html' : '404.html');
  }
});
writeFileSync(`${folder}/address`, `http://127.0.0.1:${ours}`);
SCRIPT

# running <mark> [name]: the processes a run started, found by the variable they all inherit from it.
running() {
  local mark="$1" command_name="${2:-}"
  local process
  for process in $(grep -lzxF -- "FIXTURE_MARK=$mark" /proc/[0-9]*/environ 2> /dev/null); do
    process="${process%/environ}"
    [[ -z "$command_name" ]] || [[ "$(cat "$process/comm" 2> /dev/null)" = "$command_name" ]] || continue
    echo "${process#/proc/}"
  done
}

# is_clean <folder>: within ten seconds no process of the run is left, nor anything it wrote for itself.
# npm keeps one cache there for all runs, `node-compile-cache`, when it has to install the tools.
is_clean() {
  local folder="$1" left
  for _ in $(seq 50); do
    left="$(find "$folder/tmp" -mindepth 1 -maxdepth 1 ! -name node-compile-cache -printf '%f ')"
    [[ -z "$(running "$folder")" ]] && [[ -z "$left" ]] && return 0
    sleep 0.2
  done
  echo "    left behind: $(running "$folder" | wc -l) processes, and $left"
  return 1
}

# interrupt <signal> <whom>: starts a check of a page that never answers, and sends the signal once the
# local server runs: to run.sh alone (`script`) or to every process of the run (`all`), but the server's.
interrupt() {
  local signal_name="$1" scope="$2"
  local folder="$WORK/hang" run
  (cd "$folder" && exec env -u GITHUB_ACTIONS STATIC_BROWSER="$CHROME" STATIC_SITE_URL="$(cat "$folder/address")" \
    TMPDIR="$folder/tmp" FIXTURE_MARK="$folder" "$STATIC/browser/run.sh") > /dev/null 2>&1 & run=$!
  for _ in $(seq 150); do [[ -n "$(running "$folder" workerd)" ]] && break; sleep 0.2; done
  STARTED="$(running "$folder" workerd)"
  if [[ "$scope" = 'all' ]]; then
    # shellcheck disable=SC2046  # one argument for each process
    kill -s "$signal_name" "$run" $(pgrep -P "$run") 2> /dev/null
  else
    kill -s "$signal_name" "$run"
  fi
  wait "$run" 2> /dev/null
}

CHROME="${STATIC_BROWSER:-$(command -v google-chrome || command -v chromium || true)}"

# misbehave <mode>: checks a host that misbehaves that way, leaves OUT, CODE, REPORT and the hosts' logs.
misbehave() {
  local mode="$1" folder="$WORK/$1" hosts
  mkdir -p "$folder/public/fonts" "$folder/tmp"
  echo 'a font' > "$folder/public/fonts/a.woff2"
  echo '<!DOCTYPE html><html lang="en"><title>Fixture</title><body><h1>Fixture</h1><a href="/">home</a></body></html>' \
    | tee "$folder/public/index.html" > "$folder/public/404.html"
  # `types` names two headers of the font, which the host does not send, and none of the page.
  [[ "$mode" != 'types' ]] \
    || printf '/:folder/a.woff2\n  Content-Type: font/woff2\n/fonts/*\n  X-Rule: kept\n' > "$folder/public/_headers"
  : > "$folder/another.log"
  node "$WORK/hosts.mjs" "$mode" "$folder" & hosts=$!
  for _ in $(seq 50); do [[ -s "$folder/address" ]] && break; sleep 0.1; done
  OUT="$(cd "$folder" && env -u GITHUB_ACTIONS STATIC_BROWSER="$CHROME" STATIC_SITE_URL="$(cat "$folder/address")" \
    STATIC_HEADERS='X-Fixture: fixture-key-placeholder' STATIC_ANSWER_TIMEOUT=1500 \
    TMPDIR="$folder/tmp" FIXTURE_MARK="$folder" \
    timeout --foreground 300 "$STATIC/browser/run.sh" 2>&1)"
  CODE=$?
  kill "$hosts"; wait "$hosts" 2> /dev/null
  REPORT="$folder/build/reports/static-site/faults.json"
}

if [[ -n "$CHROME" ]]; then
  misbehave redirect
  holds "our host gets the key" "grep -q '^/ key=fixture-key-placeholder' '$WORK/redirect/ours.log'"
  holds "the browser follows a redirect to another host, which gets no key" \
    "grep -q '^/elsewhere key=none' '$WORK/redirect/another.log' && ! grep -q 'fixture-key' '$WORK/redirect/another.log'"
  holds "and the redirect is a fault" "[ $CODE -eq 1 ] && grep -q 'request to another host' '$REPORT'"
  misbehave keep
  holds "a missing file whose answer a browser keeps is a fault" \
    "grep -qF '/fonts/no-such-file.woff2: does not exist, and a browser keeps that answer (public, max-age=31536000, immutable)' '$REPORT'"
  holds "and one it does not keep is none" "! grep -q '/no-such-file.html' '$REPORT'"
  holds "a page that names no character set is a fault" "grep -q '/: names nothing as its character set' '$REPORT'"
  misbehave types
  holds "a header a rule names and the host does not send is a fault" \
    "grep -qF '/fonts/a.woff2: answers content-type: (nothing), and _headers asks for font/woff2' '$REPORT' && grep -qF '/fonts/a.woff2: answers x-rule: (nothing)' '$REPORT'"
  holds "on a file no rule names it for, it is not compared" "! grep -q '\"/: answers content-type' '$REPORT'"
  misbehave script
  holds "a script the network adds to the 404 page, and its policy refuses, is a notice" \
    "grep -q '^::notice::404.html: the network added a script' <<< \"\$OUT\" && ! grep -E '\"404.html[ :]' '$REPORT' | grep -qE 'script|policy|console'"
  holds "on any other page it is a fault" \
    "grep -q '\"/: the page got a script on the way' '$REPORT' && grep -q '\"/ (.*policy blocked inline' '$REPORT' && grep -q '\"/ (.*console error' '$REPORT'"
  misbehave running
  holds "one the 404 page's policy lets run is a fault, and so is what it writes" \
    "grep -q '\"404.html: the page got a script on the way' '$REPORT' && grep -q '\"404.html (.*console log: added by the network' '$REPORT'"
  holds "changed text on the 404 page is a fault" "grep -q '\"404.html: its text changed on the way' '$REPORT'"
  misbehave hang
  holds "an address that never answers is a fault, in the report too" \
    "[ $CODE -eq 1 ] && grep -q '\"/: does not answer' '$REPORT' && grep -q 'FAILED: ' <<< \"\$OUT\""
  holds "and its error never prints the key" "! grep -q 'fixture-key' <<< \"\$OUT\" && ! grep -q 'fixture-key' '$REPORT'"

  if [[ -r /proc/self/environ ]]; then
    for mode in redirect keep types script running hang; do
      holds "a finished run leaves no process and no folder ($mode)" "is_clean '$WORK/$mode'"
    done
    for signal in INT TERM HUP KILL; do
      interrupt "$signal" all
      holds "a run ended by $signal had a server, and leaves no process and no folder" \
        "[ -n '$STARTED' ] && is_clean '$WORK/hang'"
    done
    interrupt TERM script
    holds "nor does one where the signal reaches the script alone" "[ -n '$STARTED' ] && is_clean '$WORK/hang'"
  fi
elif [[ "${GITHUB_ACTIONS:-}" = 'true' ]]; then
  fail "a Chrome to run this section with"
else
  echo "  SKIP: no Chrome here; name one in STATIC_BROWSER"
fi

echo "7. An application with code of its own, on two Workers"

# steps <workflow> <jq expression>: a value of the workflow. `step` finds a step of the deployment
# job by its name or its id, and `added` holds the steps only the two Workers have.
steps() {
  local toolchain="$1" filter="$2"
  "$YQ" -o json '.' "$WORKFLOWS/$toolchain-cloudflare.yaml" | jq -r '
    .jobs["deployment-cloudflare"].steps as $steps
    | def step($key): first($steps[] | select(.id == $key or .name == $key));
      [step("worker"), step("Wait for the new version"), step("Run the project\u0027s own check"), step("Go back to the version before")] as $added
    | '"$filter"
}
if [[ "$(steps yarn '$added')" = "$(steps dart '$added')" ]]; then
  pass "yarn and dart run the same steps"
else
  fail "yarn and dart run the same steps"
fi
for workflow in yarn dart; do
  DEFAULTS="$(steps "$workflow" '.on.workflow_call.inputs | [.target.default, .staging_worker.default, .production_worker.default] | tojson')"
  GUARD="$(steps "$workflow" 'step("worker").if')"
  BEHIND="$(steps "$workflow" '$added[1:] | all(.if | contains("steps.worker.outputs.environment"))')"
  if [[ "$DEFAULTS $BEHIND" = '["pages","",""] true' ]] \
    && [[ "$GUARD" = "inputs.target == 'workers' && (inputs.staging_worker != '' || inputs.production_worker != '')" ]]; then
    pass "$workflow: a caller that names no Worker gets none of them"
  else
    fail "$workflow: a caller that names no Worker gets none of them"
  fi
  if [[ "$(steps "$workflow" 'step("publish").with.environment')" = '${{ steps.worker.outputs.environment || env.DEPLOY_ENVIRONMENT }}' ]]; then
    pass "$workflow: and is published to the environment it was before"
  else
    fail "$workflow: and is published to the environment it was before"
  fi
  if [[ "$(steps "$workflow" '$added[3].if')" = "(failure() || cancelled()) && steps.publish.outcome != 'skipped' && steps.worker.outputs.environment == 'production' && inputs.rollback_on_failure && !inputs.allow_rollback" ]]; then
    pass "$workflow: goes back on production alone, and never on a rollback asked for"
  else
    fail "$workflow: goes back on production alone, and never on a rollback asked for"
  fi
  CONCURRENCY="$("$YQ" -o json '.jobs["deployment-cloudflare"].concurrency' "$WORKFLOWS/$workflow-cloudflare.yaml")"
  if jq -e '.["cancel-in-progress"] == false and (.group | contains("format(\u0027cloudflare-worker-{0}\u0027, github.ref_type == \u0027tag\u0027 && inputs.production_worker || inputs.staging_worker) || format(") and contains("github.run_id"))' <<< "$CONCURRENCY" > /dev/null; then
    pass "$workflow: one Worker gets one deployment at a time, and a caller without them waits for nobody"
  else
    fail "$workflow: one Worker gets one deployment at a time, and a caller without them waits for nobody"
  fi
  if steps "$workflow" '$added[2].env.SITE_HEADERS' | grep -qF "inputs.staging_url, '.workers.dev') && secrets.smoke_headers || ''"; then
    pass "$workflow: gives the project's check no key for a workers.dev address"
  else
    fail "$workflow: gives the project's check no key for a workers.dev address"
  fi

  # The build has a job without a key, and the job with the key builds nothing.
  BUILD="$("$YQ" -o json '.jobs["delivery-build"]' "$WORKFLOWS/$workflow-cloudflare.yaml")"
  holds "$workflow: the build job reads no secret but the build's own" \
    "[ \"\$(grep -oE '(secrets|github)\.(token|[a-z_]*(secret|token|key|header|account)[a-z_]*)|toJSON\((secrets|github)\)' <<< \"\$BUILD\" | sort -u)\" = 'secrets.build_env_secrets' ]"
  holds "$workflow: and leaves no token of GitHub for it" \
    "jq -e '.permissions == {contents: \"read\"} and ([.steps[] | select((.uses // \"\") | startswith(\"actions/checkout@\")) | .with[\"persist-credentials\"]] == [false])' <<< \"\$BUILD\" > /dev/null"
  holds "$workflow: it records no deployment of its own, and waits for nobody's" \
    "jq -e '.environment.deployment == false and (has(\"concurrency\") | not)' <<< \"\$BUILD\" > /dev/null"
  holds "$workflow: only the job with the key can go to a runner of its own, and by default it does not" \
    "[ \"\$('$YQ' -o json . '$WORKFLOWS/$workflow-cloudflare.yaml' | jq -c '[(.on.workflow_call.inputs.deployment_runs_on | .required, .default), (.jobs | to_entries[] | select(tojson | contains(\"deployment_runs_on\")) | .key, .value[\"runs-on\"])]')\" = '[false,\"\",\"deployment-cloudflare\",\"\${{ fromJSON(inputs.deployment_runs_on || inputs.runs_on) }}\"]' ]"
  TWO="inputs.target == 'workers' && (inputs.staging_worker != '' || inputs.production_worker != '')"
  JOB_IF="$("$YQ" '.jobs["deployment-cloudflare"].if' "$WORKFLOWS/$workflow-cloudflare.yaml")"
  if [[ "$(jq -r .if <<< "$BUILD")" = "$TWO && ${JOB_IF#*) && }" ]] \
    && [[ "$JOB_IF" = "(needs.delivery-build.result == 'success' || !($TWO)) && ${JOB_IF#*) && }" ]] \
    && "$YQ" -o json '.jobs["deployment-cloudflare"].needs' "$WORKFLOWS/$workflow-cloudflare.yaml" | grep -q '"delivery-build"'; then
    pass "$workflow: it runs for the two Workers alone, and they are published only after it succeeded"
  else
    fail "$workflow: it runs for the two Workers alone, and they are published only after it succeeded"
  fi
  UPLOADED="$(jq -r '.steps[] | select((.uses // "") | startswith("actions/upload-artifact@")) | .with.name' <<< "$BUILD")"
  DOWNLOADED="$(steps "$workflow" 'step("Get the files of the build").with.name')"
  WORKER_NAME="$(steps "$workflow" 'step("worker").env.CLOUDFLARE_WORKER_NAME')"
  if [[ "$UPLOADED" = "site-of-$WORKER_NAME" ]] && [[ "$DOWNLOADED" = 'site-of-${{ env.CLOUDFLARE_WORKER_NAME }}' ]] \
    && [[ "$(steps "$workflow" 'step("Get the files of the build").if')" = "steps.worker.outputs.environment != ''" ]]; then
    pass "$workflow: the files go from one job to the other under the name of the Worker"
  else
    fail "$workflow: the files go from one job to the other under the name of the Worker"
  fi

  # The build command as both jobs run it. The stand-ins of the toolchain do nothing.
  steps "$workflow" 'step("publish").with.build_command' | sed 's/^\${{ inputs.build_command }}$/mkdir -p dist \&\& echo built > dist\/index.html/' > "$WORK/publish.sh"
  jq -r '.steps[] | select(.name == "Build") | .env.PIPELINES_HOOK' <<< "$BUILD" \
    | sed 's/^\${{ inputs.build_command }}$/mkdir -p dist \&\& echo built > dist\/index.html/' > "$WORK/build.sh"
  mkdir -p "$WORK/app" "$WORK/scripts/global/scripts/languages/dart" "$WORK/toolchain"
  ln -sfn "$SCRIPTS_DIR/global/scripts/deploy" "$WORK/scripts/global/scripts/deploy"
  echo 'dart_ensure_sdk() { :; }' > "$WORK/scripts/global/scripts/languages/dart/common.sh"
  for tool in corepack yarn npm; do printf '#!/bin/sh\n' > "$WORK/toolchain/$tool"; chmod +x "$WORK/toolchain/$tool"; done
  run_build() { # run_build <script> [NAME=value]...
    local script="$1"; shift
    (cd "$WORK/app" && env PATH="$WORK/toolchain:$PATH" RUNNER_TEMP="$WORK" SCRIPTS_DIR="$WORK/scripts" "$@" \
      bash -e -o pipefail -c 'eval "$(cat "$0")"' "$WORK/$script.sh") > "$WORK/build.out" 2>&1
  }
  printf '%s\n' "$OWN_CONFIG" > "$WORK/app/wrangler.toml"; cp "$WORK/app/wrangler.toml" "$WORK/app.before"
  git -C "$WORK/app" init -q
  for script in publish build; do
    rm -rf "$WORK/app/dist"; run_build "$script"
    holds "$workflow: builds where no Worker is named ($script)" \
      "cmp -s '$WORK/app/wrangler.toml' '$WORK/app.before' && grep -qx built '$WORK/app/dist/index.html'"
  done
  rm -rf "$WORK/app/dist" "$WORK/built"; mkdir "$WORK/built"; echo 'from the other job' > "$WORK/built/index.html"
  run_build publish CLOUDFLARE_STAGING_WORKER='example-staging' CLOUDFLARE_PRODUCTION_WORKER='example' \
    SITE_ENVIRONMENT='production' SITE_URL='https://example.com' STATIC_SITE_DIRECTORY='dist' CLOUDFLARE_BUILT_SITE="$WORK/built"
  holds "$workflow: and builds nothing beside the key: it takes the files of the other job" \
    "grep -qx 'name = \"example\"' '$WORK/app/wrangler.toml' && grep -qx 'from the other job' '$WORK/app/dist/index.html'"
  rm -rf "$WORK/app" "$WORK/scripts" "$WORK/toolchain"
done

echo ""
echo "Passed: $PASS"
echo "Failed: $FAIL"
[[ "$FAIL" -eq 0 ]]
