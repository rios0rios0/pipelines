#!/usr/bin/env bash
# Holds the Azure DevOps stages to artifact names that a re-run of a failed job can publish again.
#
# Azure DevOps takes an artifact name once per run and keeps what the first attempt published. A scan
# that published `semgrep` under `condition: always()` therefore took the name when it failed, and
# "Rerun failed jobs" then failed on `Artifact semgrep already exists` although the scan had passed: no
# retry of that job could ever go green. So:
#
#   1. A step that can publish after a failure names its artifact after the attempt
#      (`$(System.JobAttempt)`). A fixed name is only for a step that runs after success alone.
#   2. A report a later job downloads by name goes through `publish-report-artifact.yaml`: the plain
#      name for the first passing attempt, `<name>-attempt-<n>` for a later one.
#   3. `download-report-artifact.yaml` reads the newest passing attempt's, never a failed one's, and
#      both say so when the build API leaves them unsure. The job's token never reaches a command line.
#   4. A test shard publishes last, so an attempt that fails has not taken the name the merge reads.
#
# The scripts of both templates are read from the YAML and run against a `curl` stand-in.

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)" || exit 1

AZURE="$SCRIPTS_DIR/azure-devops"
PUBLISH="$AZURE/global/abstracts/publish-report-artifact.yaml"
DOWNLOAD="$AZURE/global/abstracts/download-report-artifact.yaml"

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
    assert_equals "$description" 'found' 'found'
  else
    assert_equals "$description" "text holding '$expected'" "$text"
  fi
}

# The templates are read with mikefarah/yq, resolved the way every script here resolves it.
WORK_DIR="$(mktemp -d)" || exit 1
trap 'rm -rf "$WORK_DIR"' EXIT
. "$SCRIPTS_DIR/global/scripts/shared/pinned-versions.sh"
. "$SCRIPTS_DIR/global/scripts/shared/verify-download.sh"
. "$SCRIPTS_DIR/global/scripts/shared/resolve-yq.sh"
YQ=""
resolve_yq "$WORK_DIR/yqbin" || {
  echo -e "${RED}could not resolve mikefarah/yq, so no assertion can run${NC}"
  exit 1
}

