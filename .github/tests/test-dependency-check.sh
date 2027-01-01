#!/usr/bin/env bash
set -e

# Test script for the OWASP Dependency-Check runner
# (global/scripts/languages/java/dependency-check/run.sh).
#
# The job this guards used to run for 5h45m and get cancelled, because the NVD API key never reached
# the tool (both plugins ignore a bare NVD_API_KEY environment variable) and the CVE database was
# never written to the directory the pipelines cached. Every assertion below pins one leg of that
# failure, so the regression cannot come back silently.
#
# The Maven and Gradle cases are exercised for real: a stub build tool is put on PATH, run.sh is
# invoked, and the recorded argv is asserted against. That checks what the tool is actually told,
# rather than what the script looks like it says.

MAVEN_FILE='pom.xml'

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export SCRIPTS_DIR
RUN_SH="$SCRIPTS_DIR/global/scripts/languages/java/dependency-check/run.sh"
INIT_GRADLE="$SCRIPTS_DIR/global/scripts/languages/java/dependency-check/init.gradle"
ACTION="$SCRIPTS_DIR/github/java/stages/20-security/dependency-check/action.yaml"

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

TESTS_PASSED=0
TESTS_FAILED=0

assert_true() {
  local description="$1"
  local condition="$2"
  if eval "$condition"; then
    echo -e "${GREEN}  PASS: $description${NC}"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo -e "${RED}  FAIL: $description${NC}"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

WORK_DIR="$(mktemp -d)" || exit 1
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

# Stands up a throwaway project with a stub build tool on PATH that records the argv it was called
# with, runs the script against it, and leaves the result in $ARGV for assertions.
run_against_stub() {
  local build_file="$1" # 'pom.xml' or 'build.gradle'
  local stub_name="$2"  # 'mvn' or 'gradle'
  shift 2

  local project_dir="$WORK_DIR/project"
  rm -rf "$project_dir"
  mkdir -p "$project_dir/bin"
  touch "$project_dir/$build_file"

  # Set PREWARM_DB=1 to simulate a restored cache that a previous run finished writing: both the H2
  # file and the completion marker present. run.sh treats that -- and only that -- as warm, which is
  # what lets it choose the API delta over a datafeed bootstrap. The marker's first line is the epoch
  # second that run finished, stamped "now" unless PREWARM_MARKER says otherwise (an older epoch, or
  # the bare ISO date markers held before they carried one).
  if [[ -n "${PREWARM_DB:-}" ]]; then
    mkdir -p "$project_dir/.owasp"
    : > "$project_dir/.owasp/odc.mv.db"
    printf '%s\n' "${PREWARM_MARKER:-$(date -u '+%s')}" > "$project_dir/.owasp/.odc-complete"
  fi
  # Set PRESEED_REPORT=1 to leave the report of an EARLIER run where this run writes its own.
  if [[ -n "${PRESEED_REPORT:-}" ]]; then
    mkdir -p "$project_dir/build/reports/dependency-check"
    echo '{}' > "$project_dir/build/reports/dependency-check/dependency-check-report.json"
  fi

  # The stub records its argv and, like the real plugins, writes the JSON report that run.sh takes as
  # the proof the analysis ran: Maven is told the directory by -Dodc.outputDirectory, Gradle through
  # the environment init.gradle reads. STUB_WRITES_REPORT=false, STUB_REPORT_EXCEPTION=true and
  # STUB_EXIT=<n> reproduce the ways a run goes wrong -- no report (an analysis that never ran), a
  # report the engine wrote after a non-fatal failed update, and a failing build.
  local argv_file="$project_dir/argv.txt"
  cat > "$project_dir/bin/$stub_name" <<EOF
#!/usr/bin/env sh
printf '%s\n' "\$@" > '$argv_file'
reportDir="\${DEPENDENCY_CHECK_REPORT_DIR:-}"
for argument in "\$@"; do
  case "\$argument" in
    -Dodc.outputDirectory=*) reportDir="\${argument#-Dodc.outputDirectory=}" ;;
  esac
done
if [ "\${STUB_WRITES_REPORT:-true}" = 'true' ] && [ -n "\$reportDir" ]; then
  mkdir -p "\$reportDir"
  # The shape Dependency-Check 12 writes: scanInfo gains "analysisExceptions" only when there is one.
  if [ "\${STUB_REPORT_EXCEPTION:-false}" = 'true' ]; then
    printf '%s\n' '{"reportSchema":"1.1","scanInfo":{"engineVersion":"12.2.0","dataSource":[],"analysisExceptions":[{"exception":{"message":"org.owasp.dependencycheck.data.update.exception.UpdateException: Unable to download meta file"}}]},"dependencies":[]}' > "\$reportDir/dependency-check-report.json"
  else
    printf '%s\n' '{"reportSchema":"1.1","scanInfo":{"engineVersion":"12.2.0","dataSource":[]},"dependencies":[]}' > "\$reportDir/dependency-check-report.json"
  fi
fi
exit "\${STUB_EXIT:-0}"
EOF
  chmod +x "$project_dir/bin/$stub_name"

  # A failing run is an outcome under test, not an error in the suite, so its status is recorded
  # rather than allowed to end the script under `set -e`. Read only inside `assert_true` strings, like
  # the variables below.
  # shellcheck disable=SC2034
  EXIT_CODE=0
  # shellcheck disable=SC2034
  (
    cd "$project_dir" || exit 1
    # `env -i` would drop PATH; unset only the variables under test so each case starts clean.
    unset NVD_API_KEY NVD_DATAFEED_URL NVD_VALID_FOR_HOURS NVD_API_MAX_AGE_DAYS DEPENDENCY_CHECK_DATA_DIR
    export PATH="$project_dir/bin:$PATH"
    export SCRIPTS_DIR
    env "$@" "$RUN_SH" > "$project_dir/stdout.txt" 2>&1
  ) || EXIT_CODE=$?

  # Every assertion below reads these through `assert_true`, whose condition is a STRING it
  # `eval`s -- so ShellCheck sees `\$ARGV` as literal text and reports them as unused. They
  # are the entire output of this helper; the disables are per-assignment so a genuinely dead
  # variable added later is still reported. ARGV is empty when run.sh stopped before the build tool.
  # shellcheck disable=SC2034
  ARGV="$(cat "$argv_file" 2>/dev/null || true)"
  # shellcheck disable=SC2034
  STDOUT="$(cat "$project_dir/stdout.txt")"
  # shellcheck disable=SC2034
  MARKER="$(cat "$project_dir/.owasp/.odc-complete" 2>/dev/null || true)"
}

