#!/usr/bin/env bash
set -euo pipefail

# The jobs that run a project's tests, or compile it for CodeQL, hold a token that can only read. They
# hand what is to be published to `management > report:results`, which holds the caller's rights and runs
# no code of the project. This suite runs the hand-over script and reads the two actions.

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HAND_OVER="$SCRIPTS_DIR/global/scripts/shared/hand-over-results.sh"
HAND_OVER_ACTION="$SCRIPTS_DIR/github/global/stages/30-tests/hand-over/action.yaml"
PUBLISH_ACTION="$SCRIPTS_DIR/github/global/stages/35-management/publish-results/action.yaml"

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'
PASSED=0
FAILED=0

assert_equals() { # assert_equals <description> <expected> <actual>
  local description="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo -e "${GREEN}  PASS: $description${NC}"
    PASSED=$((PASSED + 1))
  else
    echo -e "${RED}  FAIL: $description${NC}"
    printf '         expected: %q\n         actual:   %q\n' "$expected" "$actual"
    FAILED=$((FAILED + 1))
  fi
}

WORK_DIR="$(mktemp -d)" || exit 1
trap 'rm -rf "$WORK_DIR"' EXIT
# A path with characters that mean something to sed.
PROJECT="$WORK_DIR/a.b [c]/project"
OUT="$WORK_DIR/out"
mkdir -p "$PROJECT/web/coverage" "$PROJECT/reports/deep"

# hand_over [NAME=value ...]: runs the script in the project and leaves its status in RC.
hand_over() {
  rm -rf "$OUT"
  RC=0
  (cd "$PROJECT" && env GITHUB_WORKSPACE="$PROJECT" "$@" "$HAND_OVER" "$OUT") > "$WORK_DIR/log" 2>&1 || RC=$?
}
handed() { (cd "$OUT" && find . -type f | sort | paste -sd ' ' -); }

echo "1. What is handed over"
printf '<testsuite><testcase file="%s/web/a.test.ts"><system-out><![CDATA[prints\n<failure> and <error>]]></system-out></testcase></testsuite>\n' \
  "$PROJECT" > "$PROJECT/web/junit.xml"
printf '{"total":{},"%s/web/a.ts":{}}\n' "$PROJECT" > "$PROJECT/web/coverage/coverage-summary.json"
cp "$PROJECT/web/coverage/coverage-summary.json" "$PROJECT/web/coverage/coverage-final.json"
hand_over TEST_RESULTS=web/junit.xml REPORTER=java-junit COVERAGE_SUMMARY=web/coverage/coverage-summary.json \
  COVERAGE_FINAL=web/coverage/coverage-final.json COVERAGE_MARKDOWN=missing.md
assert_equals "the report, its format and the coverage" \
  "0 ./coverage-final.json ./coverage-summary.json ./reporter ./tests/1-junit.xml" "$RC $(handed)"
assert_equals "the path of this machine's workspace is taken out" '{"total":{},"web/a.ts":{}}' \
  "$(cat "$OUT/coverage-summary.json")"
assert_equals "in the test report too" "1" "$(grep -c 'file="web/a.test.ts"' "$OUT/tests/1-junit.xml")"
assert_equals "the format is the one that was named" "java-junit" "$(cat "$OUT/reporter")"

hand_over TEST_RESULTS=web/junit.xml REPORTER=java-junit COVERAGE_SUMMARY=web/coverage/coverage-summary.json
assert_equals "a coverage summary without its other half is left out" "0 ./reporter ./tests/1-junit.xml" \
  "$RC $(handed)"

hand_over REPORTER=java-junit TEST_RESULTS='nothing/*.xml'
assert_equals "a run that wrote no report hands nothing over and passes" "0 " "$RC $(handed)"

echo "2. A failed test"
printf '<testsuite><testcase/></testsuite>\n' > "$PROJECT/reports/a.xml"
printf '<testsuite><testcase><failure message="x"/></testcase></testsuite>\n' > "$PROJECT/reports/deep/b.xml"
hand_over TEST_RESULTS='reports/**/*.xml' REPORTER=java-junit
assert_equals "fails the job whatever the build tool said, and is handed over all the same" \
  "1 ./reporter ./tests/1-a.xml ./tests/2-b.xml" "$RC $(handed)"
{ printf '<testsuite><testcase><failure\nmessage="x"/></testcase>\n'; awk 'BEGIN { for (i = 0; i < 200000; i++) print "<testcase name=\"passes\"/>" }'; printf '</testsuite>\n'; } \
  > "$PROJECT/reports/deep/b.xml"
