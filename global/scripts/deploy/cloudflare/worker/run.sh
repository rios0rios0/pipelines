#!/usr/bin/env sh

# Guard a site that Cloudflare Workers publishes, around its deployment. The site has
# two Workers, one for staging and one for production, which exist already: the API token is meant to
# be limited to those two, and such a token can create none.
#
#   run.sh check       before publishing: refuse an empty setting, a production release that is no
#                      version, a Worker that is missing or closed to this token, and a token that
#                      reaches more than its Workers. Writes
#                      `version_id`, the version now live, to GITHUB_OUTPUT.
#   run.sh configure   write `wrangler.json` in the current folder, for `wrangler deploy`. It names
#                      no route and no domain, so a deployment leaves them as they are. For a site of
#                      plain files.
#   run.sh complete    the same for a project with code of its own: write into the project's own
#                      `wrangler.toml` what differs between staging and production, which is the name of
#                      the Worker, its second addresses and the variables CLOUDFLARE_WORKER_VARS names.
#                      Before that it puts the files of CLOUDFLARE_BUILT_SITE, when it is set, in
#                      STATIC_SITE_DIRECTORY.
#   run.sh wait        after publishing: return when SITE_URL answers the version file of SITE_COMMIT,
#                      five times in a row, because Cloudflare mixes old and new answers for a while.
#   run.sh rollback    make the version CLOUDFLARE_VERSION_ID of the Worker live again, when the live
#                      one is the one this run published. It leaves the Worker alone when this run
#                      published nothing, when somebody published another version meanwhile, or when the
#                      site's firewall refuses this machine, whose check then says nothing about the page.
#
# Variables: SITE_ENVIRONMENT (`staging` or `production`), CLOUDFLARE_STAGING_WORKER,
# CLOUDFLARE_PRODUCTION_WORKER; SITE_URL, the address of that environment; for `check` and `rollback`
# CLOUDFLARE_API_TOKEN, CLOUDFLARE_ACCOUNT_ID, SITE_VERSION (the message of the deployment) and,
# optionally, SITE_HEADERS (`Name: value` lines) and SITE_USER_AGENT; for `check` SITE_ROLLBACK, `true` on a
# rollback somebody asked for; for `configure` STATIC_SITE_DIRECTORY; for `complete` CLOUDFLARE_BUILT_SITE, a folder another job filled, and CLOUDFLARE_WORKER_VARS, names of variables of this shell,
# separated by spaces or lines; for `wait` SITE_COMMIT, STATIC_VERSION_FILE and, optionally,
# SITE_HEADERS and SITE_USER_AGENT.

set -eu
CLOUDFLARE_API_URL="${CLOUDFLARE_API_URL:-https://api.cloudflare.com/client/v4}"

fail() {
  echo "::error::$1"
  exit 1
}

require() {
  _re_variable="$1"
  _re_title="$2"
  eval "_re_value=\"\${$_re_variable:-}\""
  # shellcheck disable=SC2154  # assigned by the eval above
  [ -n "$_re_value" ] || fail "$_re_title is empty. Hold it at repository level and pass it by name: a secret of an environment never reaches this workflow."
}

# status <path>: the HTTP status of a read in the account, 000 when Cloudflare does not answer.
status() {
  _st_path="$1"
  {
    printf 'url = "%s/accounts/%s/%s"\n' "$CLOUDFLARE_API_URL" "$CLOUDFLARE_ACCOUNT_ID" "$_st_path"
    printf 'header = "Authorization: Bearer %s"\n' "$CLOUDFLARE_API_TOKEN"
    printf 'proto = "=https"\nsilent\nmax-time = 30\noutput = "/dev/null"\nwrite-out = "%%{http_code}"\n'
  } | curl --config - || true
}

