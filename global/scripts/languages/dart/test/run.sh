#!/usr/bin/env sh
set -e

# Test + coverage runner for the `30-tests` stage, for both toolchains.
#
# Produces the same three artefacts every other language runner in this
# repository produces, so the platform templates publish them identically,
# plus a Markdown rendering of the coverage for the one platform that has no
# native widget for it:
#
#   build/reports/junit.xml       -- JUnit XML (Tests tab on all three platforms)
#   build/reports/cobertura.xml   -- Cobertura (Azure DevOps + GitLab coverage)
#   build/reports/lcov.info       -- raw LCOV (SonarQube reads this one directly)
#   build/reports/coverage.md     -- Markdown summary (the GitHub pull-request
#                                    comment and job summary; lcov-to-markdown.sh)
#   build/reports/test-results.json -- the package:test event stream with pub's
#                                    and flutter_tools' non-event lines removed
#                                    (the GitHub `Test Results` check reads it;
#                                    filter-test-events.sh)
#
# The three converters beside this script are POSIX sh and awk, like the rest
# of the runner, so the job needs no toolchain beyond the SDK.
#
# `coverage/lcov.info` is left in place as well, because that is the path
# SonarQube's `sonar.dart.lcov.reportPaths` and the community `sonar-flutter`
# plugin's `sonar.flutter.coverage.reportPath` both default to.
#
# Neither toolchain can emit JUnit on its own -- `dart test` and `flutter test`
# both offer a machine-readable JSON event stream and nothing else -- so
# `package:junitreport`'s `tojunit` converts the stream. It is the only
# maintained converter for this format, it is published on pub.dev, and it
# installs with the same `dart pub global activate` the rest of this family
# uses, so it costs no extra toolchain.
#
# The two CLIs spell the same flag differently: `dart test --reporter json` vs
# `flutter test --machine`. `flutter test` rejects `--reporter json` outright,
# which is why the invocation is branched rather than parameterised.

if [ -z "$SCRIPTS_DIR" ]; then
  SCRIPTS_DIR="$(echo "$(dirname "$(realpath "$0")")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi

. "$SCRIPTS_DIR/global/scripts/languages/dart/common.sh"

# Opt-in: several test files per process, and the suite split across jobs
# (split.sh). With neither asked for, nothing below but the one `flutter test`
# or `dart test` this runner has always run.
DART_TEST_FILES_PER_PROCESS="${DART_TEST_FILES_PER_PROCESS:-1}"
DART_TEST_SHARDS="${DART_TEST_SHARDS:-1}"
DART_TEST_SHARD="${DART_TEST_SHARD:-}"
DART_TEST_SPLIT=''
if [ "$DART_TEST_FILES_PER_PROCESS/$DART_TEST_SHARDS/$DART_TEST_SHARD" != '1/1/' ]; then
  DART_TEST_SPLIT='true'
  . "$SCRIPTS_DIR/global/scripts/languages/dart/test/split.sh"
  dart_split_validate || exit 1
fi

dart_prepare_reports "dart-test"
REPORT_ROOT="$(dart_report_root)"
mkdir -p "$REPORT_ROOT"

JUNIT_FILE="$REPORT_ROOT/junit.xml"
COBERTURA_FILE="$REPORT_ROOT/cobertura.xml"
MARKDOWN_FILE="$REPORT_ROOT/coverage.md"
TEST_RESULTS_FILE="$REPORT_ROOT/test-results.json"
LCOV_FILE="coverage/lcov.info"
EVENTS_FILE="$DART_TOOL_REPORT_PATH/test-events.json"

dart_ensure_sdk

if [ -n "$DART_TEST_SPLIT" ] && [ "$DART_TOOLCHAIN" != 'flutter' ]; then
  dart_split_error "test_shards and test_files_per_process are for Flutter projects: \`dart test\` already runs every file in one process"
  exit 1
fi

TEST_DIR="${DART_TEST_DIR:-test}"

# A repository with no test directory is a real situation (a freshly generated
# plugin, an example app, a package whose suite lives elsewhere), and `dart
# test` / `flutter test` both fail outright on it. Emit an empty-but-valid JUnit
# and pass, matching the opt-in contract the Terraform test tiers already
# establish -- but make it loud, and let a project that considers this a defect
# flip it with DART_REQUIRE_TESTS=true.
if [ ! -d "$TEST_DIR" ]; then
  if dart_is_truthy "${DART_REQUIRE_TESTS:-false}"; then
    echo "ERROR: no '$TEST_DIR' directory found and DART_REQUIRE_TESTS is set." >&2
    exit 1
  fi
  echo "WARNING: no '$TEST_DIR' directory found; nothing to run." >&2
  echo "         Set DART_REQUIRE_TESTS=true to make this a failure." >&2
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<testsuites name="dart-test"/>\n' > "$JUNIT_FILE"
  exit 0
fi

if [ "$DART_TEST_SHARD" != 'merged' ]; then
  dart_pub_get
fi
# A shard hands its events over; the reports are written where they are joined.
case "$DART_TEST_SHARD" in
  '' | merged) dart_global_activate junitreport tojunit ;;
  *) ;;
esac

echo ""
echo "=========================================="
echo "RUNNING TESTS ($DART_TOOLCHAIN)"
echo "=========================================="

TEST_EXIT=0
if [ "$DART_TEST_SHARD" = 'merged' ]; then
  dart_is_dry_run || dart_split_merge "$EVENTS_FILE" "$REPORT_ROOT" || TEST_EXIT=$?
