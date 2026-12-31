#!/usr/bin/env bash
# The Azure DevOps pipeline of a Yarn library, `azure-devops/javascript/yarn-library.yaml`, and the
# options the JavaScript stage templates take, for it and for an application:
#
#   1. the stages run in the order that makes a tag safe to publish, each hop forwards what the
#      consumer set, and a consumer of the stage templates that sets nothing keeps the jobs it had
#   2. every job that runs Yarn signs in to the private npm scope before its first Yarn command
#   3. the shards' coverage is joined from exactly the shards that ran
#   4. a tag publishes only the version it names, from `main`, to the registry the package names
#   5. an application's options: Vitest's shards are merged from exactly the ones that ran, a Playwright
#      job runs its part of the tests, and the image build receives what the consumer passes to it
#
# The scripts under 2 to 5 are read from the templates and executed the way the agent runs them,
# offline, with a stand-in `yarn` that records what it was asked for.

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)" || exit 1

JAVASCRIPT="$SCRIPTS_DIR/azure-devops/javascript"
ENTRY_POINT="$JAVASCRIPT/yarn-library.yaml"
STAGES=(
  '10-code-check/yarn.yaml' '20-security/yarn.yaml' '30-tests/yarn.yaml' '35-management/yarn.yaml'
  '40-delivery/yarn-library.yaml' '40-delivery/docker.yaml'
)

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

TESTS_PASSED=0
TESTS_FAILED=0

