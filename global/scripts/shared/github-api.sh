#!/usr/bin/env sh
# shellcheck shell=sh
#
# github-api.sh -- one GitHub REST request, with the token kept off every command line.
# SOURCED, never executed: it carries no executable bit.
#
# The release scripts beside it (`release-state.sh`, `release-publish.sh`, `attestation-gate.sh`,
# `attestation-asset.sh`) each make a handful of calls, and each call has the same three needs,
# which are easy to get subtly wrong one copy at a time:
#
#   - the token travels in a curl config read from stdin. On a self-hosted runner argv is
#     readable in `ps` by every process on the host, and `printf` is a shell builtin, so the
#     token is never on any process's argv. `promote-release.sh` passes it the same way;
#   - the transport is pinned to HTTPS, redirects included (`--proto '=https' --proto-redir
#     '=https'`): `GITHUB_API_URL` is overridable and the bearer token is on the request;
#   - redirects are NOT followed. A renamed repository answers 301, and a write that follows a
#     redirect can apply twice, so the status is handed back and the caller says what it means.
#
# github_api <method> <url> <response-file> [<json-body>]
#
# Prints the HTTP status -- `000` when no answer arrived at all (DNS, TLS, timeout, reset) --
# and writes the body to <response-file> and curl's own complaint, if any, to
# <response-file>.err. Reads `GH_TOKEN`. A 5xx or a `000` is asked again, up to
# `GITHUB_API_ATTEMPTS` times (default 3) with `GITHUB_API_RETRY_DELAY` seconds between tries
# (default 5): every request made here is a read or a write that is safe to repeat (a GET, a
# PATCH that sets a value, a POST the API refuses). Any other status is the caller's to judge,
# because what a 403 or a 404 means differs from one call to the next.
github_api() {
  _ga_body="${4:-}"
  _ga_method="$1"
  _ga_url="$2"
  _ga_out="$3"
  _ga_attempts="${GITHUB_API_ATTEMPTS:-3}"
  _ga_delay="${GITHUB_API_RETRY_DELAY:-5}"
  _ga_try=1
  : > "${_ga_out}.err"
  while :; do
    # Emptied before every try: curl creates the output file on the first byte it receives, so
    # an answer without a body (a 204, a dropped connection) would leave the previous one there.
    : > "$_ga_out"
    if [ "$#" -ge 4 ]; then
      _ga_status="$(printf 'header = "Authorization: Bearer %s"\n' "${GH_TOKEN:-}" | curl --silent --show-error \
        --config - \
        --proto '=https' --proto-redir '=https' \
        --output "$_ga_out" \
        --write-out '%{http_code}' \
        --request "$_ga_method" \
        --header 'Accept: application/vnd.github+json' \
        --header 'Content-Type: application/json' \
        --header 'X-GitHub-Api-Version: 2022-11-28' \
        --data "$_ga_body" \
        "$_ga_url" 2>> "${_ga_out}.err")" || _ga_status='000'
    else
      _ga_status="$(printf 'header = "Authorization: Bearer %s"\n' "${GH_TOKEN:-}" | curl --silent --show-error \
        --config - \
        --proto '=https' --proto-redir '=https' \
        --output "$_ga_out" \
        --write-out '%{http_code}' \
        --request "$_ga_method" \
        --header 'Accept: application/vnd.github+json' \
        --header 'X-GitHub-Api-Version: 2022-11-28' \
        "$_ga_url" 2>> "${_ga_out}.err")" || _ga_status='000'
    fi
    case "$_ga_status" in
      5* | 000)
        if [ "$_ga_try" -lt "$_ga_attempts" ]; then
          echo "HTTP ${_ga_status} from ${_ga_method} ${_ga_url} (attempt ${_ga_try} of ${_ga_attempts}); retrying in ${_ga_delay}s." >&2
          sleep "$_ga_delay"
          _ga_try=$((_ga_try + 1))
          continue
        fi
        ;;
      *) ;;
    esac
    break
  done
  printf '%s' "$_ga_status"
}

# github_api_upload <url> <file> <response-file>
#
# One upload of a release asset: POSTs the bytes of <file> to <url>, a release's `upload_url`
# with its `{?name,label}` template replaced by `?name=<asset>`. The token, the HTTPS pin and the
# unfollowed redirects are `github_api`'s. Prints the HTTP status, `000` when no answer arrived,
# and writes the body and curl's complaint as `github_api` does. Asked ONCE, unlike `github_api`:
# an upload whose answer was lost may have landed all the same, and the API refuses a second
# asset of the same name, so the caller looks at the release's assets before it tries again.
github_api_upload() {
  _gu_url="$1"
  _gu_file="$2"
  _gu_out="$3"
  : > "${_gu_out}.err"
  : > "$_gu_out"
  _gu_status="$(printf 'header = "Authorization: Bearer %s"\n' "${GH_TOKEN:-}" | curl --silent --show-error \
    --config - \
    --proto '=https' --proto-redir '=https' \
    --output "$_gu_out" \
    --write-out '%{http_code}' \
    --request POST \
    --header 'Accept: application/vnd.github+json' \
    --header 'Content-Type: application/octet-stream' \
    --header 'X-GitHub-Api-Version: 2022-11-28' \
    --data-binary "@${_gu_file}" \
    "$_gu_url" 2>> "${_gu_out}.err")" || _gu_status='000'
  printf '%s' "$_gu_status"
}

# github_api_excerpt <response-file> -- the start of an answer, on one line, for an error message.
# GitHub's error bodies are short JSON objects whose `message` says what went wrong; the excerpt
# shows it without the step having to parse anything.
github_api_excerpt() {
  _ge_answer="$1"
  printf '%s %s' "$(head -c 400 "$_ge_answer" 2> /dev/null | tr '\n' ' ')" "$(head -c 200 "$_ge_answer.err" 2> /dev/null | tr '\n' ' ')"
}

# github_api_tag_path <tag> -- a tag as one path segment of a URL.
#
# A prefixed tag can hold a slash (`app/1.2.3`), and `releases/tags/app/1.2.3` is a different
# route from `releases/tags/app%2F1.2.3`; `%` and `#` would be read as an escape and a fragment.
# A git tag cannot hold a space, `?`, `~`, `^`, `:` or `\`, so these three are all that need it.
github_api_tag_path() {
  _gat_tag="$1"
  printf '%s' "$_gat_tag" | sed -e 's/%/%25/g' -e 's|/|%2F|g' -e 's/#/%23/g'
}