elif [ -n "$DART_TEST_SPLIT" ]; then
  dart_split_tests "$EVENTS_FILE" || TEST_EXIT=$?
  if [ -n "$DART_TEST_SHARD" ] && ! dart_is_dry_run; then
    dart_split_hand_off "$TEST_EXIT" "$REPORT_ROOT" || TEST_EXIT=1
    exit "$TEST_EXIT"
  fi
elif [ "$DART_TOOLCHAIN" = "flutter" ]; then
  # `--machine` and `--coverage` compose: the JSON event stream goes to stdout
  # while the tracefile is written to `coverage/lcov.info`.
  # shellcheck disable=SC2086
  if dart_is_dry_run; then
    dart_run flutter test --machine --coverage $DART_TEST_ARGS
  else
    dart_run flutter test --machine --coverage $DART_TEST_ARGS > "$EVENTS_FILE" || TEST_EXIT=$?
  fi
else
  dart_global_activate coverage format_coverage
  # shellcheck disable=SC2086
  if dart_is_dry_run; then
    dart_run dart test --reporter json --coverage=coverage $DART_TEST_ARGS
  else
    dart_run dart test --reporter json --coverage=coverage $DART_TEST_ARGS > "$EVENTS_FILE" || TEST_EXIT=$?
  fi

  # `dart test --coverage=<dir>` drops raw VM coverage JSON, not LCOV; only
  # `flutter test --coverage` produces the tracefile directly. Report on the
  # directories that actually exist so a CLI package (sources in `bin/`) is not
  # reported as 0% because only `lib/` was considered.
  REPORT_ON=""
  for candidate in ${DART_COVERAGE_REPORT_ON:-lib bin}; do
    [ -d "$candidate" ] && REPORT_ON="$REPORT_ON --report-on=$candidate"
  done
  [ -n "$REPORT_ON" ] || REPORT_ON="--report-on=lib"

  if ! dart_is_dry_run && [ -d coverage ]; then
    # shellcheck disable=SC2086
    format_coverage --lcov --in=coverage --out="$LCOV_FILE" --check-ignore $REPORT_ON \
      || echo "WARNING: could not format coverage data; continuing without a tracefile." >&2
  else
    # shellcheck disable=SC2086
    dart_run format_coverage --lcov --in=coverage --out="$LCOV_FILE" --check-ignore $REPORT_ON
  fi
fi

if dart_is_dry_run; then
  echo "DRY RUN: no tests were executed and no reports were written."
  exit 0
fi

echo ""
echo "=========================================="
echo "GENERATING REPORTS"
echo "=========================================="

# Reports are generated even when the suite failed -- a red build is exactly
# when someone needs to see which test failed and what the coverage was.
if [ -s "$EVENTS_FILE" ]; then
  tojunit --input "$EVENTS_FILE" --output "$JUNIT_FILE" \
    || echo "WARNING: 'tojunit' could not convert the test event stream." >&2
  # The same stream with pub's progress lines and flutter_tools' array-shaped
  # events removed, for the GitHub `Test Results` check, whose Dart parser fails
  # the whole report on the first line it cannot parse. `tojunit` above keeps
  # reading the raw stream it has always read. A report, never a gate.
  "$SCRIPTS_DIR/global/scripts/languages/dart/test/filter-test-events.sh" \
    "$EVENTS_FILE" "$TEST_RESULTS_FILE" \
    || echo "WARNING: could not filter the test event stream; continuing without it." >&2
fi

if [ ! -s "$JUNIT_FILE" ]; then
  echo "WARNING: no JUnit report was produced; writing an empty one." >&2
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<testsuites name="dart-test"/>\n' > "$JUNIT_FILE"
fi

COVERAGE_EXIT=0
if [ -s "$LCOV_FILE" ]; then
  cp "$LCOV_FILE" "$REPORT_ROOT/lcov.info"
  "$SCRIPTS_DIR/global/scripts/languages/dart/test/lcov-to-cobertura.sh" \
    "$LCOV_FILE" "$COBERTURA_FILE" "." || COVERAGE_EXIT=$?
  # The same tracefile, the same exclusions and the same floor rendered as the
  # Markdown the GitHub workflow posts on a pull request and writes to the job
  # summary -- from THIS parse rather than from a third-party action reading the
  # raw LCOV, so the comment cannot disagree with the gate above it. A report,
  # never a gate: the converter already holds the verdict, and a summary that
  # could not be written must not turn a green suite red.
  "$SCRIPTS_DIR/global/scripts/languages/dart/test/lcov-to-markdown.sh" \
    "$LCOV_FILE" "$MARKDOWN_FILE" \
    || echo "WARNING: could not render the coverage summary; continuing without it." >&2
else
  echo "WARNING: no coverage tracefile at '$LCOV_FILE'; skipping the Cobertura report." >&2
fi

echo ""
echo "JUnit:     $JUNIT_FILE"
[ -f "$COBERTURA_FILE" ] && echo "Cobertura: $COBERTURA_FILE"
[ -f "$REPORT_ROOT/lcov.info" ] && echo "LCOV:      $REPORT_ROOT/lcov.info"
[ -f "$MARKDOWN_FILE" ] && echo "Summary:   $MARKDOWN_FILE"
[ -f "$TEST_RESULTS_FILE" ] && echo "Events:    $TEST_RESULTS_FILE"

# The suite's own verdict wins over the coverage gate's: a failing test is the
# more important thing to report, and reporting the coverage shortfall instead
# would send someone chasing the wrong problem.
if [ "$TEST_EXIT" -ne 0 ]; then
  exit "$TEST_EXIT"
fi
exit "$COVERAGE_EXIT"