hand_over TEST_RESULTS='reports/**/*.xml' REPORTER=java-junit
assert_equals "also when it is the first of a long report" "1" "$RC"
printf '<testsuite><testcase><error>x</error></testcase></testsuite>\n' > "$PROJECT/reports/deep/b.xml"
hand_over TEST_RESULTS='reports/**/*.xml' REPORTER=java-junit
assert_equals "so does a test that could not run" "1" "$RC"
printf '{"type":"error","text":"<failure>"}\n' > "$PROJECT/reports/events.json"
hand_over TEST_RESULTS='reports/events.json' REPORTER=dart-json COVERAGE_MARKDOWN=reports/a.xml
assert_equals "a report in another format is not judged here" "0 ./coverage.md ./reporter ./tests/1-events.json" \
  "$RC $(handed)"

echo "3. The publishing action"
assert_equals "the results are kept also when the tests failed" "always()" \
  "$(yq -r '.runs.steps[] | select(.uses // "" | test("^actions/upload-artifact@")) | .if' "$HAND_OVER_ACTION")"
assert_equals "it runs one script, and only reads with it" "Read what was handed over" \
  "$(yq -r '.runs.steps[] | select(has("run")) | .name' "$PUBLISH_ACTION")"
assert_equals "every action in it is one of these" \
  "actions/checkout actions/download-artifact actions/download-artifact davelosert/vitest-coverage-report-action dorny/test-reporter github/codeql-action/upload-sarif marocchino/sticky-pull-request-comment" \
  "$(yq -r '.runs.steps[] | select(has("uses")) | .uses' "$PUBLISH_ACTION" | sed 's/@.*//' | sort | paste -sd ' ' -)"
assert_equals "the checkout keeps no token" "false" \
  "$(yq -r '.runs.steps[0].with."persist-credentials"' "$PUBLISH_ACTION")"
assert_equals "nothing it cannot publish fails it" "" \
  "$(yq -r '.runs.steps[1:][] | select(has("uses") and ."continue-on-error" != true) | .name' "$PUBLISH_ACTION")"

# The script of its one `run:` step, on files a job with the project's code wrote.
yq -r '.runs.steps[] | select(has("run")) | .run' "$PUBLISH_ACTION" > "$WORK_DIR/read.sh"
read_results() { # read_results <content of `reporter`>
  rm -rf "$WORK_DIR/job" && mkdir -p "$WORK_DIR/job/.publish-results/tests"
  printf '%b' "$1" > "$WORK_DIR/job/.publish-results/tests/reporter"
  (cd "$WORK_DIR/job" && env GITHUB_OUTPUT="$WORK_DIR/job/output" GITHUB_REPOSITORY=example/app \
    GITHUB_ACTION_PATH="$(dirname "$PUBLISH_ACTION")" \
    GITHUB_WORKFLOW_REF='example/app/.github/workflows/ci.yaml@refs/heads/main' bash -e "$WORK_DIR/read.sh")
  paste -sd ' ' - < "$WORK_DIR/job/output"
}
KEY='analysis_key=.github/workflows/ci.yaml:security-sast_codeql'
assert_equals "it reads the format, and names the job that analysed" "reporter=dart-json $KEY" "$(read_results 'dart-json\n')"
assert_equals "a format it does not know is not passed on" "$KEY" "$(read_results 'java-junit\nx=y\n')"

echo "4. Every workflow that hands something over has the job that publishes it"
for workflow in "$SCRIPTS_DIR"/.github/workflows/*.yaml; do
  grep -qE '/(hand-over|20-security/codeql)(@|.$)' "$workflow" || continue
  assert_equals "$(basename "$workflow")" "1" "$(grep -cE '/35-management/publish-results(@|.$)' "$workflow")"
done

echo ""
echo -e "Passed: ${GREEN}${PASSED}${NC}, failed: ${RED}${FAILED}${NC}"
[[ $FAILED -eq 0 ]]