# refuse_wide_token <path> <what it opens>: a token limited to its Workers cannot read this.
refuse_wide_token() {
  _rw_url="$1"
  _rw_opens="$2"
  _rw_status="$(status "$_rw_url")"
  case "$_rw_status" in
    403) ;;
    200) fail "cloudflare_api_token is too wide: it opens $_rw_opens, and must change nothing but '$CLOUDFLARE_STAGING_WORKER' and '$CLOUDFLARE_PRODUCTION_WORKER'. Make another one: Manage account > Account API tokens > Create > Start from scratch > scope 'Specified Workers' > these two > Editor." ;;
    *) fail "could not find out whether cloudflare_api_token is limited to its Workers: Cloudflare answered HTTP $_rw_status for $_rw_url" ;;
  esac
}

# api <GET|POST>: the deployments of the Worker, on stdout; a failure when Cloudflare does not answer.
# For a POST the body is in `body`. The token travels on stdin, never on a command line.
api() {
  _ap_method="$1"
  {
    printf 'url = "%s/accounts/%s/workers/scripts/%s/deployments"\n' "$CLOUDFLARE_API_URL" "$CLOUDFLARE_ACCOUNT_ID" "$worker"
    printf 'header = "Authorization: Bearer %s"\n' "$CLOUDFLARE_API_TOKEN"
    printf 'request = "%s"\nproto = "=https"\nsilent\nshow-error\nmax-time = 30\n' "$_ap_method"
    if [ "$_ap_method" = 'POST' ]; then
      printf 'header = "Content-Type: application/json"\ndata = "%s"\n' "$(printf '%s' "$body" | sed 's/"/\\"/g')"
    fi
  } | curl --config -
}

# live_version <answer of `api GET`>: the version most visitors get, empty when there is none.
live_version() {
  _lv_answer="$1"
  printf '%s' "$_lv_answer" | jq -r '.result.deployments[0].versions // [] | max_by(.percentage).version_id // empty'
}