# =============================================================================
# Test 1: Maven — the API key reaches the plugin, and does so without leaking
# =============================================================================
echo "TEST 1: Maven passes the NVD API key by variable name, never by value"
# given a project with an NVD API key in the environment
# when dependency-check runs
run_against_stub "$MAVEN_FILE" 'mvn' NVD_API_KEY='super-secret-key-value'
# then the plugin is told which variable to read the key from...
assert_true "passes -DnvdApiKeyEnvironmentVariable so the plugin reads NVD_API_KEY itself" \
  "grep -qx -- '-DnvdApiKeyEnvironmentVariable=NVD_API_KEY' <<< \"\$ARGV\""
# ...and the key itself never lands in argv, where `mvn -X` would print it (GHSA-qqhq-8r2c-c3f5)
assert_true "never puts the key's value on the command line" \
  "! grep -q 'super-secret-key-value' <<< \"\$ARGV\""
assert_true "never uses the leaky -DnvdApiKey property" \
  "! grep -q -- '-DnvdApiKey=' <<< \"\$ARGV\""
# A key alone does NOT buy the API path. The run above started from an empty .owasp, and a cold API
# build is precisely the shape that could not finish: ~350k records at the ~30 records/s a shared
# runner IP actually sustains is >3h, so the job was cancelled and every rerun started over. A cold
# database is therefore always bootstrapped from the rate-limit-free datafeed, key or no key.
assert_true "bootstraps a cold database from the datafeed even when a key is present" \
  "grep -q -- '-DnvdDatafeedUrl=' <<< \"\$ARGV\""
