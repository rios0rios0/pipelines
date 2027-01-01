#!/usr/bin/env sh
# OWASP Dependency-Check runner shared by the GitHub Actions, GitLab CI and Azure DevOps Java pipelines.
#
# Dependency-Check resolves findings against a local H2 copy of the NVD (~350k CVE records). Building
# that copy is the expensive part, and the NVD API rate limits it *per source IP*: 5 requests per
# rolling 30s unauthenticated, 50 with an API key. Hosted CI runners share their egress IPs with every
# other project on the platform, so an unauthenticated bootstrap spends most of its time in 429 backoff
# and does not finish in a usable amount of time (~174 pages, observed at 5h+ and still climbing).
#
# Five things keep that from happening here, and keep the cached database honest:
#
#   1. The API key reaches the tool. Neither plugin picks NVD_API_KEY up from the environment on its
#      own -- Maven wants a `nvdApiKey*` user property, Gradle wants the `dependencyCheck.nvd.apiKey`
#      extension -- so exporting the variable alone is a no-op. Maven is handed the *name* of the
#      variable rather than its value: `-DnvdApiKey=...` would land the secret in `mvn -X` output
#      (GHSA-qqhq-8r2c-c3f5), and `-DnvdApiKeyEnvironmentVariable` exists for exactly this reason.
#
#   2. With no key, the NVD datafeed replaces the API. The feeds are a handful of gzipped JSON files
#      with no rate limit, so a keyless project still gets a usable scan instead of a hung job.
#
#   3. The database is pinned to one absolute, cacheable directory. The plugins otherwise default it
#      into ~/.m2 and $GRADLE_USER_HOME respectively, where the pipelines were not caching it.
#
#   4. The API only tops up a RECENT database. The delta of an old one can be most of the NVD, which
#      the API serves as slowly as a cold build, so a database last completed more than
#      NVD_API_MAX_AGE_DAYS ago is refreshed from the datafeed instead -- about three minutes.
#
#   5. The database counts as complete only when the analysis wrote a report recording no exception,
#      never because the build tool exited 0: a project that sets `failOnError=false` exits 0 when the
#      NVD download fails, having scanned nothing or scanned against a partial database.
#
# Environment:
#   NVD_API_KEY               NVD API key -- https://nvd.nist.gov/developers/request-an-api-key
#   NVD_DATAFEED_URL          NVD datafeed to use instead of the API; '{0}' expands to each year
#   NVD_VALID_FOR_HOURS       how long a cached database is reused before refreshing (default 24)
#   NVD_API_MAX_AGE_DAYS      oldest cached database the API tops up; older ones use the datafeed (default 7)
#   DEPENDENCY_CHECK_DATA_DIR where the H2 database lives (default ./.owasp) -- this is what to cache

set -e

if [ -z "$SCRIPTS_DIR" ]; then
  SCRIPTS_DIR="$(echo "$(dirname "$(realpath "$0")")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi
TOOL_NAME="dependency-check" . "$SCRIPTS_DIR/global/scripts/shared/cleanup.sh"

# NIST's own JSON 2.0 feeds. Dependency-Check reconstructs the cache metadata from the `.meta` files
# these ship, so no self-hosted mirror is needed; point NVD_DATAFEED_URL at a `vulnz` mirror to use one.
DEFAULT_DATAFEED_URL='https://nvd.nist.gov/feeds/json/cve/2.0/nvdcve-2.0-{0}.json.gz'