assert_equals() {
  local description="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo -e "${GREEN}  PASS: $description${NC}"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo -e "${RED}  FAIL: $description${NC}"
    echo -e "${RED}        expected: $expected${NC}"
    echo -e "${RED}        actual:   $actual${NC}"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

assert_contains() {
  local description="$1" expected="$2" text="$3"
  if [[ "$text" == *"$expected"* ]]; then
    echo -e "${GREEN}  PASS: $description${NC}"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo -e "${RED}  FAIL: $description${NC}"
    echo -e "${RED}        '$expected' is not in: $text${NC}"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

WORK_DIR="$(mktemp -d)" || exit 1
trap 'rm -rf "$WORK_DIR"' EXIT
mkdir -p "$WORK_DIR/bin" || exit 1

. "$SCRIPTS_DIR/global/scripts/shared/pinned-versions.sh"
. "$SCRIPTS_DIR/global/scripts/shared/verify-download.sh"
. "$SCRIPTS_DIR/global/scripts/shared/resolve-yq.sh"
YQ=""
resolve_yq "$WORK_DIR/yqbin" || {
  echo -e "${RED}could not resolve mikefarah/yq, so no assertion can run${NC}"
  exit 1
}

# declared <file> <parameter> -- its type and default, as `type|default`.
declared() {
  local file="$1" name="$2"
  NAME="$name" "$YQ" eval '.parameters[] | select(.name == strenv(NAME)) | .type + "|" + (.default | tostring)' "$file"
}

# parameter <file> <parameter> -- all it declares, on one line, the values it accepts included.
parameter() {
  local file="$1" name="$2"
  NAME="$name" "$YQ" eval '.parameters[] | select(.name == strenv(NAME)) | @json' "$file"
}

# step_script <file> <display name> -- the script of a step, wherever in the file it is.
step_script() {
  local file="$1" name="$2"
  NAME="$name" "$YQ" eval '.. | select(tag == "!!map") | select(.displayName == strenv(NAME)) | .script' "$file"
}

# The stand-in: records its arguments and fails on the command YARN_FAILS_ON names.
cat > "$WORK_DIR/bin/yarn" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$YARN_LOG"
[[ "$*" != "${YARN_FAILS_ON:-}" ]]
STUB
chmod +x "$WORK_DIR/bin/yarn" || exit 1
export YARN_LOG="$WORK_DIR/yarn.log"

echo "=========================================="
echo "Azure DevOps Yarn library pipeline"
echo "=========================================="

# ---------------------------------------------------------------------------
echo ""
echo "1. The stages, and what a consumer that sets nothing keeps"
# ---------------------------------------------------------------------------
assert_equals "the three gates run together, the reports follow the tests, and the delivery follows every gate" \
  'stages/10-code-check/yarn.yaml [] stages/20-security/yarn.yaml [] stages/30-tests/yarn.yaml [] stages/35-management/yarn.yaml ["tests"] stages/40-delivery/yarn-library.yaml ["code_check","security","tests"]' \
  "$("$YQ" eval '.stages[] | .template + " " + (.parameters.DEPENDS_ON | @json)' "$ENTRY_POINT" | paste -sd' ')"
assert_equals "every stage that installs the project runs the consumer's INSTALL_COMMAND" \
  'RUN_BEFORE_CODE_CHECK RUN_BEFORE_TESTS RUN_BEFORE_MANAGEMENT RUN_BEFORE_DELIVERY' \
  "$("$YQ" eval '.stages[].parameters | to_entries | .[] | select(.value == "${{ parameters.INSTALL_COMMAND }}") | .key' "$ENTRY_POINT" | paste -sd' ')"
assert_equals "the number of shards reaches the tests" '${{ parameters.TEST_SHARDS }}' \
  "$("$YQ" eval '.stages[] | select(.template == "stages/30-tests/*") | .parameters.TEST_SHARDS' "$ENTRY_POINT")"
assert_equals "...and the scope reaches all five stages" '5' \
  "$("$YQ" eval '[.stages[] | select(.parameters.NPM_SCOPE == "${{ parameters.NPM_SCOPE }}")] | length' "$ENTRY_POINT")"

for file in "$ENTRY_POINT" "${STAGES[@]/#/$JAVASCRIPT/stages/}"; do
  assert_equals "${file#"$JAVASCRIPT/"}: no scope unless the consumer names one" 'string|' "$(declared "$file" NPM_SCOPE)"
done
TESTS_STAGE="$JAVASCRIPT/stages/30-tests/yarn.yaml"
assert_equals "the suite runs in one job unless the consumer asks for more" 'number|1' "$(declared "$TESTS_STAGE" TEST_SHARDS)"
assert_equals "...with the end-to-end tests" 'boolean|true' "$(declared "$TESTS_STAGE" ENABLE_E2E_TESTS)"
assert_equals "...which a library has only when it says so" 'boolean|false' "$(declared "$ENTRY_POINT" ENABLE_E2E_TESTS)"
for parameter in ENABLE_E2E_TESTS E2E_RUNNER E2E_SHARDS E2E_VM_IMAGE ENABLE_E2E_GATE; do
  assert_equals "$parameter reaches the library's tests" "\${{ parameters.$parameter }}" \
    "$(NAME="$parameter" "$YQ" eval '.stages[] | select(.template == "stages/30-tests/*") | .parameters[strenv(NAME)]' "$ENTRY_POINT")"
  [[ "$parameter" == 'ENABLE_E2E_TESTS' ]] || assert_equals "...declared as the tests stage declares it" \
    "$(parameter "$TESTS_STAGE" "$parameter")" "$(parameter "$ENTRY_POINT" "$parameter")"
done
assert_equals "...and without the package check" 'boolean|false' "$(declared "$TESTS_STAGE" ENABLE_PACKAGE_CHECK)"
for parameter in JUNIT_RELATIVE_PATH COBERTURA_RELATIVE_PATH LCOV_RELATIVE_PATH; do
  assert_equals "$parameter defaults to what the step it is forwarded to always read" \
    "$(declared "$JAVASCRIPT/stages/30-tests/steps/test-all.yaml" "$parameter")" "$(declared "$TESTS_STAGE" "$parameter")"
done

# ---------------------------------------------------------------------------
echo ""
echo "2. The private npm scope"
# ---------------------------------------------------------------------------
# Every job's steps in order, one job per line: `<job> <template, or "inline">:<runs a script>,...`.
jobs="$(for file in "${STAGES[@]/#/$JAVASCRIPT/stages/}"; do
  "$YQ" eval '.. | select(tag == "!!map") | select(has("job"))
    | .job + " " + ([.steps[] | (.template // "inline") + ":" + ((has("bash") or has("script")) | tostring)] | join(","))' "$file"
done)"
assert_equals "every job signs in, but the one that only joins the shards' coverage" 'test_all steps/test-merge.yaml:false' \
  "$(grep -v 'npm-scope-auth' <<< "$jobs")"
assert_equals "...before its first script" '' \
  "$(grep 'npm-scope-auth' <<< "$jobs" | sed 's/npm-scope-auth.*//' | grep -E 'steps/|:true')"

# given
AUTH="$JAVASCRIPT/abstracts/npm-scope-auth.yaml"
step_script "$AUTH" 'Sign in to the private npm scope' > "$WORK_DIR/sign-in.sh"
mkdir -p "$WORK_DIR/workspace" || exit 1

# when
signed_in="$(PIPELINE_WORKSPACE="$WORK_DIR/workspace" NPM_SCOPE='acme' SYSTEM_ACCESSTOKEN='fixture-token-placeholder' \
  bash "$WORK_DIR/sign-in.sh" 2>&1)"

# then
assert_equals "the token is the scope's, and nothing else is configured" \
  '{"npmScopes":{"acme":{"npmAuthToken":"fixture-token-placeholder"}}}' \
  "$("$YQ" eval --output-format=json --indent=0 '.' "$WORK_DIR/workspace/.yarnrc.yml")"
assert_equals "only the agent's user can read it" '600' "$(stat -c '%a' "$WORK_DIR/workspace/.yarnrc.yml")"
assert_equals "the log shows nothing" '' "$signed_in"

# ---------------------------------------------------------------------------
echo ""
echo "3. The shards"
# ---------------------------------------------------------------------------
# given: two shards that both load `a.ts`, each leaving its report where its job uploads it from and
# the merge job's download puts it
SHARD="$JAVASCRIPT/stages/30-tests/steps/test-shard.yaml"
MERGE="$JAVASCRIPT/stages/30-tests/steps/test-merge.yaml"
artifact="$("$YQ" eval '.steps[] | select(.task == "PublishPipelineArtifact@1") | .inputs | .artifactName + "/" + (.targetPath | sub(".*/", ""))' "$SHARD")"
pattern="$("$YQ" eval '.steps[] | select(.task == "DownloadPipelineArtifact@2") | .inputs.patterns' "$MERGE")"
PROJECT="$WORK_DIR/project"
for shard in 1 2; do
  report="${artifact/'$(System.JobPositionInPhase)'/$shard}"
  # shellcheck disable=SC2053 # the pattern is a glob on purpose
  [[ "$report" == $pattern ]] && matched=yes || matched=no
  assert_equals "the merge job downloads the coverage of shard $shard" 'yes' "$matched"
  mkdir -p "$PROJECT/coverage/shards/${report%/*}" || exit 1
done
printf 'SF:src/a.ts\nDA:1,1\nDA:2,0\nBRDA:1,0,0,1\nBRDA:1,0,1,0\nend_of_record\n' > "$PROJECT/coverage/shards/coverage-shard-1/lcov.info"
printf 'SF:src/a.ts\nDA:1,2\nDA:2,1\nBRDA:1,0,0,2\nBRDA:1,0,1,0\nend_of_record\nSF:src/b.ts\nDA:1,0\nDA:2,0\nend_of_record\n' \
  > "$PROJECT/coverage/shards/coverage-shard-2/lcov.info"

# merge <shards> -- the merge job's step, in the project. Leaves STATUS and LOG.
merge() {
  local shards="$1"
  step_script "$MERGE" 'Merge the Coverage of the Shards' \
    | sed -e "s|[$](Scripts\.Directory)|$SCRIPTS_DIR|" -e "s|[$]{{ parameters\.TEST_SHARDS }}|$shards|" > "$WORK_DIR/merge.sh"
  STATUS=0
  LOG="$(cd "$PROJECT" && bash "$WORK_DIR/merge.sh" 2>&1)" || STATUS=$?
}

# when
merge 2

# then
assert_equals "the merge succeeds" '0' "$STATUS"
assert_equals "a line's hits add up across the shards" 'DA:1,3 DA:2,1 DA:1,0 DA:2,0' \
  "$(grep '^DA:' "$PROJECT/coverage/lcov.info" | paste -sd' ')"
assert_contains "the coverage is the whole suite's" 'COVERAGE_PERCENT=50.00%' "$LOG"
assert_contains "Azure DevOps reads which branches ran" '<line number="1" hits="3" branch="true" condition-coverage="50% (1/2)"/>' \
  "$(cat "$PROJECT/coverage/cobertura-coverage.xml")"

# given: a third shard that left no coverage
rm -f "$PROJECT/coverage/lcov.info" "$PROJECT/coverage/cobertura-coverage.xml"

# when
merge 3

# then
assert_equals "a shard without coverage fails the merge" '1' "$STATUS"
assert_contains "...which names it" 'no coverage from shard(s) 3 of 3' "$LOG"
assert_equals "...and leaves no report to publish" 'no' "$([[ -e "$PROJECT/coverage/lcov.info" ]] && echo yes || echo no)"

# when: the third of four jobs runs its part
: > "$YARN_LOG"
step_script "$SHARD" 'Run Tests' \
  | sed -e 's|[$](System\.JobPositionInPhase)|3|' -e 's|[$](System\.TotalJobsInPhase)|4|' > "$WORK_DIR/shard.sh"
PATH="$WORK_DIR/bin:$PATH" bash "$WORK_DIR/shard.sh"

# then
assert_equals "a shard runs its part of the project's own coverage script" \
  'test:coverage --shard=3/4 --coverageReporters=lcovonly --maxWorkers=100%' "$(cat "$YARN_LOG")"
assert_equals "...and its test results are published when tests failed" 'succeededOrFailed()' \
  "$("$YQ" eval '.steps[] | select(.task == "PublishTestResults@2") | .condition' "$SHARD")"

# ---------------------------------------------------------------------------
echo ""
echo "4. The delivery"
# ---------------------------------------------------------------------------
DELIVERY="$JAVASCRIPT/stages/40-delivery/yarn-library.yaml"
assert_equals "a push to main delivers only when every gate succeeded, and a tag, whose gates are skipped, when none failed" \
  "or(and(succeeded(), eq(variables['Build.SourceBranch'], 'refs/heads/main')), and(not(failed()), not(canceled()), startsWith(variables['Build.SourceBranch'], 'refs/tags/')))" \
  "$("$YQ" eval '.stages[0].condition' "$DELIVERY")"
assert_equals "only a tag publishes" "startsWith(variables['Build.SourceBranch'], 'refs/tags/')" \
  "$("$YQ" eval '.stages[0].jobs[] | select(.job == "publish_prod") | .condition' "$DELIVERY")"
assert_equals "...from a checkout that holds main" '0' \
  "$("$YQ" eval '.stages[0].jobs[] | select(.job == "publish_prod") | .steps[0].fetchDepth' "$DELIVERY")"

# publish <tag> [jq filter] -- the publish step on the build of a tag of `@acme/widgets` 1.2.0, whose
# package.json the filter changed. The commit is on main unless OFF_MAIN is set. Leaves STATUS, LOG
# and CALLS, what Yarn was asked for in order.
publish() {
  local tag="$1" filter="${2:-.}" repo="$WORK_DIR/library"
  rm -rf "$repo"
  mkdir -p "$repo" || return 1
  jq -n "{name: \"@acme/widgets\", version: \"1.2.0\", publishConfig: {registry: \"https://registry.example.invalid/\"}} | $filter" \
    > "$repo/package.json" || return 1
  git -C "$repo" init -q -b main || return 1
  git -C "$repo" config user.name 'Fixture'
  git -C "$repo" config user.email 'fixture@example.invalid'
  git -C "$repo" config commit.gpgsign false
  git -C "$repo" config core.hooksPath "$repo/.git/no-hooks"
  git -C "$repo" add package.json || return 1
  git -C "$repo" commit -q -m 'chore(bump): bumped version to 1.2.0' || return 1
  git -C "$repo" update-ref refs/remotes/origin/main HEAD || return 1
  if [[ -n "${OFF_MAIN:-}" ]]; then
    git -C "$repo" commit -q --allow-empty -m 'feat: added what nobody reviewed' || return 1
  fi

  step_script "$DELIVERY" 'Publish the Package' | sed "s|[$](Scripts\.Directory)|$SCRIPTS_DIR|" > "$WORK_DIR/publish.sh"
  : > "$YARN_LOG"
  STATUS=0
  LOG="$(cd "$repo" && PATH="$WORK_DIR/bin:$PATH" BUILD_SOURCEBRANCH="refs/tags/$tag" NPM_SCOPE="${NPM_SCOPE-acme}" \
    bash "$WORK_DIR/publish.sh" 2>&1)" || STATUS=$?
  CALLS="$(paste -sd';' "$YARN_LOG")"
}

publish 1.2.0
assert_equals "the tag of the package's version checks the package, then publishes it" \
  '0 pack:check;npm publish --tolerate-republish' "$STATUS $CALLS"
publish 1.2.0-3 '.version = "1.2.0-3"'
assert_equals "...and so does the fourth segment of a fork" '0 pack:check;npm publish --tolerate-republish' "$STATUS $CALLS"

for tag in 'v1.2.0' '1.2' 'nightly' '1.2.0-rc.1' 'widgets/1.2.0'; do
  publish "$tag"
  assert_equals "tag '$tag' is no release version: skipped" '0 ' "$STATUS $CALLS"
done
publish 1.2.0 '.private = true'
assert_equals "a private package is skipped" '0 ' "$STATUS $CALLS"

publish 1.2.1
assert_equals "a tag that is not the package's version fails before Yarn runs" '1 ' "$STATUS $CALLS"
assert_contains "...and says which version it is" "'1.2.0'" "$LOG"
OFF_MAIN=yes publish 1.2.0
assert_equals "so does a commit that is not on main" '1 ' "$STATUS $CALLS"
publish 1.2.0 'del(.publishConfig)'
assert_equals "...and a package with a private scope that names no registry" '1 ' "$STATUS $CALLS"
NPM_SCOPE='' publish 1.2.0 'del(.publishConfig)'
assert_equals "without a private scope, the default registry is the right one" \
  '0 pack:check;npm publish --tolerate-republish' "$STATUS $CALLS"
YARN_FAILS_ON='pack:check' publish 1.2.0
assert_equals "a package that fails its check is never published" '1 pack:check' "$STATUS $CALLS"

# ---------------------------------------------------------------------------
echo ""
echo "5. An application's options"
# ---------------------------------------------------------------------------
STEPS="$JAVASCRIPT/stages/30-tests/steps"
for option in 'TEST_RUNNER string|jest' 'E2E_RUNNER string|cypress' 'E2E_SHARDS number|1' 'E2E_VM_IMAGE string|' \
  'ENABLE_E2E_GATE boolean|false' 'ENABLE_BUNDLE_BUDGET boolean|false'; do
  assert_equals "${option%% *}: a consumer that does not set it keeps the jobs it had" "${option#* }" \
    "$(declared "$TESTS_STAGE" "${option%% *}")"
done
assert_equals "each job runs only under the option that asks for it" \
  "\${{ if le(parameters.TEST_SHARDS, 1) }}: test_all
\${{ elseif eq(parameters.TEST_RUNNER, 'vitest') }}: test_shard test_all
\${{ else }}: test_shard test_all
\${{ if eq(parameters.ENABLE_PACKAGE_CHECK, true) }}: test_package
\${{ if eq(parameters.ENABLE_BUNDLE_BUDGET, true) }}: test_budget
\${{ if and(eq(parameters.ENABLE_E2E_TESTS, true), eq(parameters.E2E_RUNNER, 'playwright')) }}: test_e2e
\${{ elseif eq(parameters.ENABLE_E2E_TESTS, true) }}: test_e2e" \
  "$("$YQ" eval '.stages[0].jobs[] | to_entries | .[] | select(.key == "$*") | .key + ": " + ([.value[].job] | join(" "))' "$TESTS_STAGE")"
assert_equals "a failing end-to-end test, of either runner, fails the stage only when the consumer says so" \
  '${{ not(parameters.ENABLE_E2E_GATE) }} ${{ not(parameters.ENABLE_E2E_GATE) }}' \
  "$("$YQ" eval '.. | select(tag == "!!map") | select(.job == "test_e2e") | .continueOnError' "$TESTS_STAGE" | paste -sd' ')"

assert_equals "...and both take the pool the consumer names: its own agents first, then the hosted image" \
  '${{ parameters.SELF_HOSTED_POOL }}|Azure Pipelines ${{ parameters.E2E_VM_IMAGE }}
${{ parameters.SELF_HOSTED_POOL }}|Azure Pipelines ${{ parameters.E2E_VM_IMAGE }}' \
  "$("$YQ" eval '.. | select(tag == "!!map") | select(.job == "test_e2e")
    | .["${{ if ne(parameters.SELF_HOSTED_POOL, '"''"') }}"].pool.name + "|"
    + (.["${{ elseif ne(parameters.E2E_VM_IMAGE, '"''"') }}"].pool | .name + " " + .vmImage)' "$TESTS_STAGE")"

# run_step <file> <display name> <job> <jobs> [shards] -- a step's script as job <job> of <jobs> runs it, in
# the project unless the step names the agent's temporary directory. Leaves STATUS, LOG and CALLS.
TEMP="$WORK_DIR/temp"
run_step() {
  local file="$1" name="$2" job="$3" jobs="$4" shards="${5:-}" directory="$PROJECT"
  [[ "$(NAME="$name" "$YQ" eval '.steps[] | select(.displayName == strenv(NAME)) | .workingDirectory' "$file")" != '$(Agent.TempDirectory)' ]] \
    || directory="$TEMP"
  step_script "$file" "$name" \
    | sed -e "s|[$](System\.JobPositionInPhase)|$job|g" -e "s|[$](System\.TotalJobsInPhase)|$jobs|g" \
      -e "s|[$](Agent\.TempDirectory)|$TEMP|g" -e "s|[$]{{ parameters\.TEST_SHARDS }}|$shards|g" > "$WORK_DIR/step.sh"
  : > "$YARN_LOG"
  STATUS=0
  LOG="$(cd "$directory" && PATH="$WORK_DIR/bin:$PATH" bash "$WORK_DIR/step.sh" 2>&1)" || STATUS=$?
  CALLS="$(paste -sd';' "$YARN_LOG")"
}

# given: the reports of two Vitest shards, each where its job uploads it from and the merge job's
# download puts it
SHARD="$STEPS/test-shard-vitest.yaml"
MERGE="$STEPS/test-merge-vitest.yaml"
report="$("$YQ" eval '.steps[] | select(.task == "PublishPipelineArtifact@1") | .inputs.targetPath' "$SHARD")"
artifact="$("$YQ" eval '.steps[] | select(.task == "PublishPipelineArtifact@1") | .inputs.artifactName' "$SHARD")/${report##*/}"
pattern="$("$YQ" eval '.steps[] | select(.task == "DownloadPipelineArtifact@2") | .inputs.patterns' "$MERGE")"
download="$("$YQ" eval '.steps[] | select(.task == "DownloadPipelineArtifact@2") | .inputs.targetPath' "$MERGE")"
download="${download/'$(Agent.TempDirectory)'/$TEMP}"
for shard in 1 2; do
  downloaded="${artifact//'$(System.JobPositionInPhase)'/$shard}"
  # shellcheck disable=SC2053 # the pattern is a glob on purpose
  [[ "$downloaded" == $pattern ]] && matched=yes || matched=no
  assert_equals "the merge job downloads the report of Vitest shard $shard" 'yes' "$matched"
  mkdir -p "$download/${downloaded%/*}" || exit 1
  echo "shard $shard" > "$download/$downloaded"
done

# when
run_step "$SHARD" 'Run Tests' 3 4

# then
report="${report/'$(Agent.TempDirectory)'/$TEMP}"
assert_equals "a Vitest shard runs its part, held to no threshold, and writes the report its job uploads" \
  "test:coverage --shard=3/4 --reporter=default --reporter=junit --reporter=blob --outputFile.blob=${report//'$(System.JobPositionInPhase)'/3} --coverage.reporter=json-summary --coverage.thresholds.lines=0 --coverage.thresholds.branches=0 --coverage.thresholds.functions=0 --coverage.thresholds.statements=0" \
  "$CALLS"
assert_equals "...and its test results are published when tests failed" 'succeededOrFailed()' \
  "$("$YQ" eval '.steps[] | select(.task == "PublishTestResults@2") | .condition' "$SHARD")"

# when
run_step "$MERGE" 'Gather the Reports of the Shards' 1 1 2

# then
assert_equals "the reports are gathered in one directory, the only layout Vitest merges" '0 vitest-shard-1.json vitest-shard-2.json' \
  "$STATUS $(find "$TEMP/vitest-reports" -mindepth 1 -printf '%f\n' | sort | paste -sd' ')"
run_step "$MERGE" 'Merge the Reports of the Shards' 1 1
assert_equals "...which the project's own coverage script merges, thresholds and all" \
  "test:coverage --merge-reports=$TEMP/vitest-reports" "$CALLS"

# given: the first of two shards left no report
rm -rf "$TEMP/vitest-reports"
echo 'shard 2' > "$download/${artifact//'$(System.JobPositionInPhase)'/2}"

# when
run_step "$MERGE" 'Gather the Reports of the Shards' 1 1 2

# then
assert_equals "a Vitest shard without a report fails the merge" '1' "$STATUS"
assert_contains "...which names it" 'vitest-shard-1.json' "$LOG"

# when: the second of three jobs runs its part of the Playwright tests
run_step "$STEPS/test-e2e-playwright.yaml" 'Install Chromium' 2 3
installed="$CALLS"
run_step "$STEPS/test-e2e-playwright.yaml" 'Run Tests' 2 3

# then
assert_equals "a Playwright job installs the browser its Playwright wants, then runs its part" \
  'playwright install --with-deps chromium;e2e --shard=2/3' "$installed;$CALLS"
assert_equals "...with the settings the project keeps for CI" 'true' \
  "$("$YQ" eval '.steps[] | select(.displayName == "Run Tests") | .env.CI' "$STEPS/test-e2e-playwright.yaml")"
assert_equals "the budget is checked on a fresh build" 'yarn build;yarn budget' \
  "$("$YQ" eval '.steps[] | select(has("script")) | .script' "$STEPS/test-budget.yaml" | paste -sd';')"

DOCKER="$JAVASCRIPT/stages/40-delivery/docker.yaml"
for parameter in DOCKER_BUILD_ARGS RUN_BEFORE_BUILD; do
  assert_equals "$parameter reaches the image build" "\${{ parameters.$parameter }}" \
    "$(NAME="$parameter" "$YQ" eval '.. | select(tag == "!!map") | select(.template == "steps/delivery.yaml") | .parameters[strenv(NAME)]' "$DOCKER")"
  assert_equals "...and defaults to what the step it is forwarded to always used" \
    "$(declared "$JAVASCRIPT/stages/40-delivery/steps/delivery.yaml" "$parameter")" "$(declared "$DOCKER" "$parameter")"
done

echo ""
echo "================================"
echo -e "Tests passed: ${GREEN}${TESTS_PASSED}${NC}"
if [[ $TESTS_FAILED -gt 0 ]]; then
  echo -e "Tests failed: ${RED}${TESTS_FAILED}${NC}"
  exit 1
fi
echo "All Azure DevOps Yarn library tests passed!"
