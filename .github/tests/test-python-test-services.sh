#!/usr/bin/env bash
# The services of the Python tests: the two steps around `pdm run test` that start and stop the
# Compose file a project keeps at `.ci/stages/30-tests/compose.yaml`.
#
# The Azure DevOps test stage (`azure-devops/python/stages/30-tests/pdm.yaml`) and the GitHub
# action (`github/python/stages/30-tests/all/action.yaml`) run them, and every Python project meets
# them on the same day, most with no Compose file at all. So this holds:
#
#   1. where they sit: the start step right before the tests, the stop step after them, and the
#      stop step's condition `always()`, so a failed test run still removes the container and its
#      volume; and that nothing lets the start step or the tests fail without failing the job --
#      no `continueOnError` / `continue-on-error` on either, no condition on the start step, and
#      no `continueOnError: true` on the Azure DevOps job -- or a database that never came up
#      would leave the verdict to whatever the tests did without it
#   2. that both platforms run the same two scripts, so a fix to one cannot leave the other behind
#   3. what each script does, executed as each platform executes it (Azure DevOps: bash with no
#      options; GitHub Actions: `bash -e -o pipefail`) against a stub `docker` first on PATH:
#        - without the file, the start step prints one line, the stop step nothing, and neither
#          calls Docker: a project without services runs exactly what it ran before
#        - with the file, the start step brings it up with `--wait` and the stop step takes it down
#          with its volumes, both under one Compose project named after the run and its attempt
#          (Azure DevOps `BUILD_BUILDID` / `SYSTEM_JOBATTEMPT`, GitHub Actions `GITHUB_RUN_ID` /
#          `GITHUB_RUN_ATTEMPT`), so two jobs on one Docker host never share services
#        - a start that fails -- an unhealthy container, no Compose -- prints the services' logs
#          and fails the step

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)" || exit 1

AZURE="$SCRIPTS_DIR/azure-devops/python/stages/30-tests/pdm.yaml"
GITHUB="$SCRIPTS_DIR/github/python/stages/30-tests/all/action.yaml"
COMPOSE_FILE='.ci/stages/30-tests/compose.yaml'
NO_FILE_LINE="No $COMPOSE_FILE: no test services to start."
# Read inside the assertions' `eval`, which ShellCheck cannot see.
export NO_FILE_LINE

RED='\033[0;31m'
GREEN='\033[0;32m'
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

# The templates are read with mikefarah/yq, resolved the way every script here resolves it.
TEST_DIR="$(mktemp -d)" || exit 1
trap 'rm -rf "$TEST_DIR"' EXIT
. "$SCRIPTS_DIR/global/scripts/shared/pinned-versions.sh"
. "$SCRIPTS_DIR/global/scripts/shared/verify-download.sh"
. "$SCRIPTS_DIR/global/scripts/shared/resolve-yq.sh"
YQ=""
resolve_yq "$TEST_DIR/yqbin" || {
  echo -e "${RED}could not resolve mikefarah/yq, so no assertion can run${NC}"
  exit 1
}

AZURE_STEPS='.stages[] | select(.stage == "tests") | .jobs[] | select(.job == "test_all") | .steps[]'
GITHUB_STEPS='.runs.steps[]'

# A stub `docker` that records each call and fails `compose ... up` when STUB_DOCKER_FAIL_UP is set.
STUB_BIN="$TEST_DIR/bin"
mkdir -p "$STUB_BIN" || exit 1
cat > "$STUB_BIN/docker" << 'STUB'
#!/usr/bin/env sh
printf '%s\n' "$*" >> "$STUB_DOCKER_LOG"
case " $* " in
  *' up '*) [ -n "${STUB_DOCKER_FAIL_UP:-}" ] && exit 1 ;;
esac
exit 0
STUB
chmod +x "$STUB_BIN/docker" || exit 1

# run_step <shell options> <script file> <with compose file: yes|no> [fail up]
# Runs the script in a fresh project directory, with the CI variables that name the run cleared and
# then set from RUN_ENV (an array of NAME=value), and sets STATUS, OUTPUT and CALLS.
RUN_ENV=()
run_step() {
  local options="$1" script="$2" with_file="$3" fail_up="${4:-}"
  local project
  project="$(mktemp -d "$TEST_DIR/project.XXXXXX")" || exit 1
  if [[ "$with_file" == 'yes' ]]; then
    mkdir -p "$project/${COMPOSE_FILE%/*}" || exit 1
    printf 'services: {}\n' > "$project/$COMPOSE_FILE" || exit 1
  fi
  local log="$project.docker.log"
  : > "$log"
  # shellcheck disable=SC2086 # the shell options are words on purpose
  OUTPUT="$(cd "$project" || exit 99
    env -u BUILD_BUILDID -u SYSTEM_JOBATTEMPT -u GITHUB_RUN_ID -u GITHUB_RUN_ATTEMPT "${RUN_ENV[@]}" \
      PATH="$STUB_BIN:$PATH" STUB_DOCKER_LOG="$log" STUB_DOCKER_FAIL_UP="$fail_up" \
      bash --noprofile --norc $options "$script" 2>&1)"
  STATUS=$?
  CALLS="$(cat "$log")"
}