# refusal <answer>: what Cloudflare says about a request it refused.
refusal() {
  _rf_answer="$1"
  printf '%s' "$_rf_answer" | jq -r '[.errors[]?.message] | join("; ")'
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

# site_request <path>: one request to the site as its firewall knows our checks, as curl reads it. No
# redirect is followed, and a `workers.dev` address has no firewall, so no key goes there.
site_request() {
  printf 'url = "%s/%s"\n' "${SITE_URL%/}" "$1"
  printf 'proto = "=https"\nsilent\nmax-time = 20\n'
  if [ -n "${SITE_USER_AGENT:-}" ]; then
    printf 'user-agent = "%s"\n' "$SITE_USER_AGENT"
  fi
  if ! is_workers_dev; then
    printf '%s\n' "${SITE_HEADERS:-}" | sed -n 's/^[[:space:]]*\([^:[:space:]][^:]*:.*\)$/header = "\1"/p'
  fi
}

# refused_by_firewall: whether what stands in front of the site refuses this machine although it shows
# its key. Without a key nobody promised that the site answers, so the question means nothing.
# A page can answer 403 by itself, and then it is broken and must be repaired. Its answer carries the
# site's own security headers. Cloudflare's block page has neither of the two below, and a challenge,
# which can have them, names itself in `cf-mitigated`.
refused_by_firewall() {
  [ -n "${SITE_URL:-}" ] && [ -n "${SITE_HEADERS:-}" ] && ! is_workers_dev || return 1
  site_answer="$({ site_request ''; printf 'dump-header = "-"\noutput = "/dev/null"\nwrite-out = "status %%{http_code}"\n'; } | curl --config - || true)"
  printf '%s\n' "$site_answer" | grep -qx 'status 403' || return 1
  printf '%s\n' "$site_answer" | grep -qi '^cf-mitigated:' && return 0
  ! printf '%s\n' "$site_answer" | grep -qiE '^(content-security-policy|x-content-type-options):'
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

  # Asked before anything is published: the check afterwards could not see the page, and a good release
  # would be taken for a broken one. A rollback on purpose passes: it is the way out of a bad release, and
  # nothing takes it back.
  if [ "${SITE_ROLLBACK:-}" != 'true' ] && refused_by_firewall; then
    fail "$SITE_URL refuses this machine with HTTP 403 although it sends smoke_headers, so nothing was published: the key is wrong, or the firewall no longer knows it. A run with allow_rollback still publishes an older release."
  fi

  answer="$(api GET)" || fail 'Cloudflare did not answer'
  [ "$(printf '%s' "$answer" | jq -r '.success')" = 'true' ] \
    || fail "the Worker '$worker' does not exist or this token may not use it: $(refusal "$answer")"

  refuse_wide_token 'pages/projects' 'every Pages project of the account'
  refuse_wide_token 'workers/subdomain' 'the Workers of the whole account'

  echo "The Worker '$worker' exists, and this token reaches only the Workers it was made for."
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf 'version_id=%s\n' "$(live_version "$answer")" >> "$GITHUB_OUTPUT"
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
  jq --arg directory "./$STATIC_SITE_DIRECTORY" --arg worker "$worker" --argjson workers_dev "$workers_dev" \
    '.assets.directory = $directory | . + {name: $worker, workers_dev: $workers_dev, preview_urls: false}' \
    "$(dirname "$(realpath "$0")")/../../../languages/static/browser/worker.json" > wrangler.json
}

# complete_config: the values are written as JSON strings, which TOML reads the same way. Top-level keys go
# first and tables last, because TOML gives a key to the table above it.
# take_built_site: put the files another job built where the project's `wrangler.toml` looks for them. That
# job ran other people's packages, so it may add nothing to what the commit holds, and no link: wrangler
# would publish the file behind it, and on this machine that can be the key.
take_built_site() {
  [ -d "$CLOUDFLARE_BUILT_SITE" ] || fail 'the files of the build are not here'
  [ -n "${STATIC_SITE_DIRECTORY:-}" ] || fail 'output_directory is empty'
  kept="$(git ls-files -- "$STATIC_SITE_DIRECTORY")" || fail "output_directory '$STATIC_SITE_DIRECTORY' is not a folder of the project"
  [ -z "$kept" ] || fail "output_directory '$STATIC_SITE_DIRECTORY' holds files of the commit, and the build must not replace them"
  links="$(find "$CLOUDFLARE_BUILT_SITE" ! -type f ! -type d)"
  [ -z "$links" ] || fail 'the build handed over a link, and only files are published'
  rm -rf "$STATIC_SITE_DIRECTORY"
  mkdir -p "$(dirname "$STATIC_SITE_DIRECTORY")"
  mv "$CLOUDFLARE_BUILT_SITE" "$STATIC_SITE_DIRECTORY"
}

complete_config() {
  if [ -n "${CLOUDFLARE_BUILT_SITE:-}" ]; then
    take_built_site
  fi
  for own in wrangler.json wrangler.jsonc; do
    [ ! -e "$own" ] || fail "the project has a $own, and this pipeline completes a wrangler.toml"
  done
  [ -f wrangler.toml ] || fail 'the project has no wrangler.toml, which must name its code (main) and its files ([assets])'
  taken="$(awk '
    /^[ \t]*\[/ { table = 1 }
    /^[ \t]*\[+[ \t]*(vars|env|routes|build)[ \t]*[.\]]/ { print; next }
    !table && /^[ \t]*(name|route|routes|workers_dev|preview_urls|vars|env|build)[ \t]*[.=]/ { print }
  ' wrangler.toml | paste -sd ' ' -)"
  [ -z "$taken" ] || fail "wrangler.toml sets what this pipeline writes itself, a route, or a build command, which would run beside the key: $taken"
  require SITE_URL "${SITE_ENVIRONMENT:-}_url"
  workers_dev='false'
  if is_workers_dev; then
    workers_dev='true'
  fi

  vars=''
  for variable in ${CLOUDFLARE_WORKER_VARS:-}; do
    printf '%s\n' "$variable" | grep -qE '^[A-Za-z_][A-Za-z0-9_]*$' || fail "worker_vars holds '$variable', which is no name of a variable"
    value="$(jq --null-input --arg name "$variable" 'env[$name] // ""')"
    [ "$value" != '""' ] || fail "worker_vars names $variable, which is empty: the Worker would run without it"
    vars="$vars$variable = $value
"
  done

  # No `[env.staging]`: wrangler would leave the project's bindings and `define` out of staging.
  {
    printf 'name = "%s"\nworkers_dev = %s\npreview_urls = false\n\n' "$worker" "$workers_dev"
    cat wrangler.toml
    printf '\n[vars]\n%s' "$vars"
  } > wrangler.toml.new
  mv wrangler.toml.new wrangler.toml
  echo "wrangler.toml publishes to '$worker', with the variables: ${CLOUDFLARE_WORKER_VARS:-none}"
}

# published_commit: the commit the version file of the address names, empty when it names none.
published_commit() {
  { site_request "$STATIC_VERSION_FILE"; printf 'fail\n'; } | curl --config - 2> /dev/null | jq -r '.commit // empty' 2> /dev/null || true
}

wait_for_version() {
  require SITE_URL "${SITE_ENVIRONMENT:-}_url"
  require SITE_COMMIT 'the commit'
  require STATIC_VERSION_FILE 'version_file'
  attempt=0
  seen=0
  while [ "$attempt" -lt "${SITE_WAIT_ATTEMPTS:-100}" ]; do
    attempt=$((attempt + 1))
    answered="$(published_commit)"
    if [ "$answered" = "$SITE_COMMIT" ]; then
      seen=$((seen + 1))
      if [ "$seen" -ge 5 ]; then
        echo "$SITE_URL answers the new version."
        return 0
      fi
    else
      seen=0
    fi
    sleep "${SITE_WAIT_SECONDS:-3}"
  done
  fail "$SITE_URL/$STATIC_VERSION_FILE does not name the commit $SITE_COMMIT; the last answer named '${answered:-nothing}'. Either the address does not belong to the Worker '$worker', or something in front of it refuses this check."
}

rollback() {
  require SITE_VERSION 'the version'
  # Asked first, because the site may take its time: between reading what is live and changing it, another
  # run or a person could publish.
  refused='false'
  if refused_by_firewall; then
    refused='true'
  fi
  answer="$(api GET)" || fail "Cloudflare did not answer; '$worker' may still serve the version of this run"
  [ "$(printf '%s' "$answer" | jq -r '.success')" = 'true' ] \
    || fail "could not read which version of '$worker' is live, so nothing was changed: $(refusal "$answer")"
  if [ "$(live_version "$answer")" = "${CLOUDFLARE_VERSION_ID:-}" ]; then
    echo "This run published nothing to '$worker', so there is nothing to take back."
    return 0
  fi
  # `wrangler deploy --message` leaves the version there. Another one is a release of another run, or
  # what somebody published by hand: that one is not for this run to judge.
  published="$(printf '%s' "$answer" | jq -r '.result.deployments[0].annotations["workers/message"] // empty')"
  if [ "$published" != "$SITE_VERSION" ]; then
    echo "::warning::'$worker' serves '${published:-a version without a message}' and not '$SITE_VERSION' of this run, so it was left as it is."
    return 0
  fi
  if [ "$refused" = 'true' ]; then
    echo "::warning::'$worker' keeps '$SITE_VERSION': $SITE_URL refuses this machine with HTTP 403 although it sends smoke_headers, so the check saw the firewall and not the page. Look at the page yourself."
    return 0
  fi
  [ -n "${CLOUDFLARE_VERSION_ID:-}" ] || fail "there is no earlier version of '$worker' to go back to"
  body="$(jq --null-input --compact-output --arg id "$CLOUDFLARE_VERSION_ID" \
    '{strategy: "percentage", versions: [{version_id: $id, percentage: 100}],
      annotations: {"workers/message": "went back: the check of the next version failed"}}')"
  answer="$(api POST)" || fail 'Cloudflare did not answer; the new version is still live'
  [ "$(printf '%s' "$answer" | jq -r '.success')" = 'true' ] \
    || fail "Cloudflare refused to go back, so the new version is still live: $(refusal "$answer")"
  echo "::warning::'$worker' is back on version $CLOUDFLARE_VERSION_ID, the one before this release. \"Re-run failed jobs\" publishes again."
}

case "${1:-}" in
  check) check ;;
  configure) configure ;;
  complete) complete_config ;;
  wait) wait_for_version ;;
  rollback) rollback ;;
  *) fail "usage: run.sh check|configure|complete|wait|rollback" ;;
esac