assert_true "still passes the key through on a cold run" \
  "grep -qx -- '-DnvdApiKeyEnvironmentVariable=NVD_API_KEY' <<< \"\$ARGV\""
assert_true "explains why the datafeed is used despite the key being set" \
  "grep -q 'no complete CVE database is cached yet' <<< \"\$STDOUT\""

# ...and once a complete database is restored, the API delta is the fast path and the datafeed is
# dropped. This is the only state in which the API is used at all.
PREWARM_DB=1 run_against_stub "$MAVEN_FILE" 'mvn' NVD_API_KEY='k'
unset PREWARM_DB
assert_true "uses the authenticated API for the delta when a complete database is cached" \
  "! grep -q -- '-DnvdDatafeedUrl' <<< \"\$ARGV\""
assert_true "still passes the key by variable name on the warm path" \
  "grep -qx -- '-DnvdApiKeyEnvironmentVariable=NVD_API_KEY' <<< \"\$ARGV\""

# =============================================================================
# Test 2: Maven — the CVE database is pinned to the cached directory
# =============================================================================
echo "TEST 2: Maven pins the CVE database into the directory the pipelines cache"
# given no explicit data directory
# when dependency-check runs
run_against_stub "$MAVEN_FILE" 'mvn' NVD_API_KEY='k'
# then the database goes to ./.owasp -- the path every platform caches -- as an absolute path,
# because both plugins reject a relative one. Left to itself Maven would default it into
# ~/.m2/repository/org/owasp/dependency-check-data/, which the pipelines never cached.
assert_true "passes an absolute -DdataDirectory ending in /.owasp" \
  "grep -qE -- '^-DdataDirectory=/.*/\.owasp$' <<< \"\$ARGV\""
assert_true "reuses a cached database for 24h instead of the 4h default" \
  "grep -qx -- '-DnvdValidForHours=24' <<< \"\$ARGV\""
assert_true "honours DEPENDENCY_CHECK_DATA_DIR when set" \
  "run_against_stub 'pom.xml' 'mvn' NVD_API_KEY='k' DEPENDENCY_CHECK_DATA_DIR='/tmp/custom-nvd'; \
   grep -qx -- '-DdataDirectory=/tmp/custom-nvd' <<< \"\$ARGV\""

# =============================================================================
# Test 3: no API key falls back to the datafeed, never to the throttled API
# =============================================================================
echo "TEST 3: a keyless run uses the NVD datafeed instead of the rate-limited API"
# given no API key at all
# when dependency-check runs
run_against_stub "$MAVEN_FILE" 'mvn'
# then it downloads NIST's gzipped feeds rather than paginating ~174 API pages at 5 requests/30s
assert_true "falls back to the NVD datafeed" \
  "grep -q -- '-DnvdDatafeedUrl=https://nvd.nist.gov/feeds/json/cve/2.0/' <<< \"\$ARGV\""
assert_true "does not claim an API key it does not have" \
  "! grep -q -- '-DnvdApiKeyEnvironmentVariable' <<< \"\$ARGV\""
assert_true "warns that the run would be faster and fresher with a key" \
  "grep -q 'nvd.nist.gov/developers/request-an-api-key' <<< \"\$STDOUT\""
# and an explicit mirror still wins over the default
assert_true "honours a self-hosted NVD_DATAFEED_URL mirror" \
  "run_against_stub 'pom.xml' 'mvn' NVD_DATAFEED_URL='https://mirror.internal/nvd/'; \
   grep -qx -- '-DnvdDatafeedUrl=https://mirror.internal/nvd/' <<< \"\$ARGV\""

# =============================================================================
# Test 4: Azure DevOps leaves undefined variables unexpanded
# =============================================================================
echo "TEST 4: an unexpanded Azure DevOps macro is not mistaken for an API key"
# given Azure DevOps passed `$(NVD_API_KEY)` verbatim because the variable is not defined
# when dependency-check runs
run_against_stub "$MAVEN_FILE" 'mvn' NVD_API_KEY='$(NVD_API_KEY)'
# then it is treated as no key. Handing that string to the NVD earns a 403 on every request, which is
# worse than no key at all: the datafeed fallback would never engage.
assert_true "treats the literal macro as an absent key" \
  "! grep -q -- '-DnvdApiKeyEnvironmentVariable' <<< \"\$ARGV\""
