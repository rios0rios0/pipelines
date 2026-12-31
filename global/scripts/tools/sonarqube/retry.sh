#!/usr/bin/env sh
#
# Runs a SonarQube scanner, and runs it again when it failed only because the server was briefly
# away. The ONE implementation of that retry, whichever scanner a job starts:
#
#   retry.sh sonar-scanner    what `run.sh`, beside this script, ends with on every platform
#   retry.sh yarn sonar       what the JavaScript templates of Azure DevOps and GitLab CI run: the
#                             project's own script, which starts the npm scanner
#                             (`sonarqube-scanner`)
#
# A scanner talks to the server from its first call to its last -- the JRE metadata, the server
# version, plugins, rules, metrics, the report upload, the quality gate -- and a server that is
# restarting fails whichever call comes next, with the same exit code a broken analysis gets. On
# 2026-10-21 a consuming organisation's SonarQube, behind Cloudflare, was away for about two
# minutes, and every analysis that ran then failed, each at a different call:
#
#   ERROR Failed to query JRE metadata: Call to URL [<host>/api/v2/analysis/jres?...] failed: Connection reset
#   ERROR Failed to query server version: GET <host>/api/v2/analysis/version failed with HTTP 500 Internal Server Error
#   Caused by: org.sonarqube.ws.client.HttpException: Error 521 on <host>/api/metrics/search?ps=500&p=1 : {...}
#
# The next run of each one reached the server without trouble. A server with nothing listening at
# all, rather than a proxy answering for it, shows up as `Call to URL [...] failed: null` from
# scanner 8.0.1 (the JDK's `ConnectException` carries no message) and as `Failed to connect to
# <host>` once the engine is running.
#
# On 2026-12-31 a consumer's server answered 503 for a few minutes, and two JavaScript analyses
# failed for that alone. Nothing retried the npm scanner, and the second line comes from the engine
# the server gives both scanners, so `sonar-scanner` prints it too and was not retried on it either:
#
#   [ERROR] Bootstrapper: An error occurred: AxiosError: Request failed with status code 503
#   [ERROR] ScannerEngine: Server failed to process report. Please check server logs: HTTP code 503
#
# The exit code cannot tell any of these apart from a real failure, so the scanner's output is
# read: a run is retried only when one of its `ERROR` or `Caused by` lines names a transport
# failure or a 5xx answer, and never once the quality gate has given its verdict -- a failed gate
# is the analysis working. Anything else fails at once, with the scanner's own exit code. The
# output still streams to the job log as it is written; `tee` only keeps a copy to read. The wait
# grows with each attempt, and the defaults keep trying for five minutes, the same budget as the
# Dependency-Track upload: SONARQUBE_ATTEMPTS (5) and SONARQUBE_RETRY_DELAY (30 seconds).
set -e

if [ "$#" -eq 0 ]; then
  echo "Usage: retry.sh <scanner command> [arguments...]" >&2
  exit 1
fi

# What `sonar-scanner` and the engine print. `failed: null` is a refused connection, and also a name
# that does not resolve.
SONARQUBE_TRANSIENT_FAILURE='connection reset|connection refused|failed to connect to|failed: null|timed out|sockettimeoutexception|unexpected end of stream|http 5[0-9][0-9]|error 5[0-9][0-9] on |http code 5[0-9][0-9]'
# What the npm scanner prints before it starts the engine, in the words of Node.js and axios: a 5xx
# answer, a connection refused, reset, closed or timed out, a name that does not resolve.
SONARQUBE_TRANSIENT_FAILURE="$SONARQUBE_TRANSIENT_FAILURE|status code 5[0-9][0-9]|econnrefused|econnreset|socket hang up|socket disconnected before secure tls connection|etimedout|ehostunreach|timeout of [0-9]+ms exceeded|getaddrinfo"
# A JRE or engine download cut half way. The npm scanner leaves the half file in its cache, and the
# next run fails on its checksum and deletes it, so only the run after that downloads it again.
SONARQUBE_TRANSIENT_FAILURE="$SONARQUBE_TRANSIENT_FAILURE|error: aborted|checksum verification failed"

# Succeed when the scanner log $1 shows a server that was unreachable or
# answering 5xx, rather than an analysis that failed on its own terms. The
# second `grep` reads its whole input instead of stopping at the first match
# (`-q`), so the first never dies of SIGPIPE: under `pipefail` that would read
# as "not transient".
sonar_scanner_failure_is_transient() {
  _ss_scanner_log="$1"
  if grep -q 'QUALITY GATE STATUS' "$_ss_scanner_log"; then
    return 1
  fi
  grep -E 'ERROR|Caused by' "$_ss_scanner_log" | grep -Ei "$SONARQUBE_TRANSIENT_FAILURE" > /dev/null
}

# Run the scanner command given as arguments, which is also how the messages name it.
run_sonar_scanner() {
  # A value that is not an integer falls back to the default with a warning,
  # as the Dependency-Track and Semgrep knobs do.
  _ss_attempts="${SONARQUBE_ATTEMPTS:-5}"
  case "$_ss_attempts" in
    '' | *[!0-9]* | 0)
      echo "WARNING: SONARQUBE_ATTEMPTS='$_ss_attempts' is not an integer >= 1; using 5." >&2
      _ss_attempts=5
      ;;
    *) ;;
  esac
  _ss_delay="${SONARQUBE_RETRY_DELAY:-30}"
  case "$_ss_delay" in
    '' | *[!0-9]*)
      echo "WARNING: SONARQUBE_RETRY_DELAY='$_ss_delay' is not an integer >= 0; using 30." >&2
      _ss_delay=30
      ;;
    *) ;;
  esac

  _ss_log="${TMPDIR:-/tmp}/sonar-scanner-output.$$"
  _ss_status="${TMPDIR:-/tmp}/sonar-scanner-status.$$"
  _ss_attempt=1
  while :; do
    # The exit code travels through a file: a pipeline's own status is `tee`'s,
    # and POSIX sh has no `pipefail`. `|| _ss_rc=$?` keeps `set -e` from ending
    # the group before the code is written.
    { _ss_rc=0; "$@" || _ss_rc=$?; echo "$_ss_rc" > "$_ss_status"; } 2>&1 | tee "$_ss_log"
    _ss_rc=$(cat "$_ss_status" 2>/dev/null) || _ss_rc=1
    if [ "${_ss_rc:-1}" -eq 0 ] || ! sonar_scanner_failure_is_transient "$_ss_log"; then
      break
    fi
    if [ "$_ss_attempt" -ge "$_ss_attempts" ]; then
      echo "ERROR: $* could not reach the SonarQube server on all $_ss_attempts attempts." >&2
      break
    fi
    _ss_wait=$((_ss_attempt * _ss_delay))
    echo "$* failed because the SonarQube server was unreachable or answered 5xx (attempt $_ss_attempt of $_ss_attempts); retrying in ${_ss_wait}s." >&2
    sleep "$_ss_wait"
    _ss_attempt=$((_ss_attempt + 1))
  done
  rm -f "$_ss_log" "$_ss_status"
  return "${_ss_rc:-1}"
}

run_sonar_scanner "$@"