# Both plugins reject a relative data directory.
dataDirectory="${DEPENDENCY_CHECK_DATA_DIR:-$(pwd)/.owasp}"
case "$dataDirectory" in
  /*) ;;
  *) dataDirectory="$(pwd)/$dataDirectory" ;;
esac
mkdir -p "$dataDirectory"

reportDirectory="$(pwd)/$REPORT_PATH"
validForHours="${NVD_VALID_FOR_HOURS:-24}"
datafeedUrl="${NVD_DATAFEED_URL:-}"

# Azure DevOps substitutes nothing for an undefined variable: `$(NVD_API_KEY)` arrives verbatim. Left
# alone it would be handed to the NVD as a key, earning 403s on every request -- worse than having no
# key at all, because the datafeed fallback below would never engage.
case "${NVD_API_KEY:-}" in
  '$('*) NVD_API_KEY='' ;;
  *) ;;
esac
case "${NVD_DATAFEED_URL:-}" in
  '$('*) datafeedUrl='' ;;
  *) ;;
esac
export NVD_API_KEY

apiMaxAgeDays="${NVD_API_MAX_AGE_DAYS:-7}"
case "$apiMaxAgeDays" in
  '$('*) apiMaxAgeDays=7 ;;
  *) ;;
esac
case "$apiMaxAgeDays" in
  ''|*[!0-9]*)
    echo "ERROR: NVD_API_MAX_AGE_DAYS must be a whole number of days; got '$apiMaxAgeDays'." >&2
    exit 1
    ;;
  *) ;;
esac

# A run that populated the database all the way through leaves this marker behind; one killed
# mid-download does not. The marker -- not the mere presence of the H2 file -- is what makes a cached
# directory trustworthy, because a cancelled run leaves a partial `odc.mv.db` that looks identical to
# a good one on disk. It decides the update mechanism below, and the GitHub Actions job keys its
# `cache/save` off the same file so a partial database is never published to the cache.
completionMarker="$dataDirectory/.odc-complete"
databaseIsWarm='false'
databaseAgeDays=''
if [ -f "$completionMarker" ] && [ -f "$dataDirectory/odc.mv.db" ]; then
  databaseIsWarm='true'
  # The marker's first line is the epoch second the run that wrote it finished. A marker from before
  # it carried one holds only an ISO date, and a damaged one holds anything: either leaves the age
  # unknown, which the API path below treats as too old. A leading zero would read as octal.
  completedAt="$(head -n 1 "$completionMarker")"
  case "$completedAt" in
    ''|0*|*[!0-9]*) ;;
    *) databaseAgeDays=$(( ($(date -u '+%s') - completedAt) / 86400 )) ;;
  esac
fi

# The API and the datafeed are chosen per *run state*, not per credential. A key makes the incremental
# update fast, but it does not make the initial ~350k-record bootstrap survivable: even authenticated,
# hosted runners share egress IPs and the observed throughput is ~30 records/s, i.e. >3h for a cold
# build -- far past any sane job timeout, so the job is cancelled and starts over next time. The
# datafeed is a handful of gzipped files with no rate limit, so it is always the right way to *build*
# the database; the API is the right way to *top up a recent one*. The delta of an old database is
# not small -- NVD re-touches records in bulk -- and the API serves it at the same ~30 records/s, so
# past NVD_API_MAX_AGE_DAYS the datafeed refreshes it instead, in about three minutes.
if [ -n "${NVD_API_KEY:-}" ] && [ "$databaseIsWarm" = 'true' ] \
  && [ -n "$databaseAgeDays" ] && [ "$databaseAgeDays" -le "$apiMaxAgeDays" ]; then
  echo "NVD API key found and a complete database from $databaseAgeDays day(s) ago is cached: updating the delta over the authenticated NVD API (50 requests / 30s)."
elif [ -n "${NVD_API_KEY:-}" ]; then
  if [ -z "$datafeedUrl" ]; then
    datafeedUrl="$DEFAULT_DATAFEED_URL"
  fi
  if [ "$databaseIsWarm" = 'true' ]; then
    if [ -n "$databaseAgeDays" ]; then
      echo "NVD API key found and a complete CVE database is cached, but it was completed $databaseAgeDays days ago (the API tops up one from the last $apiMaxAgeDays days)."
    else
      echo "NVD API key found and a complete CVE database is cached, but its marker does not record when it was completed."
    fi
    echo "Refreshing it from the NVD datafeed at $datafeedUrl instead of the API: the delta of an old"
    echo "database can be most of the NVD, which the API does not serve inside a CI job timeout."
  else
    echo "NVD API key found, but no complete CVE database is cached yet."
    echo "Bootstrapping from the NVD datafeed at $datafeedUrl instead of the API: a cold API build"
    echo "downloads ~350k records at a rate that does not finish inside a CI job timeout. Subsequent"
    echo "runs that restore a complete database from the last $apiMaxAgeDays days will use the authenticated API for the delta."
  fi
else
  if [ -z "$datafeedUrl" ]; then
    datafeedUrl="$DEFAULT_DATAFEED_URL"
  fi
  echo "WARNING: NVD_API_KEY is not set."
  echo "WARNING: falling back to the NVD datafeed at $datafeedUrl."
  echo "WARNING: the unauthenticated NVD API is limited to 5 requests / 30s shared across every job"
  echo "WARNING: leaving this runner's IP, which is why a keyless API bootstrap does not finish."
  echo "WARNING: request a free key at https://nvd.nist.gov/developers/request-an-api-key and expose"
  echo "WARNING: it to this job as the NVD_API_KEY secret for faster and fresher scans."
fi

echo "Dependency-Check CVE database: $dataDirectory (reused for $validForHours hours before refreshing)."

run_maven() {
  # `nvdApiKeyEnvironmentVariable` passes the *name* of the variable, keeping the key itself out of the
  # process arguments and out of `mvn -X` output.
  set -- \
    '--batch-mode' \
    '--no-transfer-progress' \
    'org.owasp:dependency-check-maven:check' \
    "-DdataDirectory=$dataDirectory" \
    "-Dodc.outputDirectory=$reportDirectory" \
    '-Dformat=ALL' \
    "-DnvdValidForHours=$validForHours"

  if [ -n "${NVD_API_KEY:-}" ]; then
    set -- "$@" '-DnvdApiKeyEnvironmentVariable=NVD_API_KEY'
  fi
  if [ -n "$datafeedUrl" ]; then
    set -- "$@" "-DnvdDatafeedUrl=$datafeedUrl"
  fi

  mvn "$@"
}

run_gradle() {
  gradleCommand='gradle'
  if [ -x './gradlew' ]; then
    gradleCommand='./gradlew'
  fi

  # The Gradle plugin reads its settings only from the `dependencyCheck` extension -- it ignores every
  # environment variable and system property. An init script writes them in without asking each
  # consuming project to edit its build.gradle.
  DEPENDENCY_CHECK_DATA_DIR="$dataDirectory" \
  DEPENDENCY_CHECK_REPORT_DIR="$reportDirectory" \
  NVD_DATAFEED_URL="$datafeedUrl" \
  NVD_VALID_FOR_HOURS="$validForHours" \
    "$gradleCommand" \
    --init-script "$SCRIPTS_DIR/global/scripts/languages/java/dependency-check/init.gradle" \
    dependencyCheckAnalyze
}

# Cleared up front and rewritten only once the analysis has written its report, so the marker always
# describes the run that last touched this directory. Without the clear, a cancelled *delta* update
# would inherit the marker left by the previous good run and republish a half-written database as if
# it were sound.
rm -f "$completionMarker"

toolStatus=0
if [ -f 'pom.xml' ]; then
  run_maven || toolStatus=$?
elif [ -f 'gradlew' ] || [ -f 'build.gradle' ] || [ -f 'build.gradle.kts' ]; then
  run_gradle || toolStatus=$?
else
  echo "ERROR: no 'pom.xml' and no Gradle build script found in $(pwd)." >&2
  echo "ERROR: Dependency-Check runs against a Maven or Gradle project." >&2
  exit 1
fi

# The report, not the exit status, proves the analysis ran. A project that sets `failOnError=false`
# -- a plugin `<configuration>` value, which no command-line property overrides -- exits 0 when the NVD
# update fails ("Unable to continue dependency-check analysis"), having scanned nothing. Trusting that
# status passed the job AND cached the near-empty database as complete, after which every run sent the
# whole NVD through the API and was cancelled at the timeout. cleanup.sh emptied the report directory
# above, so a report found here can only be this run's.
reportFile="$reportDirectory/dependency-check-report.json"
if [ ! -s "$reportFile" ]; then
  echo "ERROR: Dependency-Check wrote no report ($reportFile), so the analysis did not run." >&2
  echo "ERROR: the CVE database at $dataDirectory is not marked complete, so it will not be cached." >&2
  if [ "$toolStatus" -eq 0 ]; then
    echo "ERROR: the build still exited 0 -- a 'failOnError=false' in the project's Dependency-Check" >&2
    echo "ERROR: configuration hides the failure; remove it so a scan that cannot run fails the build." >&2
    exit 1
  fi
  exit "$toolStatus"
fi

# A report proves the analysis ran, not that the NVD update finished. The engine treats a failed update
# as NON-fatal whenever the database already holds data -- part of an interrupted bootstrap, or the
# snapshot a failed delta was applied to -- logs "Unable to update 1 or more Cached Web DataSource",
# analyses against what it has and writes the report anyway; the plugin then fails the build only
# under `failOnError=true`. Marking that database complete would cache a partial one as whole, and
# stamp a stale one as fresh so the API delta behind it grows on every run. The engine lists every
# such exception under `scanInfo.analysisExceptions`, a key the report carries only when there is one,
# so a report holding it fails the run and leaves the database unmarked. A build that fails only
# because `failBuildOnCVSS` found a vulnerability records no exception: its database is whole and is
# kept, so the next run tops it up rather than downloading it all again.
if grep -q '"analysisExceptions":' "$reportFile"; then
  echo "ERROR: Dependency-Check recorded exceptions in its report (scanInfo.analysisExceptions in $reportFile)," >&2
  echo "ERROR: most often an NVD update that did not finish, so the scan may have used a partial or stale database." >&2
  echo "ERROR: the CVE database at $dataDirectory is not marked complete, so it will not be cached." >&2
  if [ "$toolStatus" -eq 0 ]; then
    exit 1
  fi
  exit "$toolStatus"
fi

# The epoch second comes first because the next run reads it to decide whether the API may top this
# database up; the ISO date is for a person looking at the cache.
{
  date -u '+%s'
  date -u '+%Y-%m-%dT%H:%M:%SZ'
} > "$completionMarker"
echo "Dependency-Check completed its analysis; marked the CVE database at $dataDirectory as complete."
exit "$toolStatus"