assert_true "falls back to the datafeed instead" \
  "grep -q -- '-DnvdDatafeedUrl=' <<< \"\$ARGV\""

# =============================================================================
# Test 5: Gradle is configured through an init script
# =============================================================================
echo "TEST 5: Gradle is configured through an init script, not a dead env var"
# given a Gradle project
# when dependency-check runs
run_against_stub 'build.gradle' 'gradle' NVD_API_KEY='k'
# then the settings are injected via --init-script. The Gradle plugin reads them ONLY from its
# `dependencyCheck` extension -- it consults neither the environment nor system properties -- so the
# OWASP_PATH export the pipelines used to rely on was a no-op and the database silently went to
# $GRADLE_USER_HOME/dependency-check-data/, never into the cached directory.
assert_true "invokes dependencyCheckAnalyze" \
  "grep -qx 'dependencyCheckAnalyze' <<< \"\$ARGV\""
assert_true "passes --init-script" \
  "grep -qx -- '--init-script' <<< \"\$ARGV\""
assert_true "points --init-script at the shipped init.gradle" \
  "grep -qx -- '.*/global/scripts/languages/java/dependency-check/init.gradle' <<< \"\$ARGV\""
assert_true "the init script it points at exists" "[ -f '$INIT_GRADLE' ]"
assert_true "the init script writes the API key into the dependencyCheck extension" \
  "grep -q 'extension.nvd.apiKey = apiKey' '$INIT_GRADLE'"
assert_true "the init script writes the data directory into the dependencyCheck extension" \
  "grep -q 'extension.data.directory = dataDirectory' '$INIT_GRADLE'"
assert_true "the init script applies after evaluation so it beats the project's own config" \
  "grep -q 'projectsEvaluated' '$INIT_GRADLE'"

# =============================================================================
# Test 6: the dead configuration knobs are gone from every platform
# =============================================================================
echo "TEST 6: no platform relies on configuration the plugins ignore"
cd "$SCRIPTS_DIR" || exit 1
# OWASP_PATH was never read by anything; the Gradle plugin has no such setting.
assert_true "OWASP_PATH is gone repo-wide" \
  "! grep -rq 'OWASP_PATH' .github/workflows github gitlab azure-devops global"
# Setting -DdataDirectory through MAVEN_OPTS relied on Maven's system-property fallback; the mojo has
# a real user property for it.
assert_true "MAVEN_OPTS is no longer used to smuggle -DdataDirectory" \
  "! grep -rq 'MAVEN_OPTS.*dataDirectory' .github/workflows gitlab azure-devops"
# The one remaining bare `env: NVD_API_KEY` is the Azure step, which run.sh reads deliberately; no
# platform may hand it to a plugin and assume it lands.
assert_true "no workflow calls a dependency-check plugin directly any more" \
  "! grep -rqE 'mvn .*dependency-check|gradlew? dependencyCheckAnalyze' .github/workflows gitlab azure-devops"

# =============================================================================
# Test 7: the GitHub cache survives the failure that used to empty it
# =============================================================================
echo "TEST 7: the GitHub NVD cache is written even when the job dies"
# The old job used the all-in-one actions/cache, whose save runs in a post-job step that is skipped on
# cancellation. The 5h45m run was cancelled, so nothing was ever cached, so the next run started cold
# again -- the loop this splits apart.
# Matched by action path + a 40-hex commit SHA: the actions are pinned to an
# immutable commit, so grepping for `@v4` would fail on the pin rather than on
# the split-cache contract these two assertions exist to hold.
assert_true "restores with actions/cache/restore" \
  "grep -qE 'actions/cache/restore@[0-9a-f]{40}' '$ACTION'"
assert_true "saves with an explicit actions/cache/save step" \
  "grep -qE 'actions/cache/save@[0-9a-f]{40}' '$ACTION'"
