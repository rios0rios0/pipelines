#!/usr/bin/env sh

# Guard a site of plain files that Cloudflare Workers publishes, around its deployment. The site has
# two Workers, one for staging and one for production, which exist already: the API token is meant to
# be limited to those two, and such a token can create none.
#
#   run.sh check       before publishing: refuse an empty setting, a production release that is no
#                      version, a Worker that is missing or closed to this token, and a token that
#                      reaches more than its Workers. Writes
#                      `version_id`, the version now live, to GITHUB_OUTPUT.
#   run.sh configure   write `wrangler.json` in the current folder, for `wrangler deploy` (production)
#                      or `wrangler deploy --env staging`. It names no route and no domain, so a
#                      deployment leaves them as they are.
#   run.sh rollback    make the version CLOUDFLARE_VERSION_ID of the Worker live again.
#
# Variables: SITE_ENVIRONMENT (`staging` or `production`), CLOUDFLARE_STAGING_WORKER,
# CLOUDFLARE_PRODUCTION_WORKER; for `check` and `configure` SITE_URL, the address of that environment;
# for `check` and `rollback` CLOUDFLARE_API_TOKEN and CLOUDFLARE_ACCOUNT_ID; for `check` SITE_VERSION
# and, optionally, SITE_HEADERS (`Name: value` lines); for `configure` STATIC_SITE_DIRECTORY.

set -eu
CLOUDFLARE_API_URL="${CLOUDFLARE_API_URL:-https://api.cloudflare.com/client/v4}"

fail() {
  echo "::error::$1"
  exit 1
}

require() {
  eval "_re_value=\"\${$1:-}\""
  # shellcheck disable=SC2154  # assigned by the eval above
  [ -n "$_re_value" ] || fail "$2 is empty. Hold it at repository level and pass it by name: a secret of an environment never reaches this workflow."
}

# status <path>: the HTTP status of a read in the account, 000 when Cloudflare does not answer.
status() {
  {
    printf 'url = "%s/accounts/%s/%s"\n' "$CLOUDFLARE_API_URL" "$CLOUDFLARE_ACCOUNT_ID" "$1"
    printf 'header = "Authorization: Bearer %s"\n' "$CLOUDFLARE_API_TOKEN"
    printf 'proto = "=https"\nsilent\nmax-time = 30\noutput = "/dev/null"\nwrite-out = "%%{http_code}"\n'
  } | curl --config - || true
}

# refuse_wide_token <path> <what it opens>: a token limited to its Workers cannot read this.
refuse_wide_token() {
  _rw_status="$(status "$1")"
  case "$_rw_status" in
    403) ;;
    200) fail "cloudflare_api_token is too wide: it opens $2, and must change nothing but '$CLOUDFLARE_STAGING_WORKER' and '$CLOUDFLARE_PRODUCTION_WORKER'. Make another one: Manage account > Account API tokens > Create > Start from scratch > scope 'Specified Workers' > these two > Editor." ;;
    *) fail "could not find out whether cloudflare_api_token is limited to its Workers: Cloudflare answered HTTP $_rw_status for $1" ;;
  esac
}

# api <GET|POST>: the deployments of the Worker, on stdout; a failure when Cloudflare does not answer.
# For a POST the body is in `body`. The token travels on stdin, never on a command line.
api() {
  {
    printf 'url = "%s/accounts/%s/workers/scripts/%s/deployments"\n' "$CLOUDFLARE_API_URL" "$CLOUDFLARE_ACCOUNT_ID" "$worker"
    printf 'header = "Authorization: Bearer %s"\n' "$CLOUDFLARE_API_TOKEN"
    printf 'request = "%s"\nproto = "=https"\nsilent\nshow-error\nmax-time = 30\n' "$1"
    if [ "$1" = 'POST' ]; then
      printf 'header = "Content-Type: application/json"\ndata = "%s"\n' "$(printf '%s' "$body" | sed 's/"/\\"/g')"
    fi
  } | curl --config -
}

# refusal <answer>: what Cloudflare says about a request it refused.
refusal() {
  printf '%s' "$1" | jq -r '[.errors[]?.message] | join("; ")'
}

require CLOUDFLARE_STAGING_WORKER 'staging_worker'
require CLOUDFLARE_PRODUCTION_WORKER 'production_worker'
[ "$CLOUDFLARE_STAGING_WORKER" != "$CLOUDFLARE_PRODUCTION_WORKER" ] \
  || fail "staging_worker and production_worker are both '$CLOUDFLARE_STAGING_WORKER': staging would be published to the visitors"