echo "=========================================="
echo "Python test services validation"
echo "=========================================="

# ---------------------------------------------------------------------------
echo ""
echo "1. The start step comes right before the tests, the stop step after them, always"
# ---------------------------------------------------------------------------
# given -- the steps of each platform's test job, by name
# when
azure_names="$("$YQ" eval "[$AZURE_STEPS | .displayName // \"(template)\"] | join(\"|\")" "$AZURE" 2> /dev/null)"
github_names="$("$YQ" eval "[$GITHUB_STEPS | .name] | join(\"|\")" "$GITHUB" 2> /dev/null)"
azure_condition="$("$YQ" eval "$AZURE_STEPS | select(.displayName == \"Stop Test Services\") | .condition" "$AZURE" 2> /dev/null)"
github_condition="$("$YQ" eval "$GITHUB_STEPS | select(.name == \"Stop test services\") | .if" "$GITHUB" 2> /dev/null)"
# then
assert_true "Azure DevOps: 'Start Test Services' right before 'Run Tests' ($azure_names)" \
  '[[ "$azure_names" == *"|Start Test Services|Run Tests|"* ]]'
assert_true "Azure DevOps: 'Stop Test Services' is the last step" '[[ "$azure_names" == *"|Stop Test Services" ]]'
assert_true "Azure DevOps: 'Stop Test Services' runs always() (${azure_condition:-no condition})" \
  '[[ "$azure_condition" == "always()" ]]'
assert_true "GitHub Actions: 'Start test services' right before 'Run tests' ($github_names)" \
  '[[ "$github_names" == *"|Start test services|Run tests|"* ]]'
assert_true "GitHub Actions: 'Stop test services' is the last step" '[[ "$github_names" == *"|Stop test services" ]]'
assert_true "GitHub Actions: 'Stop test services' runs always() (${github_condition:-no condition})" \
  '[[ "$github_condition" == "always()" ]]'

# A start step allowed to fail -- or skipped by a condition -- lets the job go on without its
# services, and the verdict then rests on whatever the tests do without them.
# when
azure_lenient="$("$YQ" eval "[$AZURE_STEPS | select(.displayName == \"Start Test Services\" or .displayName == \"Run Tests\") | select(has(\"continueOnError\")) | .displayName] + [$AZURE_STEPS | select(.displayName == \"Start Test Services\") | select(has(\"condition\")) | .displayName + \" (condition)\"] | join(\", \")" "$AZURE" 2> /dev/null)"
azure_job_lenient="$("$YQ" eval '.stages[] | select(.stage == "tests") | .jobs[] | select(.job == "test_all") | .continueOnError // false' "$AZURE" 2> /dev/null)"
github_lenient="$("$YQ" eval "[$GITHUB_STEPS | select(.name == \"Start test services\" or .name == \"Run tests\") | select(has(\"continue-on-error\")) | .name] + [$GITHUB_STEPS | select(.name == \"Start test services\") | select(has(\"if\")) | .name + \" (if)\"] | join(\", \")" "$GITHUB" 2> /dev/null)"
# then
assert_true "Azure DevOps: no continueOnError on the start step or the tests, no condition on the start step (${azure_lenient:-none})" \
  '[[ -z "$azure_lenient" ]]'
assert_true "Azure DevOps: the test:all job is not continueOnError ($azure_job_lenient)" '[[ "$azure_job_lenient" == "false" ]]'
assert_true "GitHub Actions: no continue-on-error on the start step or the tests, no if on the start step (${github_lenient:-none})" \
  '[[ -z "$github_lenient" ]]'

# ---------------------------------------------------------------------------
echo ""
echo "2. Both platforms run the same two scripts"
# ---------------------------------------------------------------------------
# given / when -- each script, as the platform hands it to bash
"$YQ" eval "$AZURE_STEPS | select(.displayName == \"Start Test Services\") | .script" "$AZURE" > "$TEST_DIR/azure-start.sh"
"$YQ" eval "$AZURE_STEPS | select(.displayName == \"Stop Test Services\") | .script" "$AZURE" > "$TEST_DIR/azure-stop.sh"
"$YQ" eval "$GITHUB_STEPS | select(.name == \"Start test services\") | .run" "$GITHUB" > "$TEST_DIR/github-start.sh"
"$YQ" eval "$GITHUB_STEPS | select(.name == \"Stop test services\") | .run" "$GITHUB" > "$TEST_DIR/github-stop.sh"
github_shells="$("$YQ" eval "[$GITHUB_STEPS | select(.name == \"Start test services\" or .name == \"Stop test services\") | .shell] | join(\"|\")" "$GITHUB" 2> /dev/null)"
# then
assert_true "the start scripts are the same" 'cmp -s "$TEST_DIR/azure-start.sh" "$TEST_DIR/github-start.sh"'
assert_true "the stop scripts are the same" 'cmp -s "$TEST_DIR/azure-stop.sh" "$TEST_DIR/github-stop.sh"'
assert_true "the start script names $COMPOSE_FILE" 'grep -qF "$COMPOSE_FILE" "$TEST_DIR/azure-start.sh"'
assert_true "the GitHub steps run in bash ($github_shells)" '[[ "$github_shells" == "bash|bash" ]]'

# ---------------------------------------------------------------------------
echo ""
echo "3. What the scripts do, run as each platform runs them"
# ---------------------------------------------------------------------------
for platform in 'azure' 'github'; do
  options=''
  run_env=('BUILD_BUILDID=4242' 'SYSTEM_JOBATTEMPT=2')
  expected_project='test-services-4242-2'
  if [[ "$platform" == 'github' ]]; then
    options='-e -o pipefail'
    run_env=('GITHUB_RUN_ID=777' 'GITHUB_RUN_ATTEMPT=3')
    expected_project='test-services-777-3'
  fi
  RUN_ENV=("${run_env[@]}")
  # Read inside the assertions' `eval`, which ShellCheck cannot see.
  export COMPOSE_CALL="compose -p $expected_project -f $COMPOSE_FILE"

  # given -- a project with no Compose file
  # when
  run_step "$options" "$TEST_DIR/$platform-start.sh" 'no'
  # then
  assert_true "$platform: without the file, the start step passes ($STATUS)" '[[ "$STATUS" -eq 0 ]]'
  assert_true "...prints the one line ($OUTPUT)" '[[ "$OUTPUT" == "$NO_FILE_LINE" ]]'
  assert_true "...and calls no Docker (${CALLS:-none})" '[[ -z "$CALLS" ]]'

  # when
  run_step "$options" "$TEST_DIR/$platform-stop.sh" 'no'
  # then
  assert_true "$platform: without the file, the stop step passes ($STATUS), prints nothing and calls no Docker" \
    '[[ "$STATUS" -eq 0 && -z "$OUTPUT" && -z "$CALLS" ]]'

  # given -- a project with the Compose file
  # when
  run_step "$options" "$TEST_DIR/$platform-start.sh" 'yes'
  # then
  assert_true "$platform: with the file, the start step passes ($STATUS)" '[[ "$STATUS" -eq 0 ]]'
  assert_true "...and brings it up with --wait, as the project of this run (${CALLS//$'\n'/; })" \
    '[[ "$CALLS" == "compose version"$'"'"'\n'"'"'"$COMPOSE_CALL up --detach --wait" ]]'

  # when
  run_step "$options" "$TEST_DIR/$platform-stop.sh" 'yes'
  # then
  assert_true "$platform: with the file, the stop step takes the same project down with its volumes (${CALLS:-none})" \
    '[[ "$STATUS" -eq 0 && "$CALLS" == "$COMPOSE_CALL down --volumes" ]]'

  # given -- a Compose file whose services do not come up
  # when
  run_step "$options" "$TEST_DIR/$platform-start.sh" 'yes' 'fail'
  # then
  assert_true "$platform: a start that fails fails the step ($STATUS)" '[[ "$STATUS" -ne 0 ]]'
  assert_true "...after printing the services' logs (${CALLS//$'\n'/; })" '[[ "$CALLS" == *$'"'"'\n'"'"'"$COMPOSE_CALL logs" ]]'

  # given -- no CI variable names the run, as on a developer's machine
  RUN_ENV=()
  # when
  run_step "$options" "$TEST_DIR/$platform-start.sh" 'yes'
  # then
  assert_true "$platform: outside CI the project is test-services-local-1 (${CALLS//$'\n'/; })" \
    '[[ "$CALLS" == *"compose -p test-services-local-1 -f $COMPOSE_FILE up --detach --wait" ]]'
done

echo ""
echo "=========================================="
echo "Results: $TESTS_PASSED passed, $TESTS_FAILED failed"
echo "=========================================="
[[ "$TESTS_FAILED" -eq 0 ]]