# The save still runs under always() -- a post-job step would be skipped on cancellation -- but it is
# now gated on the database being complete. Saving unconditionally is what made a single cancelled run
# permanent: the partial database was published, restored by the next run, rejected by
# Dependency-Check, and rebuilt from zero until the timeout killed it and it saved another partial.
assert_true "saves under always(), so cancellation cannot skip the step" \
  "grep -qE \"if: \\\"always\\(\\)\" '$ACTION'"
assert_true "gates the save on the completion marker so a partial database is never cached" \
  "grep -qE \"steps.odc_complete.outputs.complete == 'true'\" '$ACTION'"
assert_true "derives that flag from the marker run.sh writes on success" \
  "grep -qE '\\.owasp/\\.odc-complete' '$ACTION'"
# Which runs write the marker is exercised for real in Test 10; this pins only where the write sits.
assert_true "run.sh writes the completion marker only after checking for the analysis's report" \
  "[ \$(grep -nF '[ ! -s \"\$reportFile\" ]' '$RUN_SH' | cut -d: -f1) -lt \$(grep -nF '} > \"\$completionMarker\"' '$RUN_SH' | cut -d: -f1) ]"
assert_true "run.sh clears a stale marker before running so it describes this run" \
  "grep -qE '^rm -f \\\"\\\$completionMarker\\\"' '$RUN_SH'"
assert_true "does not use the all-in-one actions/cache, whose save is skipped on cancellation" \
  "! grep -qE 'uses: .actions/cache@' '$ACTION'"
assert_true "keys the cache daily so the snapshot cannot go stale forever" \
  "grep -q 'steps.date.outputs.date' '$ACTION'"
assert_true "falls back to the most recent snapshot via restore-keys" \
  "grep -q 'restore-keys' '$ACTION'"
assert_true "checks out before restoring, so checkout cannot clean the restored database away" \
  "[ \$(grep -n 'actions/checkout' '$ACTION' | cut -d: -f1) -lt \$(grep -n 'actions/cache/restore' '$ACTION' | cut -d: -f1) ]"

# =============================================================================
# Test 8: every platform caps the job, so a runaway download cannot burn minutes
# =============================================================================
echo "TEST 8: every platform bounds the job's runtime"
assert_true "GitHub Actions: maven workflow has a timeout" \
  "grep -q 'timeout-minutes: 45' .github/workflows/maven.yaml"
assert_true "GitHub Actions: gradle workflow has a timeout" \
  "grep -q 'timeout-minutes: 45' .github/workflows/gradle.yaml"
assert_true "GitLab CI: maven job has a timeout" \
  "grep -q \"timeout: '45 minutes'\" gitlab/java/stages/20-security/maven.yaml"
assert_true "GitLab CI: gradle job has a timeout" \
  "grep -q \"timeout: '45 minutes'\" gitlab/java/stages/20-security/gradle.yaml"
assert_true "Azure DevOps: dependency-check job has a timeout" \
  "grep -q 'timeoutInMinutes: 45' azure-devops/java/stages/20-security/java.yaml"

# =============================================================================
# Test 9: all three platforms run the same script
# =============================================================================
echo "TEST 9: all three platforms share one runner"
assert_true "run.sh is executable" "[ -x '$RUN_SH' ]"
assert_true "GitHub Actions calls the shared runner" \
  "grep -q 'global/scripts/languages/java/dependency-check/run.sh' '$ACTION'"
assert_true "GitLab CI (maven) calls the shared runner" \
  "grep -q 'global/scripts/languages/java/dependency-check/run.sh' gitlab/java/stages/20-security/maven.yaml"
assert_true "GitLab CI (gradle) calls the shared runner" \
  "grep -q 'global/scripts/languages/java/dependency-check/run.sh' gitlab/java/stages/20-security/gradle.yaml"
assert_true "Azure DevOps calls the shared runner" \
  "grep -q 'global/scripts/languages/java/dependency-check/run.sh' azure-devops/java/stages/20-security/java.yaml"