if [ "${SITE_ENVIRONMENT:-}" = 'production' ]; then
  worker="$CLOUDFLARE_PRODUCTION_WORKER"
else
  worker="$CLOUDFLARE_STAGING_WORKER"
fi

# is_workers_dev: whether the site's address is the one Cloudflare gives a Worker. Leaves it in `host`.
is_workers_dev() {
  host="${SITE_URL#https://}"
  host="${host%%/*}"
  case "$host" in
    *.workers.dev) return 0 ;;
    *) return 1 ;;
  esac
}

check() {
  require CLOUDFLARE_API_TOKEN 'cloudflare_api_token'
  require CLOUDFLARE_ACCOUNT_ID 'cloudflare_account_id'
  require SITE_URL "${SITE_ENVIRONMENT:-}_url"

  if [ "$SITE_ENVIRONMENT" = 'production' ] \
    && ! printf '%s\n' "$SITE_VERSION" | grep -qE '^v?[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.+-]+)?$'; then
    fail "production takes a version tag, and '$SITE_VERSION' is not one"
  fi

  empty_header="$(printf '%s\n' "${SITE_HEADERS:-}" | sed -n 's/^[[:space:]]*\([^:]*\):[[:space:]]*$/\1/p' | paste -sd ' ' -)"
  [ -z "$empty_header" ] || fail "smoke_headers names $empty_header without a value: the secret behind it is empty"

  # Which domain a Worker serves is not asked: a token limited to one Worker cannot read it. The check
  # after the deployment finds a wrong one, because the new version never answers there.
  if is_workers_dev; then
    [ "${host%%.*}" = "$worker" ] || fail "$host is not the address of the Worker '$worker'"
  fi

  answer="$(api GET)" || fail 'Cloudflare did not answer'
  [ "$(printf '%s' "$answer" | jq -r '.success')" = 'true' ] \
    || fail "the Worker '$worker' does not exist or this token may not use it: $(refusal "$answer")"

  refuse_wide_token 'pages/projects' 'every Pages project of the account'
  refuse_wide_token 'workers/subdomain' 'the Workers of the whole account'

  echo "The Worker '$worker' exists, and this token reaches only the Workers it was made for."
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf 'version_id=%s\n' \
      "$(printf '%s' "$answer" | jq -r '.result.deployments[0].versions // [] | max_by(.percentage).version_id // empty')" >> "$GITHUB_OUTPUT"
  fi
}

configure() {
  for own in wrangler.json wrangler.jsonc wrangler.toml; do
    [ ! -e "$own" ] || fail "the project has a $own of its own, and this pipeline writes that file itself"
  done
  require SITE_URL "${SITE_ENVIRONMENT:-}_url"
  # On only when it is the site's address: a site with a host of its own has no second address.
  workers_dev='false'
  if is_workers_dev; then
    workers_dev='true'
  fi
  # The settings the browser checks serve the folder with, so that both answer the same way.
  jq --arg directory "./$STATIC_SITE_DIRECTORY" --arg worker "$worker" --arg environment "$SITE_ENVIRONMENT" \
    --argjson workers_dev "$workers_dev" \
    '.assets.directory = $directory
     | {name: $worker, workers_dev: $workers_dev, preview_urls: false} as $own
     | . + $own + if $environment == "production" then {} else {env: {($environment): $own}} end' \
    "$(dirname "$(realpath "$0")")/../../../languages/static/browser/worker.json" > wrangler.json
}

rollback() {
  [ -n "${CLOUDFLARE_VERSION_ID:-}" ] || fail "there is no earlier version of '$worker' to go back to"
  body="$(jq --null-input --compact-output --arg id "$CLOUDFLARE_VERSION_ID" \
    '{strategy: "percentage", versions: [{version_id: $id, percentage: 100}],
      annotations: {"workers/message": "went back: the check of the next version failed"}}')"
  answer="$(api POST)" || fail 'Cloudflare did not answer; the new version is still live'
  [ "$(printf '%s' "$answer" | jq -r '.success')" = 'true' ] \
    || fail "Cloudflare refused to go back, so the new version is still live: $(refusal "$answer")"
  echo "::warning::'$worker' is back on version $CLOUDFLARE_VERSION_ID, the one before this release. Use \"Re-run all jobs\" to publish again: \"Re-run failed jobs\" only repeats the check, against the old version."
}

case "${1:-}" in
  check) check ;;
  configure) configure ;;
  rollback) rollback ;;
  *) fail "usage: run.sh check|configure|rollback" ;;
esac