# publishes <file...> -- one `<file>|<artifact>|<condition>` line per step that publishes an artifact,
# the `publish:` shorthand included.
publishes() {
  "$YQ" eval --no-doc '.. | select(tag == "!!map")
    | select(((.task // "") | test("^Publish(Pipeline|Build)Artifacts?@")) or (has("publish") and .publish != "none"))
    | filename + "|" + (.inputs.artifactName // .inputs.ArtifactName // .inputs.artifact // .artifact // "")
    + "|" + (.condition // "succeeded()")' "$@"
}

# retry_breakers <file...> -- the publishes that can run after a failure under a name no retry can
# take again. A condition of one's own replaces `succeeded()`, so it must start with it.
retry_breakers() {
  local file artifact condition
  while IFS='|' read -r file artifact condition; do
    [[ "$artifact" != *'$(System.JobAttempt)'* ]] || continue
    [[ "$condition" != 'succeeded()' && "$condition" != 'and(succeeded(),'* ]] || continue
    echo "${file#"$SCRIPTS_DIR/"}: '$artifact' under $condition"
  done < <(publishes "$@")
}

# step_field <file> <yq path> <display name> -- a field of the step with that display name.
step_field() {
  local file="$1" field="$2" name="$3"
  NAME="$name" "$YQ" eval ".. | select(tag == \"!!map\") | select(.displayName == strenv(NAME)) | $field" "$file"
}

echo "=========================================="
echo "Azure DevOps report artifacts"
echo "=========================================="

# ---------------------------------------------------------------------------
echo ""
echo "1. No failed attempt takes a fixed name"
# ---------------------------------------------------------------------------
# given: one step per way to publish, the last three harmless
cat > "$WORK_DIR/stage.yaml" <<'YAML'
steps:
  - {task: 'PublishPipelineArtifact@1', condition: always(), inputs: {artifactName: 'always'}}
  - {task: 'PublishPipelineArtifact@1', condition: succeededOrFailed(), inputs: {artifact: 'either'}}
  - {task: 'PublishPipelineArtifact@1', condition: "eq(variables['KIND'], 'zip')", inputs: {artifactName: 'own-condition'}}
  - {publish: 'build/reports', artifact: 'shorthand', condition: failed()}
  - {task: 'PublishPipelineArtifact@1', condition: always(), inputs: {artifactName: 'attempt-$(System.JobAttempt)'}}
  - {task: 'PublishPipelineArtifact@1', inputs: {artifactName: 'default-condition'}}
  - {task: 'PublishPipelineArtifact@1', condition: "and(succeeded(), eq(variables['KIND'], 'zip'))", inputs: {artifactName: 'after-success'}}
YAML
mapfile -t TEMPLATES < <(find "$AZURE" -name '*.yaml' | sort)

# when / then
assert_equals "the check sees every way to publish after a failure, and nothing else" \
  'always either own-condition shorthand' \
  "$(retry_breakers "$WORK_DIR/stage.yaml" | sed "s/^[^']*'\([^']*\)'.*/\1/" | paste -sd' ')"
assert_equals "it reads the stages, not an empty list" 'yes' \
  "$([[ "$(publishes "${TEMPLATES[@]}" | wc -l)" -ge 20 ]] && echo yes || echo no)"
assert_equals "no stage publishes a fixed name after a failure" '' "$(retry_breakers "${TEMPLATES[@]}")"

# ---------------------------------------------------------------------------
echo ""
echo "2. A report that a later job reads"
# ---------------------------------------------------------------------------
# through <template> -- one `<file> <artifact>` line per inclusion of the template.
through() {
  local template="$1"
  TEMPLATE="/$template" "$YQ" eval --no-doc '.. | select(tag == "!!map")
    | select((.template // "") | test(strenv(TEMPLATE) + "$")) | filename + " " + .parameters.ARTIFACT_NAME' "${TEMPLATES[@]}" \
    | sed "s|^$AZURE/||"
}
assert_equals "each is published through the shared template" \
  'dart/stages/30-tests/dart.yaml coverage
javascript/stages/30-tests/steps/test-all.yaml coverage-cobertura
javascript/stages/30-tests/steps/test-all.yaml coverage-lcov
javascript/stages/30-tests/steps/test-merge-vitest.yaml coverage-cobertura
javascript/stages/30-tests/steps/test-merge-vitest.yaml coverage-lcov
javascript/stages/30-tests/steps/test-merge.yaml coverage-cobertura
javascript/stages/30-tests/steps/test-merge.yaml coverage-lcov
terra/stages/30-tests/terra.yaml terra-coverage' "$(through publish-report-artifact.yaml | LC_ALL=C sort)"
assert_equals "...and read through its counterpart" \
  'global/stages/35-management/sonarqube.yaml ${{ parameters.COVERAGE_ARTIFACT_NAME }}
javascript/stages/35-management/steps/sonarqube.yaml coverage-cobertura
javascript/stages/35-management/steps/sonarqube.yaml coverage-lcov' "$(through download-report-artifact.yaml | LC_ALL=C sort)"

DISPLAY='${{ parameters.DISPLAY_NAME }}'
for template in "$PUBLISH" "$DOWNLOAD"; do
  assert_equals "${template##*/} uses the name its script chose" '$(REPORT_ARTIFACT_NAME)' \
    "$(step_field "$template" '.inputs.artifactName' "$DISPLAY")"
done
assert_equals "a failed attempt keeps its reports under a name no reader takes for a passing one" \
  '${{ parameters.ARTIFACT_NAME }}-failed-attempt-$(System.JobAttempt)|or(failed(), canceled())|true' \
  "$(step_field "$PUBLISH" '.inputs.artifactName + "|" + .condition + "|" + (.continueOnError | tostring)' "$DISPLAY (Failed Attempt)")"

# The stand-in answers what the case needs, and records how it was asked.
mkdir -p "$WORK_DIR/bin" || exit 1
cat > "$WORK_DIR/bin/curl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$CURL_LOG.args"
cat > "$CURL_LOG.stdin"
printf '%s' "$CURL_ANSWER"
exit "${CURL_STATUS:-0}"
STUB
chmod +x "$WORK_DIR/bin/curl" || exit 1
export CURL_LOG="$WORK_DIR/curl"

# run_template <file> <display name> <answer> [curl's exit status] -- leaves LOG and NAME, the artifact
# the step chose.
run_template() {
  local file="$1" step="$2" answer="$3" curl_status="${4:-0}"
  step_field "$file" '.bash' "$step" > "$WORK_DIR/step.sh"
  LOG="$(PATH="$WORK_DIR/bin:$PATH" CURL_ANSWER="$answer" CURL_STATUS="$curl_status" REPORT_NAME='coverage' \
    SYSTEM_COLLECTIONURI='https://ci.example.test/org/' SYSTEM_TEAMPROJECTID='project-id' BUILD_BUILDID=42 \
    SYSTEM_JOBATTEMPT=2 SYSTEM_ACCESSTOKEN='fixture-token-placeholder' bash "$WORK_DIR/step.sh" 2>&1)"
  NAME="$(sed -n 's/^##vso\[task\.setvariable variable=REPORT_ARTIFACT_NAME\]//p' <<< "$LOG")"
}

# assert_asked <what> <query> -- the last request named this run, with its token on stdin alone.
assert_asked() {
  local what="$1" query="$2"
  assert_contains "$what asks about this run" "https://ci.example.test/org/project-id/_apis/build/builds/42/artifacts?$query" \
    "$(cat "$CURL_LOG.args")"
  assert_equals "...with the token on stdin" 'Authorization: Bearer fixture-token-placeholder' "$(cat "$CURL_LOG.stdin")"
  assert_equals "...and never on the command line" '0' "$(grep -c 'fixture-token-placeholder' "$CURL_LOG.args")"
}

CHOOSE="$DISPLAY: Choose the Name"
run_template "$PUBLISH" "$CHOOSE" 404
assert_equals "the first passing attempt takes the plain name" 'coverage' "$NAME"
assert_asked "it" 'artifactName=coverage&'
run_template "$PUBLISH" "$CHOOSE" 200
assert_equals "a later one takes a name of its own" 'coverage-attempt-2' "$NAME"
assert_contains "...and warns whoever downloads the plain name" "##vso[task.logissue type=warning]An earlier attempt already published 'coverage'" "$LOG"
run_template "$PUBLISH" "$CHOOSE" 500
assert_equals "an unclear answer keeps the plain name, so a collision stays loud" 'coverage' "$NAME"
assert_contains "...and says so" '##vso[task.logissue type=warning]Could not tell' "$LOG"

# ---------------------------------------------------------------------------
echo ""
echo "3. The newest passing attempt is the one read"
# ---------------------------------------------------------------------------
FIND="$DISPLAY: Find the Newest"
# artifacts <name...> -- the build API's answer for a run that holds them.
artifacts() {
  jq -cn '{count: ($ARGS.positional | length), value: [$ARGS.positional[] | {id: 1, name: ., resource: {type: "PipelineArtifact"}}]}' --args "$@"
}

run_template "$DOWNLOAD" "$FIND" "$(artifacts semgrep-1 coverage)"
assert_equals "the plain name when nothing was published again" 'coverage' "$NAME"
assert_asked "it" 'api-version'
run_template "$DOWNLOAD" "$FIND" "$(artifacts coverage-attempt-10 coverage coverage-attempt-9)"
assert_equals "the highest attempt, compared as a number" 'coverage-attempt-10' "$NAME"
run_template "$DOWNLOAD" "$FIND" "$(artifacts coverage coverage-attempt-2 | jq .)"
assert_equals "...however the answer is spaced" 'coverage-attempt-2' "$NAME"
run_template "$DOWNLOAD" "$FIND" \
  "$(artifacts coverage-failed-attempt-3 coverage-lcov-attempt-4 terra-coverage-attempt-5 coverage-attempt-6x coverage)"
assert_equals "never a failed attempt's, nor another report's" 'coverage' "$NAME"
for answer in '|22' '<html>sign in</html>|0'; do
  run_template "$DOWNLOAD" "$FIND" "${answer%|*}" "${answer#*|}"
  assert_equals "an answer it cannot read ('${answer%|*}') falls back to the plain name" 'coverage' "$NAME"
  assert_contains "...and warns that it may be an earlier attempt's" '##vso[task.logissue type=warning]Could not list' "$LOG"
done

# ---------------------------------------------------------------------------
echo ""
echo "4. The test shards"
# ---------------------------------------------------------------------------
for shard in test-shard test-shard-vitest; do
  assert_equals "$shard.yaml publishes what the merge reads in its last step" 'PublishPipelineArtifact@1' \
    "$("$YQ" eval '.steps[-1].task' "$AZURE/javascript/stages/30-tests/steps/$shard.yaml")"
done

echo ""
echo "================================"
echo -e "Tests passed: ${GREEN}${TESTS_PASSED}${NC}"
if [[ $TESTS_FAILED -gt 0 ]]; then
  echo -e "Tests failed: ${RED}${TESTS_FAILED}${NC}"
  exit 1
fi
echo "All Azure DevOps report artifact tests passed!"