# =============================================================================
# Test 10: the database is complete only when the analysis wrote its report
# =============================================================================
echo "TEST 10: the CVE database is marked complete only when the analysis wrote its report"
# given a build that analyses the project and writes its report
# when dependency-check runs
run_against_stub "$MAVEN_FILE" 'mvn'
# then the run passes and the marker records, first, the epoch second it finished
assert_true "a completed analysis exits 0" "[ \"\$EXIT_CODE\" -eq 0 ]"
assert_true "a completed analysis marks the database complete" "[ -n \"\$MARKER\" ]"
assert_true "the marker's first line is the epoch second the run finished" \
  "head -n 1 <<< \"\$MARKER\" | grep -qE '^[1-9][0-9]{9,}\$'"

# given a build that exits 0 WITHOUT a report: what `failOnError=false` does when the NVD download
# fails -- the plugin logs "Unable to continue dependency-check analysis" and the build "succeeds"
# having scanned nothing. On 2026-10-22 that passed rest-arch's job and cached its near-empty
# database as complete; every later run then pulled the whole NVD through the API and was cancelled.
run_against_stub "$MAVEN_FILE" 'mvn' STUB_WRITES_REPORT='false'
assert_true "fails a build that exits 0 without writing a report" "[ \"\$EXIT_CODE\" -ne 0 ]"
assert_true "leaves that database unmarked, so it is never cached" "[ -z \"\$MARKER\" ]"
assert_true "names failOnError=false as the likely cause" "grep -q 'failOnError=false' <<< \"\$STDOUT\""
run_against_stub 'build.gradle' 'gradle' STUB_WRITES_REPORT='false'
assert_true "does the same on the Gradle path" "[ \"\$EXIT_CODE\" -ne 0 ] && [ -z \"\$MARKER\" ]"

# given a build that fails only because failBuildOnCVSS found a vulnerability: the report records no
# exception and covers a whole database. Discarding it made every such repository rebuild it each run.
run_against_stub "$MAVEN_FILE" 'mvn' STUB_EXIT='1'
assert_true "still fails the job on the findings" "[ \"\$EXIT_CODE\" -eq 1 ]"
assert_true "keeps the database, so the next run tops it up instead of downloading it again" \
  "[ -n \"\$MARKER\" ]"

# given a report written after an update that failed non-fatally: the engine analyses against what the
# database already holds -- part of an interrupted bootstrap, or the snapshot a failed delta targeted
# -- writes the report anyway, and lists the failure under scanInfo.analysisExceptions. Marking that
# database complete would cache a partial one as whole, and restamp a stale one as fresh.
run_against_stub "$MAVEN_FILE" 'mvn' STUB_EXIT='1' STUB_REPORT_EXCEPTION='true'
assert_true "fails a run whose report records an exception" "[ \"\$EXIT_CODE\" -eq 1 ]"
assert_true "leaves that database unmarked, so a partial one is never cached as whole" \
  "[ -z \"\$MARKER\" ]"
assert_true "names the recorded exceptions as the cause" \
  "grep -q 'analysisExceptions' <<< \"\$STDOUT\""
run_against_stub "$MAVEN_FILE" 'mvn' STUB_REPORT_EXCEPTION='true'
assert_true "fails it even when failOnError=false let the build exit 0" \
  "[ \"\$EXIT_CODE\" -ne 0 ] && [ -z \"\$MARKER\" ]"
PREWARM_DB=1 PREWARM_MARKER="$(( $(date -u '+%s') - 3 * 86400 ))" run_against_stub "$MAVEN_FILE" 'mvn' NVD_API_KEY='k' STUB_EXIT='1' STUB_REPORT_EXCEPTION='true'
unset PREWARM_DB PREWARM_MARKER
assert_true "does not restamp a restored database whose delta failed, so its age keeps counting" \
  "[ -z \"\$MARKER\" ]"

# given a build that fails with no report (a fatal error under the default failOnError=true)
run_against_stub "$MAVEN_FILE" 'mvn' STUB_EXIT='3' STUB_WRITES_REPORT='false'
assert_true "propagates the build tool's own exit status" "[ \"\$EXIT_CODE\" -eq 3 ]"
assert_true "and leaves the database unmarked" "[ -z \"\$MARKER\" ]"

