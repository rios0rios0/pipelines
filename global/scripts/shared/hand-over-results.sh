#!/usr/bin/env bash
# Collects what a test job wants published, for a later job that holds the right to publish it.
#
# A test job runs the code of the project and of every package it installs, so its token can only read.
# The checks and the comments are written by `management > report:results`, which runs no project code.
# It can run on another machine, so the path of this one's workspace is taken out of every file: the
# publishing actions then read each path as one inside the repository.
#
# Usage: hand-over-results.sh <folder>
#
#   TEST_RESULTS       glob of the test reports
#   REPORTER           their format: java-junit, dart-json or flutter-json
#   COVERAGE_SUMMARY   coverage-summary.json, published only together with COVERAGE_FINAL
#   COVERAGE_FINAL     coverage-final.json
#   COVERAGE_MARKDOWN  a coverage table that is ready to post
#
# Every one is optional, and so is every file. A `java-junit` report with a failed test fails the job,
# as it did when the job published it: some build tools can be told to exit 0 on a failed test.
set -euo pipefail

folder="$1"
mkdir -p "$folder/tests"

escaped_workspace="$(printf '%s' "${GITHUB_WORKSPACE:-$PWD}" | sed 's/[][\\.*^$|]/\\&/g')"
copy() { # copy <file> <name in the folder>
  local source_file="$1" copied_name="$2"
  sed "s|$escaped_workspace/||g" "$source_file" > "$folder/$copied_name"
}

failed=''
number=0
# Unquoted on purpose: TEST_RESULTS is a glob. `globstar` gives `**` the meaning it has in a workflow.
shopt -s globstar nullglob
IFS=$'\n'
# shellcheck disable=SC2206
reports=(${TEST_RESULTS:-})
for report in "${reports[@]}"; do
  [[ -f "$report" ]] || continue
  number=$((number + 1))
  copy "$report" "tests/$number-$(basename "$report")"
  # What a test printed is in CDATA, and may look like anything.
  if [[ "${REPORTER:-}" = 'java-junit' ]] \
    && awk 'BEGIN { RS = "]]>" } { sub(/<!\[CDATA\[.*/, "") } /<(failure|error)([ \t\n\/>]|$)/ { found = 1 } END { exit !found }' "$report"; then
    failed="$report"
  fi
done
[[ "$number" -eq 0 ]] || printf '%s\n' "${REPORTER:-}" > "$folder/reporter"

if [[ -f "${COVERAGE_SUMMARY:-}" ]] && [[ -f "${COVERAGE_FINAL:-}" ]]; then
  copy "$COVERAGE_SUMMARY" 'coverage-summary.json'
  copy "$COVERAGE_FINAL" 'coverage-final.json'
fi
[[ ! -f "${COVERAGE_MARKDOWN:-}" ]] || copy "$COVERAGE_MARKDOWN" 'coverage.md'

echo "Handed over $number test report(s)."
if [[ -n "$failed" ]]; then
  echo "::error::$failed holds a failed test"
  exit 1
fi