# given a report an EARLIER run left behind, and a build that writes none this time
PRESEED_REPORT=1 run_against_stub "$MAVEN_FILE" 'mvn' STUB_WRITES_REPORT='false'
unset PRESEED_REPORT
assert_true "does not take an earlier run's report for this run's" \
  "[ \"\$EXIT_CODE\" -ne 0 ] && [ -z \"\$MARKER\" ]"

# =============================================================================
# Test 11: the API tops up only a recent database
# =============================================================================
echo "TEST 11: the API only tops up a recent database; an older one is refreshed from the datafeed"
# The delta of an old database can be most of the NVD, which the API serves at the same rate as a
# cold build, so past NVD_API_MAX_AGE_DAYS (default 7) the datafeed refreshes it in ~3 minutes.
eightDaysAgo=$(( $(date -u '+%s') - 8 * 86400 ))
# given a complete database finished eight days ago
PREWARM_DB=1 PREWARM_MARKER="$eightDaysAgo" run_against_stub "$MAVEN_FILE" 'mvn' NVD_API_KEY='k'
unset PREWARM_DB PREWARM_MARKER
assert_true "refreshes a database older than seven days from the datafeed" \
  "grep -q -- '-DnvdDatafeedUrl=' <<< \"\$ARGV\""
assert_true "still passes the key by variable name" \
  "grep -qx -- '-DnvdApiKeyEnvironmentVariable=NVD_API_KEY' <<< \"\$ARGV\""
assert_true "explains the refresh by the database's age" \
  "grep -q 'completed 8 days ago' <<< \"\$STDOUT\""

# given a marker written before markers carried an epoch: its age is unknown
PREWARM_DB=1 PREWARM_MARKER='2026-07-20T00:00:00Z' run_against_stub "$MAVEN_FILE" 'mvn' NVD_API_KEY='k'
unset PREWARM_DB PREWARM_MARKER
assert_true "treats a marker with no completion time as too old for the API" \
  "grep -q -- '-DnvdDatafeedUrl=' <<< \"\$ARGV\""

# given a wider window
PREWARM_DB=1 PREWARM_MARKER="$eightDaysAgo" run_against_stub "$MAVEN_FILE" 'mvn' NVD_API_KEY='k' NVD_API_MAX_AGE_DAYS='30'
unset PREWARM_DB PREWARM_MARKER
assert_true "honours NVD_API_MAX_AGE_DAYS" "! grep -q -- '-DnvdDatafeedUrl' <<< \"\$ARGV\""

# given a value that is not a number of days
run_against_stub "$MAVEN_FILE" 'mvn' NVD_API_KEY='k' NVD_API_MAX_AGE_DAYS='a week'
assert_true "rejects a non-numeric NVD_API_MAX_AGE_DAYS before running anything" \
  "[ \"\$EXIT_CODE\" -ne 0 ] && [ -z \"\$ARGV\" ]"

# given Azure DevOps passed an undefined `$(NVD_API_MAX_AGE_DAYS)` verbatim
PREWARM_DB=1 run_against_stub "$MAVEN_FILE" 'mvn' NVD_API_KEY='k' NVD_API_MAX_AGE_DAYS='$(NVD_API_MAX_AGE_DAYS)'
unset PREWARM_DB
assert_true "treats an unexpanded Azure DevOps macro as the default" \
  "[ \"\$EXIT_CODE\" -eq 0 ] && ! grep -q -- '-DnvdDatafeedUrl' <<< \"\$ARGV\""

# =============================================================================
echo
echo "================================"
echo -e "Tests passed: ${GREEN}$TESTS_PASSED${NC}"
if [[ "$TESTS_FAILED" -gt 0 ]]; then
  echo -e "Tests failed: ${RED}$TESTS_FAILED${NC}"
  echo "================================"
  exit 1
fi
echo "Tests failed: 0"
echo "================================"
echo -e "${GREEN}All dependency-check tests passed!${NC}"
