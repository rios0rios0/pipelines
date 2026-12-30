#!/usr/bin/env bash
# The assertion helpers take their condition as a STRING and `eval` it, so
# ShellCheck cannot see that CMD / COV_OUT / MK_OUT / PY_OUT are read, and reports
# them as unused. They are not. A file-wide directive is only honoured before the
# first command, which is why it sits here rather than beside each assignment.
# shellcheck disable=SC2034
set -e

# Validation for the Dart / Flutter pipeline: the scripts under
# `global/scripts/languages/dart/`, the Dart Semgrep ruleset, and the templates
# on all three platforms.
#
# Six classes of assertion, each pinning something that would otherwise fail
# silently or late:
#
#   1. STRUCTURAL -- every stage is wired on GitHub Actions, GitLab CI and Azure
#      DevOps, and every template points at a script that exists. A stage added
#      to one platform and forgotten on the other two is the most likely
#      regression in this repository, and nothing else in CI would catch it:
#      each file is valid YAML on its own.
#
#   2. TOOLCHAIN DISPATCH -- the same script must drive `flutter` on a Flutter
#      project and `dart` on a pure Dart one, chosen from `pubspec.yaml`. Getting
#      this backwards produces failures deep inside the widget-test bindings that
#      name nothing useful, so it is asserted on the argv each script builds.
#
#   3. TOOL-GAP -- CodeQL has no Dart extractor and the Semgrep Registry
#      publishes no Dart rules. Both gaps are handled by deliberate ABSENCES and
#      SUBSTITUTIONS, which are exactly the kind of decision a later "let's make
#      this consistent with the other languages" edit silently undoes. These
#      cases fail if a `codeql` job reappears in a Dart template, or if the
#      shipped Dart Semgrep ruleset goes missing.
#
#   4. REPORT CONVERSION -- Dart emits coverage as LCOV and its analyzer output
#      as a pipe-delimited line format; two of the three platforms can read
#      neither. The converters are exercised against fixtures covering the cases
#      a naive implementation gets wrong (escaped pipes, repeated `SF:` records),
#      and against reports recorded from the Python converters they replaced,
#      byte for byte, so that a consumer reading one sees no change.
#
#   5. SECURITY -- no credential may reach a recorded command line. Every report
#      directory here is published as a job artifact on all three platforms, so a
#      token on argv would be both visible in `ps` on a self-hosted runner AND
#      persisted into a downloadable artifact. Each case feeds a distinctive
#      sentinel and greps the whole report tree for it. This assertion must never
#      be relaxed.
#
#   6. THE PINNED SDK -- a `FLUTTER_VERSION` that names an exact version must be
#      the Flutter every later step runs, on a machine that already has another
#      one, without changing any SDK another job may be running. A runner that
#      quietly kept its own Flutter builds with it and stays green, which is how
#      a pool of self-hosted runners came to build one commit with different
#      Flutters.
#
# The whole suite runs OFFLINE with no Dart SDK, no Flutter SDK and no network:
# the run scripts are driven under `DART_DRY_RUN=true`, which resolves and
# records every command without installing or executing anything. Section 13
# installs SDKs for real, from fixture archives a stub `curl` serves from disk.
# Semgrep assertions that need the binary are skipped when it is absent (the
# repository's CI job does not install it), but the ruleset's presence and YAML
# validity are always checked.

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export SCRIPTS_DIR

DART_DIR="$SCRIPTS_DIR/global/scripts/languages/dart"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
NC='\033[0m'

TESTS_PASSED=0
TESTS_FAILED=0
TESTS_SKIPPED=0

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

assert_equals() {
  local description="$1"
  local expected="$2"
  local actual="$3"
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

skip() {
  echo -e "${YELLOW}  SKIP: $1${NC}"
  TESTS_SKIPPED=$((TESTS_SKIPPED + 1))
}

WORK_DIR="$(mktemp -d)" || exit 1
cleanup() { rm -rf "$WORK_DIR"; }
trap cleanup EXIT

# The templates are YAML and the reports XML, and neither is read with a grep:
# a small Go program (internal/testsuites/dartpipeline) prints a YAML document
# as JSON for jq to query, and checks a report's XML strictly -- matching tags,
# escaped `&` and `<`, one root -- the way the platforms that publish it would.
# Built once per run, into this run's own directory.
command -v jq > /dev/null 2>&1 || { echo "jq is required to run this suite" >&2; exit 1; }
DP="$WORK_DIR/dartpipeline"
go build -C "$SCRIPTS_DIR" -o "$DP" ./internal/testsuites/dartpipeline \
  || { echo "could not build internal/testsuites/dartpipeline; cannot run this suite" >&2; exit 1; }

# yaml_query <file> <jq program> [jq options...]
#
# Ask a question of a YAML document; the answer is printed raw.
yaml_query() {
  local file="$1"
  local program="$2"
  shift 2
  "$DP" yaml "$file" | jq -r "$@" "$program"
}

# The scripts under test run in an environment of their own, never the
# developer's, so that every machine reaches the verdict CI reaches:
#
#   - a HOME and a PUB_CACHE inside this run's directory, and no pub cache's
#     `bin` on PATH. `dart_global_activate` skips a package whose launcher is
#     already found, so on a machine with `junitreport`, `coverage` or
#     `dart_code_linter` activated the scripts recorded a different command
#     journal than on CI, and the journal assertions below failed for a reason
#     that has nothing to do with the scripts;
#   - no global or system git configuration: the coverage renderer's `git diff`
#     reads it, and a `core.quotePath = false` there changes what it lists;
#   - none of the developer's own DART_*, FLUTTER_* or PUB_* settings, PREFIX or
#     REPORT_PATH, each of which changes what a script does -- so they are
#     dropped from this suite's environment before anything runs;
#   - neither `GITHUB_PATH` nor `TF_BUILD`: `dart_publish_sdk_path` hands the SDK
#     to later CI steps through them, and under GitHub Actions the first is the
#     file THIS suite's own job reads its PATH from.
for variable in $(compgen -e); do
  case "$variable" in
    DART_* | FLUTTER_* | PUB_* | PREFIX | REPORT_PATH | GITHUB_PATH | TF_BUILD) unset "$variable" ;;
  esac
done
HERMETIC_HOME="$WORK_DIR/home"
mkdir -p "$HERMETIC_HOME"

# hermetic_path <PATH value>
#
# The PATH without a pub cache's `bin`: neither the one under the developer's
# own HOME nor any other directory that sits beside a pub cache's
# `global_packages`, wherever PUB_CACHE pointed.
hermetic_path() {
  local entry
  local kept=""
  local -a entries
  IFS=: read -r -a entries <<< "$1"
  for entry in "${entries[@]}"; do
    if [[ -z "$entry" || "${entry%/}" == "$HOME/.pub-cache/bin" || -d "${entry%/}/../global_packages" ]]; then
      continue
    fi
    kept="${kept:+$kept:}$entry"
  done
  printf '%s' "$kept"
}
HERMETIC_PATH="$(hermetic_path "$PATH")"

# hermetic <command...>
#
# Run a command in that environment. Assignments written before the call still
# reach the command.
hermetic() {
  env HOME="$HERMETIC_HOME" PUB_CACHE="$HERMETIC_HOME/.pub-cache" PATH="$HERMETIC_PATH" \
    XDG_CONFIG_HOME="$HERMETIC_HOME/.config" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null "$@"
}

# make_project <dir> <flutter|dart>
#
# Build a minimal but realistic package. The Flutter variant declares
# `flutter:\n    sdk: flutter` under `dependencies`, which is the marker the
# toolchain detection actually keys on.
make_project() {
  local dir="$WORK_DIR/$1"
  local kind="$2"
  rm -rf "${dir:?}"
  mkdir -p "$dir/lib" "$dir/test" "$dir/bin"

  if [[ "$kind" == "flutter" ]]; then
    cat > "$dir/pubspec.yaml" <<'EOF'
name: sample_app
description: A sample Flutter application.
version: 1.4.2+7
environment:
  sdk: '>=3.5.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  http: ^1.2.0
dev_dependencies:
  flutter_test:
    sdk: flutter
EOF
  else
    cat > "$dir/pubspec.yaml" <<'EOF'
name: sample_cli
description: A sample Dart command-line application.
version: 2.0.1
environment:
  sdk: '>=3.5.0 <4.0.0'
dependencies:
  args: ^2.4.0
dev_dependencies:
  test: ^1.24.0
EOF
  fi

  printf 'void main() {}\n' > "$dir/lib/${1}.dart"
  printf 'void main() {}\n' > "$dir/test/sample_test.dart"
  printf 'void main() {}\n' > "$dir/bin/sample_cli.dart"
  : > "$dir/pubspec.lock"
  : > "$dir/analysis_options.yaml"
  printf '%s' "$dir"
}

# run_dart <project-dir> <script> [env assignments...]
#
# Drive one runner in dry-run mode, in the hermetic environment, and expose:
#   STATUS -- the exit code
#   CMD    -- the recorded command journal, newline-joined
run_dart() {
  local project="$1"
  local script="$2"
  shift 2

  STATUS=0
  (
    cd "$project" || exit 1
    hermetic DART_DRY_RUN=true SCRIPTS_DIR="$SCRIPTS_DIR" "$@" \
      sh "$DART_DIR/$script/run.sh" > "$WORK_DIR/last.log" 2>&1
  ) || STATUS=$?

  CMD="$(cat "$project"/build/reports/*/command.txt 2>/dev/null || true)"
}

assert_no_leak() {
  local description="$1"
  local project="$2"
  local sentinel="$3"
  if grep -rqF "$sentinel" "$project/build/reports" 2>/dev/null; then
    echo -e "${RED}  FAIL: $description (sentinel found in the published report tree)${NC}"
    grep -rlF "$sentinel" "$project/build/reports" 2>/dev/null | sed 's/^/        /'
    TESTS_FAILED=$((TESTS_FAILED + 1))
  else
    echo -e "${GREEN}  PASS: $description${NC}"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  fi
}

echo "=========================================="
echo "Dart / Flutter pipeline validation"
echo "=========================================="

# ---------------------------------------------------------------------------
echo ""
echo "--- 1. Scripts exist, are executable, and declare POSIX sh ---"
# ---------------------------------------------------------------------------

for script in setup format analyze test unused sca build publish; do
  assert_true "$script/run.sh exists" "[[ -f '$DART_DIR/$script/run.sh' ]]"
  assert_true "$script/run.sh is executable" "[[ -x '$DART_DIR/$script/run.sh' ]]"
  assert_true "$script/run.sh declares '#!/usr/bin/env sh'" \
    "head -1 '$DART_DIR/$script/run.sh' | grep -q '^#!/usr/bin/env sh$'"
done

# `common.sh` is sourced, never executed -- the same contract the deploy family
# follows. An executable bit on it invites someone to run it, which does nothing.
assert_true "common.sh exists" "[[ -f '$DART_DIR/common.sh' ]]"
assert_true "common.sh is NOT executable (it is sourced, never run)" \
  "[[ ! -x '$DART_DIR/common.sh' ]]"
assert_true "common.sh is not named run.sh (so the CI permission check skips it)" \
  "[[ ! -f '$DART_DIR/common.sh/run.sh' ]]"

# The report converters are executables in their own right -- the tests below
# and the runners call them by path -- and the awk programs they load are not:
# they are read with `awk -f`, beside `common.awk`, and running one does nothing.
for helper in analyze/analyze-report.sh test/lcov-to-cobertura.sh test/lcov-to-markdown.sh \
              test/filter-test-events.sh; do
  assert_true "$helper exists" "[[ -f '$DART_DIR/$helper' ]]"
  assert_true "$helper is executable" "[[ -x '$DART_DIR/$helper' ]]"
  assert_true "$helper declares '#!/usr/bin/env sh'" \
    "head -1 '$DART_DIR/$helper' | grep -q '^#!/usr/bin/env sh$'"
  assert_true "$helper parses as sh" "sh -n '$DART_DIR/$helper'"
done
for program in common.awk test/lcov.awk test/lcov-to-cobertura.awk test/lcov-to-markdown.awk \
               test/filter-test-events.awk analyze/analyze-report.awk; do
  assert_true "$program exists" "[[ -f '$DART_DIR/$program' ]]"
  assert_true "$program is NOT executable (it is loaded with awk -f, never run)" \
    "[[ ! -x '$DART_DIR/$program' ]]"
done

# A Dart job installs no Python, so nothing in the family may need it again.
assert_equals "no Python helper is left in the Dart scripts" \
  "" "$(find "$DART_DIR" -name '*.py' | sort | tr '\n' ' ')"
# `__pycache__` is skipped: a checkout that ran the old suite keeps the bytecode the Python helpers
# compiled to, ignored by git and naming `python3` inside, though no Dart script runs it.
assert_true "no Dart script runs python3" "! grep -rq --exclude-dir=__pycache__ 'python3' '$DART_DIR'"
assert_true "the GitLab Dart job installs no python3" \
  "! grep -A2 'apt-get install' '$SCRIPTS_DIR/gitlab/dart/abstracts/dart.yaml' | grep -q 'python3'"

# ---------------------------------------------------------------------------
echo ""
echo "--- 2. Toolchain dispatch: Flutter project ---"
# ---------------------------------------------------------------------------

FLUTTER_PROJECT="$(make_project flutterapp flutter)"

run_dart "$FLUTTER_PROJECT" analyze
assert_true "flutter: dependencies are resolved with 'flutter pub get'" \
  "grep -qx 'flutter pub get' <<< \"\$CMD\""
# `flutter analyze` has no `--format` option (flutter/flutter#95090), so the
# machine-readable path must go through the SDK's bundled `dart`.
assert_true "flutter: analysis runs 'dart analyze --format=machine', not 'flutter analyze'" \
  "grep -qx 'dart analyze --format=machine .' <<< \"\$CMD\""
assert_true "flutter: 'flutter analyze' is never invoked" \
  "! grep -q 'flutter analyze' <<< \"\$CMD\""

run_dart "$FLUTTER_PROJECT" test
assert_true "flutter: tests run 'flutter test --machine --coverage'" \
  "grep -qx 'flutter test --machine --coverage' <<< \"\$CMD\""
assert_true "flutter: the JUnit converter is installed" \
  "grep -qx 'dart pub global activate junitreport' <<< \"\$CMD\""
# `flutter test --coverage` writes `coverage/lcov.info` itself; running
# format_coverage over it would be a no-op at best.
assert_true "flutter: format_coverage is NOT run (flutter emits LCOV directly)" \
  "! grep -q 'format_coverage' <<< \"\$CMD\""

# The isolation the journal assertions depend on, asserted rather than assumed.
# A developer's pub cache -- here a stand-in with the three launchers this
# family activates -- may sit on the PATH this suite was started with and in
# PUB_CACHE; neither may reach a script. And the assertion above has to notice
# when one does: with the launcher visible, the activation goes unrecorded.
DEV_PUB="$WORK_DIR/developer/.pub-cache"
mkdir -p "$DEV_PUB/bin" "$DEV_PUB/global_packages"
for launcher in tojunit format_coverage metrics; do
  printf '#!/bin/sh\nexit 0\n' > "$DEV_PUB/bin/$launcher"
  chmod +x "$DEV_PUB/bin/$launcher"
done
assert_equals "hermetic: a pub cache's bin is kept off the scripts' PATH" \
  "/usr/bin:/bin" "$(hermetic_path "$DEV_PUB/bin:/usr/bin:$HOME/.pub-cache/bin:/bin")"
STATUS=0
(
  cd "$FLUTTER_PROJECT" || exit 1
  # This suite, as if started by a developer with that pub cache in use.
  PATH="$DEV_PUB/bin:$PATH"
  export PUB_CACHE="$DEV_PUB"
  HERMETIC_PATH="$(hermetic_path "$PATH")"
  hermetic DART_DRY_RUN=true SCRIPTS_DIR="$SCRIPTS_DIR" sh "$DART_DIR/test/run.sh" > "$WORK_DIR/hermetic.log" 2>&1
) || STATUS=$?
assert_true "hermetic: a developer's activated junitreport does not stop the activation being recorded" \
  "[[ $STATUS -eq 0 ]] && grep -qx 'dart pub global activate junitreport' '$FLUTTER_PROJECT/build/reports/dart-test/command.txt'"
STATUS=0
(
  cd "$FLUTTER_PROJECT" || exit 1
  env HOME="$HERMETIC_HOME" PUB_CACHE="$DEV_PUB" PATH="$HERMETIC_PATH" \
    DART_DRY_RUN=true SCRIPTS_DIR="$SCRIPTS_DIR" sh "$DART_DIR/test/run.sh" > "$WORK_DIR/hermetic.log" 2>&1
) || STATUS=$?
assert_true "hermetic: ...and the journal assertion fails when that launcher does reach a script" \
  "[[ $STATUS -eq 0 ]] && ! grep -q 'dart pub global activate junitreport' '$FLUTTER_PROJECT/build/reports/dart-test/command.txt'"

run_dart "$FLUTTER_PROJECT" build
assert_true "flutter: the default build target is an APK" \
  "grep -q 'flutter build apk --release' <<< \"\$CMD\""
assert_true "flutter: --build-name is derived from pubspec.yaml, without the build metadata" \
  "grep -q 'build-name=1.4.2' <<< \"\$CMD\""

# ---------------------------------------------------------------------------
echo ""
echo "--- 3. Toolchain dispatch: pure Dart project ---"
# ---------------------------------------------------------------------------

DART_PROJECT="$(make_project dartcli dart)"

run_dart "$DART_PROJECT" analyze
assert_true "dart: dependencies are resolved with 'dart pub get'" \
  "grep -qx 'dart pub get' <<< \"\$CMD\""
assert_true "dart: 'flutter' is never invoked on a non-Flutter package" \
  "! grep -q '^flutter ' <<< \"\$CMD\""

run_dart "$DART_PROJECT" test
# `dart test` spells the reporter flag differently from `flutter test`, and
# rejects the other one outright.
assert_true "dart: tests run 'dart test --reporter json'" \
  "grep -q 'dart test --reporter json --coverage=coverage' <<< \"\$CMD\""
assert_true "dart: raw VM coverage is converted to LCOV with format_coverage" \
  "grep -q 'format_coverage --lcov' <<< \"\$CMD\""
# A CLI package keeps its sources in bin/, so reporting only on lib/ would show
# it as 0% covered.
assert_true "dart: coverage reports on both lib/ and bin/ when both exist" \
  "grep -q -- '--report-on=lib' <<< \"\$CMD\" && grep -q -- '--report-on=bin' <<< \"\$CMD\""

run_dart "$DART_PROJECT" build
assert_true "dart: the default build target is a native executable" \
  "grep -q 'dart compile exe' <<< \"\$CMD\""
assert_true "dart: the entry point is the bin/ file named after the package" \
  "grep -q 'bin/sample_cli.dart' <<< \"\$CMD\""

# A library with no bin/ has nothing to build and must not fail for it.
LIB_PROJECT="$(make_project dartlib dart)"
rm -rf "${LIB_PROJECT:?}/bin"
run_dart "$LIB_PROJECT" build
assert_true "dart: a package with no bin/ exits cleanly instead of failing" "[[ $STATUS -eq 0 ]]"
assert_true "dart: a package with no bin/ builds nothing" \
  "! grep -q 'dart compile' <<< \"\$CMD\""

# EVERY `dart compile` target needs an entry point, and none of them fails
# usefully without one: an empty path makes the compiler complain about a file it
# was never given, and the snapshot targets derive their OUTPUT name from it too,
# so an empty value silently produces `build/.aot`. The guard originally lived in
# `exe` alone; these cases keep `js` and `aot-snapshot` from drifting back.
for target in exe js aot-snapshot; do
  STATUS=0
  (cd "$LIB_PROJECT" && hermetic DART_DRY_RUN=true SCRIPTS_DIR="$SCRIPTS_DIR" \
    sh "$DART_DIR/build/run.sh" "$target" > "$WORK_DIR/entry.$target.log" 2>&1) || STATUS=$?
  assert_true "build: the '$target' target fails when no entry point can be resolved" \
    "[[ $STATUS -eq 1 ]]"
  assert_true "build: the '$target' failure names the target it was building" \
    "grep -q \"no entry point found for the '$target' target\" '$WORK_DIR/entry.$target.log'"
done

# ---------------------------------------------------------------------------
echo ""
echo "--- 4. Explicit toolchain override ---"
# ---------------------------------------------------------------------------

run_dart "$DART_PROJECT" analyze DART_TOOLCHAIN=flutter
assert_true "DART_TOOLCHAIN=flutter overrides the pubspec detection" \
  "grep -qx 'flutter pub get' <<< \"\$CMD\""

run_dart "$FLUTTER_PROJECT" analyze DART_TOOLCHAIN=dart
assert_true "DART_TOOLCHAIN=dart overrides the pubspec detection" \
  "grep -qx 'dart pub get' <<< \"\$CMD\""

run_dart "$FLUTTER_PROJECT" analyze DART_TOOLCHAIN=auto
assert_true "DART_TOOLCHAIN=auto falls back to detection rather than being taken literally" \
  "grep -qx 'flutter pub get' <<< \"\$CMD\""

# ---------------------------------------------------------------------------
echo ""
echo "--- 5. Missing test directory is a skip, not a crash ---"
# ---------------------------------------------------------------------------

NOTESTS="$(make_project notests dart)"
rm -rf "${NOTESTS:?}/test"
STATUS=0
(cd "$NOTESTS" && hermetic SCRIPTS_DIR="$SCRIPTS_DIR" sh "$DART_DIR/test/run.sh" > "$WORK_DIR/notests.log" 2>&1) || STATUS=$?
assert_true "a package with no test/ directory passes rather than failing" "[[ $STATUS -eq 0 ]]"
assert_true "a package with no test/ directory still gets a valid JUnit report" \
  "'$DP' xml '$NOTESTS/build/reports/junit.xml'"
assert_true "the skip is reported loudly rather than silently" \
  "grep -q 'no .* directory found' '$WORK_DIR/notests.log'"

STATUS=0
(cd "$NOTESTS" && hermetic SCRIPTS_DIR="$SCRIPTS_DIR" DART_REQUIRE_TESTS=true sh "$DART_DIR/test/run.sh" > /dev/null 2>&1) || STATUS=$?
assert_true "DART_REQUIRE_TESTS=true turns the skip into a failure" "[[ $STATUS -eq 1 ]]"

# ---------------------------------------------------------------------------
echo ""
echo "--- 6. Credentials never reach a recorded command line ---"
# ---------------------------------------------------------------------------

PUB_PROJECT="$(make_project pubpkg dart)"
SENTINEL='fixture-pub-credential-placeholder'

STATUS=0
(cd "$PUB_PROJECT" && hermetic DART_DRY_RUN=true SCRIPTS_DIR="$SCRIPTS_DIR" \
  PUB_TOKEN="$SENTINEL" sh "$DART_DIR/publish/run.sh" > /dev/null 2>&1) || STATUS=$?
CMD="$(cat "$PUB_PROJECT"/build/reports/*/command.txt 2>/dev/null || true)"
assert_true "publish: the dry run validates the package" \
  "grep -q 'dart pub publish --dry-run' <<< \"\$CMD\""
assert_no_leak "publish: the pub token is never recorded" "$PUB_PROJECT" "$SENTINEL"

# The real publish path is the one that must pass the token's NAME, never its
# value. `--env-var PUB_TOKEN` is what makes that possible; a `--token` style
# flag would put the credential on argv and into the published artifact.
PUB2="$(make_project pubpkg2 dart)"
STATUS=0
(cd "$PUB2" && hermetic SCRIPTS_DIR="$SCRIPTS_DIR" PUB_TOKEN="$SENTINEL" DART_TOOLCHAIN=dart \
  sh -c 'set -e
    . "$SCRIPTS_DIR/global/scripts/languages/dart/common.sh"
    dart_prepare_reports "dart-publish"
    DART_DRY_RUN=true dart_run dart pub token add https://pub.dev --env-var PUB_TOKEN' \
  > /dev/null 2>&1) || STATUS=$?
CMD="$(cat "$PUB2"/build/reports/*/command.txt 2>/dev/null || true)"
assert_true "publish: authentication passes the variable NAME, not its value" \
  "grep -q -- '--env-var PUB_TOKEN' <<< \"\$CMD\""
assert_no_leak "publish: the token value never appears in the report tree" "$PUB2" "$SENTINEL"

# `publish_to: none` marks a package that must never be uploaded anywhere.
NOPUB="$(make_project nopub dart)"
printf 'publish_to: none\n' >> "$NOPUB/pubspec.yaml"
STATUS=0
(cd "$NOPUB" && hermetic SCRIPTS_DIR="$SCRIPTS_DIR" PUB_TOKEN="$SENTINEL" \
  sh "$DART_DIR/publish/run.sh" > "$WORK_DIR/nopub.log" 2>&1) || STATUS=$?
assert_true "publish: 'publish_to: none' short-circuits before any pub command" "[[ $STATUS -eq 0 ]]"
assert_true "publish: 'publish_to: none' is reported as a deliberate skip" \
  "grep -q 'not meant to be published' '$WORK_DIR/nopub.log'"

# ---------------------------------------------------------------------------
echo ""
echo "--- 7. LCOV to Cobertura conversion ---"
# ---------------------------------------------------------------------------

cat > "$WORK_DIR/lcov.info" <<'EOF'
SF:lib/main.dart
DA:1,1
DA:2,0
DA:3,5
BRDA:3,0,0,1
BRDA:3,0,1,-
end_of_record
SF:lib/src/util.dart
DA:10,2
DA:11,2
end_of_record
SF:lib/main.dart
DA:2,3
DA:4,0
end_of_record
EOF

COBERTURA="$DART_DIR/test/lcov-to-cobertura.sh"
COV_OUT="$("$COBERTURA" "$WORK_DIR/lcov.info" "$WORK_DIR/cobertura.xml" . 2>&1)"
assert_true "the Cobertura report is well-formed XML" \
  "'$DP' xml '$WORK_DIR/cobertura.xml'"
# A repeated `SF:` record for the same file is what a multi-entry-point suite
# produces. Replacing rather than merging would report only the last suite's
# hits -- here that would turn 5/6 into 1/2.
assert_true "repeated SF: records for one file are merged, not replaced" \
  "grep -q 'COVERAGE_PERCENT=83.33%' <<< \"\$COV_OUT\""
assert_true "the merged file has all four of its lines" \
  "grep -c '<line number=' '$WORK_DIR/cobertura.xml' | grep -qx '6'"
assert_true "a line covered by only the second record counts as covered" \
  "grep -q '<line number=\"2\" hits=\"3\"/>' '$WORK_DIR/cobertura.xml'"
# Azure DevOps works out its branch coverage from the lines alone.
assert_true "a line with branches says how many of them ran" \
  "grep -q '<line number=\"3\" hits=\"5\" branch=\"true\" condition-coverage=\"50% (1/2)\"/>' '$WORK_DIR/cobertura.xml'"
assert_true "branch coverage is recomputed from the BRDA rows" \
  "grep -q 'branches-covered=\"1\" branches-valid=\"2\"' '$WORK_DIR/cobertura.xml'"
# The `<package>` branch rate must be AGGREGATED, not hard-coded. A fixed `0.0`
# disagrees with the `<class>` rates inside that same package and with the
# document totals, so a consumer that aggregates per package reads fully
# branch-covered code as having none.
assert_true "the package-level branch rate is aggregated, not hard-coded to zero" \
  "! grep -q '<package [^>]*branch-rate=\"0\.0\"' '$WORK_DIR/cobertura.xml'"
assert_true "the package holding the branch data reports its real branch rate" \
  "grep -q '<package name=\"lib\" line-rate=\"0.7500\" branch-rate=\"0.5000\"' '$WORK_DIR/cobertura.xml'"
# The GitLab templates scrape this exact spelling with a `coverage:` regex.
assert_true "the coverage line matches the GitLab 'coverage:' regex" \
  "grep -qE 'COVERAGE_PERCENT=[0-9.]+%' <<< \"\$COV_OUT\""

STATUS=0
DART_COVERAGE_MINIMUM=90 "$COBERTURA" \
  "$WORK_DIR/lcov.info" "$WORK_DIR/c2.xml" . > /dev/null 2>&1 || STATUS=$?
assert_true "DART_COVERAGE_MINIMUM fails the job below the threshold" "[[ $STATUS -eq 1 ]]"

STATUS=0
DART_COVERAGE_MINIMUM=80 "$COBERTURA" \
  "$WORK_DIR/lcov.info" "$WORK_DIR/c3.xml" . > /dev/null 2>&1 || STATUS=$?
assert_true "DART_COVERAGE_MINIMUM passes at or above the threshold" "[[ $STATUS -eq 0 ]]"

# Generated Dart is near-universal (`build_runner`, `freezed`, `json_serializable`)
# and a generator emitting one literal per line moves the total by tens of points
# while saying nothing about whether anything is tested. The fixture reproduces
# exactly that shape: a hand-written library at 75%, buried by a 16-line
# catalogue and a `freezed` union that no test will ever execute.
cat > "$WORK_DIR/lcov-generated.info" <<'EOF'
SF:lib/app.dart
DA:1,1
DA:2,1
DA:3,1
DA:4,0
end_of_record
SF:lib/presentation/i18n/catalog.g.dart
DA:1,0
DA:2,0
DA:3,0
DA:4,0
DA:5,0
DA:6,0
DA:7,0
DA:8,0
DA:9,0
DA:10,0
DA:11,0
DA:12,0
DA:13,0
DA:14,0
DA:15,0
DA:16,0
end_of_record
SF:lib/domain/user.freezed.dart
DA:1,0
DA:2,0
end_of_record
EOF

GEN_OUT="$("$COBERTURA" \
  "$WORK_DIR/lcov-generated.info" "$WORK_DIR/gen1.xml" . 2>&1)"
assert_true "generated sources drag the unexcluded total down (3/22)" \
  "grep -q 'COVERAGE_PERCENT=13.64%' <<< \"\$GEN_OUT\""

# `fnmatch`'s `*` crosses `/`, unlike a shell glob, which is what keeps the
# useful pattern short: no `**/` prefix and no per-directory pattern.
GEN_OUT="$(DART_COVERAGE_EXCLUDE='*.g.dart *.freezed.dart' \
  "$COBERTURA" \
  "$WORK_DIR/lcov-generated.info" "$WORK_DIR/gen2.xml" . 2>&1)"
assert_true "DART_COVERAGE_EXCLUDE drops generated sources from the percentage" \
  "grep -q 'COVERAGE_PERCENT=75.00%' <<< \"\$GEN_OUT\""
assert_true "a bare '*.g.dart' matches at any depth (fnmatch, not a shell glob)" \
  "grep -q 'excluded: lib/presentation/i18n/catalog.g.dart' <<< \"\$GEN_OUT\""
# The gate and the report must agree on what was measured: a document that still
# lists a file the percentage no longer counts sends whoever opens it looking for
# the discrepancy.
assert_true "an excluded file is dropped from the Cobertura document too" \
  "! grep -q 'catalog.g.dart' '$WORK_DIR/gen2.xml'"
assert_true "a file that matches no pattern survives the exclusion" \
  "grep -q 'app.dart' '$WORK_DIR/gen2.xml'"
# The count is what makes an over-broad pattern visible; without it a `*` that
# excluded the whole project would report 0/0 and pass every threshold silently.
assert_true "the number of excluded files is printed" \
  "grep -q 'COVERAGE_EXCLUDED=2 of 3 file(s) dropped' <<< \"\$GEN_OUT\""
assert_true "the exclusion line is printed BEFORE the coverage line GitLab scrapes" \
  "[[ \$(grep -n 'COVERAGE_EXCLUDED=' <<< \"\$GEN_OUT\" | cut -d: -f1) -lt \$(grep -n 'COVERAGE_PERCENT=' <<< \"\$GEN_OUT\" | cut -d: -f1) ]]"
assert_true "the coverage line still matches the GitLab 'coverage:' regex" \
  "grep -qE 'COVERAGE_PERCENT=[0-9.]+%' <<< \"\$GEN_OUT\""

# A GitHub Actions input and an Azure DevOps variable are single strings a caller
# naturally comma-separates; a GitLab `variables:` entry is as naturally written
# space-separated. Reading only one spelling turns the other into a single
# pattern that matches nothing, and nothing would say so.
GEN_OUT="$(DART_COVERAGE_EXCLUDE='*.g.dart,*.freezed.dart' \
  "$COBERTURA" \
  "$WORK_DIR/lcov-generated.info" "$WORK_DIR/gen3.xml" . 2>&1)"
assert_true "comma-separated patterns behave identically to space-separated ones" \
  "grep -q 'COVERAGE_PERCENT=75.00%' <<< \"\$GEN_OUT\""

# A typo'd pattern must announce itself as `0 of N` rather than look like success.
GEN_OUT="$(DART_COVERAGE_EXCLUDE='*.generated.dart' \
  "$COBERTURA" \
  "$WORK_DIR/lcov-generated.info" "$WORK_DIR/gen4.xml" . 2>&1)"
assert_true "a pattern that matches nothing is reported as '0 of N', not silence" \
  "grep -q 'COVERAGE_EXCLUDED=0 of 3 file(s) dropped' <<< \"\$GEN_OUT\""

# The gate must see the SAME set the report does, or the two disagree by exactly
# the generated files -- which is the whole reason the variable exists.
STATUS=0
DART_COVERAGE_MINIMUM=70 "$COBERTURA" \
  "$WORK_DIR/lcov-generated.info" "$WORK_DIR/gen5.xml" . > /dev/null 2>&1 || STATUS=$?
assert_true "the gate fails on generated sources when nothing is excluded" "[[ $STATUS -eq 1 ]]"

STATUS=0
DART_COVERAGE_MINIMUM=70 DART_COVERAGE_EXCLUDE='*.g.dart *.freezed.dart' \
  "$COBERTURA" \
  "$WORK_DIR/lcov-generated.info" "$WORK_DIR/gen6.xml" . > /dev/null 2>&1 || STATUS=$?
assert_true "the gate is evaluated on the excluded set, not the raw one" "[[ $STATUS -eq 0 ]]"

# An unset variable must change nothing at all, for every existing consumer.
GEN_OUT="$("$COBERTURA" \
  "$WORK_DIR/lcov.info" "$WORK_DIR/gen7.xml" . 2>&1)"
assert_true "an unset DART_COVERAGE_EXCLUDE prints no exclusion line at all" \
  "! grep -q 'COVERAGE_EXCLUDED' <<< \"\$GEN_OUT\""

# ---------------------------------------------------------------------------
echo ""
echo "--- 7b. LCOV to Markdown summary (the pull-request comment) ---"
# ---------------------------------------------------------------------------

# The JavaScript pipelines post a coverage table on every pull request; Dart
# emits LCOV only, so the runner renders its own from the SAME parse the
# converter above uses. Every assertion here is about agreement: the comment
# must show the number the gate evaluated, over the files the gate counted, or
# it sends the reader looking for a discrepancy that is only a second
# implementation.
MD="$DART_DIR/test/lcov-to-markdown.sh"

assert_true "test/run.sh renders the Markdown summary beside the Cobertura report" \
  "grep -q 'test/lcov-to-markdown.sh\"' '$DART_DIR/test/run.sh'"
assert_true "test/run.sh treats a summary it could not render as a warning, not a failure" \
  "grep -A2 'test/lcov-to-markdown.sh\"' '$DART_DIR/test/run.sh' | grep -q 'WARNING: could not render the coverage summary'"

STATUS=0
DART_COVERAGE_MINIMUM=80 "$MD" "$WORK_DIR/lcov.info" "$WORK_DIR/cov80.md" > /dev/null 2>&1 || STATUS=$?
assert_true "markdown: the summary is written and the script exits 0" \
  "[[ $STATUS -eq 0 && -s '$WORK_DIR/cov80.md' ]]"
assert_true "markdown: the Lines row carries the converter's percentage and counts" \
  "grep -q '| Lines | 83.33% (🎯 80%) | 5 / 6 |' '$WORK_DIR/cov80.md'"
assert_true "markdown: a total at or above the floor is marked green" \
  "grep -q '| 🟢 | Lines |' '$WORK_DIR/cov80.md'"
assert_true "markdown: branch coverage is a row of its own when BRDA rows exist" \
  "grep -q '| Branches | 50.00% | 1 / 2 |' '$WORK_DIR/cov80.md'"
assert_true "markdown: the branch row carries no threshold marker (the gate is lines only)" \
  "! grep -q '| Branches | 50.00% (' '$WORK_DIR/cov80.md'"

# A report, not a gate: the converter already fails the job below the floor,
# and a second exit code for the same fact would report one shortfall twice.
STATUS=0
DART_COVERAGE_MINIMUM=90 "$MD" "$WORK_DIR/lcov.info" "$WORK_DIR/cov90.md" > /dev/null 2>&1 || STATUS=$?
assert_true "markdown: a total below the floor is marked red" \
  "grep -q '| 🔴 | Lines | 83.33% (🎯 90%) |' '$WORK_DIR/cov90.md'"
assert_true "markdown: a total below the floor still exits 0 (the converter holds the gate)" \
  "[[ $STATUS -eq 0 ]]"

"$MD" "$WORK_DIR/lcov.info" "$WORK_DIR/covnone.md" > /dev/null 2>&1
assert_true "markdown: with no floor the row is blue and carries no target" \
  "grep -q '| 🔵 | Lines | 83.33% | 5 / 6 |' '$WORK_DIR/covnone.md'"

# The exclusions the gate applies must be the exclusions the comment shows.
DART_COVERAGE_EXCLUDE='*.g.dart *.freezed.dart' "$MD" \
  "$WORK_DIR/lcov-generated.info" "$WORK_DIR/covgen.md" > /dev/null 2>&1
assert_true "markdown: DART_COVERAGE_EXCLUDE drops generated sources from the total" \
  "grep -q '| Lines | 75.00% | 3 / 4 |' '$WORK_DIR/covgen.md'"
assert_true "markdown: the exclusion is stated with its count and its patterns" \
  "grep -q '2 file(s) excluded by \`DART_COVERAGE_EXCLUDE\` (\`\*.g.dart \*.freezed.dart\`)' '$WORK_DIR/covgen.md'"
assert_true "markdown: a tracefile with no BRDA rows has no branch row and says why" \
  "! grep -q '| Branches |' '$WORK_DIR/covgen.md' && grep -q 'Branch coverage is not in the tracefile' '$WORK_DIR/covgen.md'"
assert_true "markdown: a push build (no diff base) carries no file section" \
  "! grep -q '<details>' '$WORK_DIR/covgen.md'"

# The file section is what a reviewer reads: the coverage of what is being
# merged. It is built from a diff of two TREES rather than a history, because a
# CI checkout is shallow, and from repository paths mapped back onto the
# package's, because the two differ in a monorepo -- which the fixture is.
#
# No global git configuration reaches these commits: a `commit.gpgsign = true`
# in the developer's own config, with a signer that needs an unlocked agent,
# would otherwise fail the fixture rather than the code under test.
MD_REPO="$WORK_DIR/md-repo"
md_git() {
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
    git -C "$MD_REPO" -c user.email='test@example.com' -c user.name='test' \
    -c commit.gpgsign=false "$@"
}
rm -rf "$MD_REPO"
mkdir -p "$MD_REPO/app/lib/src" "$MD_REPO/app/test"
md_git init --quiet
printf 'int answer() => 41;\n' > "$MD_REPO/app/lib/main.dart"
printf 'int util() => 1;\n' > "$MD_REPO/app/lib/src/util.dart"
printf '// covers answer()\n' > "$MD_REPO/app/test/main_test.dart"
printf 'base\n' > "$MD_REPO/README.md"
md_git add -A
md_git commit --quiet -m 'base'
MD_BASE="$(md_git rev-parse HEAD)"
printf 'int answer() => 42;\n' > "$MD_REPO/app/lib/main.dart"
printf '// covers answer() and util()\n' > "$MD_REPO/app/test/main_test.dart"
printf 'changed\n' > "$MD_REPO/README.md"
md_git add -A
md_git commit --quiet -m 'change'
cp "$WORK_DIR/lcov.info" "$MD_REPO/app/lcov.info"

STATUS=0
(cd "$MD_REPO/app" && DART_COVERAGE_MINIMUM=80 DART_COVERAGE_DIFF_BASE="$MD_BASE" \
  hermetic "$MD" lcov.info changed.md > /dev/null 2>&1) || STATUS=$?
assert_true "markdown: a diff base adds a collapsed file section" \
  "[[ $STATUS -eq 0 ]] && grep -q '<details>' '$MD_REPO/app/changed.md'"
assert_true "markdown: a changed, instrumented file is listed with its own coverage and uncovered lines" \
  "grep -q '| \`lib/main.dart\` | 🔴 | 75.00% | 3 / 4 | 4 |' '$MD_REPO/app/changed.md'"
assert_true "markdown: an instrumented file the change did not touch is not listed" \
  "! grep -q 'util.dart' '$MD_REPO/app/changed.md'"
assert_true "markdown: a repository path is mapped onto the package's (the 'app/' prefix is stripped)" \
  "! grep -q 'app/lib/main.dart' '$MD_REPO/app/changed.md'"
assert_true "markdown: a changed file outside the tracefile is counted, and one outside the package is not" \
  "grep -q '^1 other changed file(s) are not in the tracefile' '$MD_REPO/app/changed.md'"
assert_true "markdown: the summary counts the instrumented files against all the changed ones" \
  "grep -q 'File coverage &mdash; 1 of 2 changed file(s) since' '$MD_REPO/app/changed.md'"

# A change that touches no instrumented source -- a docs or test-only pull
# request -- must say so, not "0 changed file(s)" over "N more ... are not in
# the tracefile", as if N were listed above.
printf '// covers answer() and util(), twice\n' > "$MD_REPO/app/test/main_test.dart"
# Only the test file: `add -A` would sweep the renderer's own outputs above into
# this commit and the diff would count them as the change under test.
md_git add app/test/main_test.dart
md_git commit --quiet -m 'tests only'
MD_TESTS_ONLY_BASE="$(md_git rev-parse HEAD~1)"
(cd "$MD_REPO/app" && DART_COVERAGE_DIFF_BASE="$MD_TESTS_ONLY_BASE" \
  hermetic "$MD" lcov.info testsonly.md > /dev/null 2>&1)
assert_true "markdown: a change with no instrumented file says so in the summary" \
  "grep -q 'File coverage &mdash; none of the 1 changed file(s) since' '$MD_REPO/app/testsonly.md'"
assert_true "markdown: ...and explains it without claiming anything was listed" \
  "grep -q '^Nothing to list: tests, assets' '$MD_REPO/app/testsonly.md' && ! grep -q 'other changed file' '$MD_REPO/app/testsonly.md'"
(cd "$MD_REPO/app" && DART_COVERAGE_DIFF_BASE="$(md_git rev-parse HEAD)" \
  hermetic "$MD" lcov.info nochange.md > /dev/null 2>&1)
assert_true "markdown: a base equal to HEAD reads as no file changed" \
  "grep -q 'File coverage &mdash; no file changed since' '$MD_REPO/app/nochange.md'"

# Listing the files is the one step that can fail for reasons that have nothing
# to do with the code -- no network for the fetch, a base the checkout never
# saw -- and none of them is a reason to fail a green suite.
STATUS=0
(cd "$MD_REPO/app" && DART_COVERAGE_DIFF_BASE=0123456789012345678901234567890123456789 \
  hermetic "$MD" lcov.info nobase.md > "$WORK_DIR/nobase.log" 2>&1) || STATUS=$?
assert_true "markdown: an unresolvable diff base exits 0 and still writes the totals" \
  "[[ $STATUS -eq 0 ]] && grep -q '| Lines | 83.33% |' '$MD_REPO/app/nobase.md'"
assert_true "markdown: the missing file section says why instead of appearing empty" \
  "grep -q 'is unavailable: fatal: bad object' '$MD_REPO/app/nobase.md'"
assert_true "markdown: the cause is also printed as a warning for the job log" \
  "grep -q 'WARNING: could not list the files changed since' '$WORK_DIR/nobase.log'"

# Uncovered lines are folded into ranges; a column of every number would be the
# file again.
cat > "$MD_REPO/app/ranges.info" <<'EOF'
SF:lib/main.dart
DA:10,0
DA:11,0
DA:12,0
DA:13,1
DA:20,0
DA:30,0
DA:31,0
end_of_record
EOF
(cd "$MD_REPO/app" && DART_COVERAGE_DIFF_BASE="$MD_BASE" \
  hermetic "$MD" ranges.info ranges.md > /dev/null 2>&1)
assert_true "markdown: consecutive uncovered lines are folded into ranges" \
  "grep -q '| 1 / 7 | 10-12, 20, 30-31 |' '$MD_REPO/app/ranges.md'"

# ---------------------------------------------------------------------------
echo ""
echo "--- 7c. Test event stream filter (the GitHub Test Results check) ---"
# ---------------------------------------------------------------------------

# `flutter test --machine` shares stdout with pub's progress lines and with
# flutter_tools' own array-shaped events, and the Dart parser behind the GitHub
# `Test Results` check fails the whole report on the first line it cannot
# parse. `tojunit` tolerates the noise, which is why the JUnit report never
# showed it. The fixture is the shape one real run produced.
FILTER="$DART_DIR/test/filter-test-events.sh"
cat > "$WORK_DIR/events.raw" <<'EOF'
Resolving dependencies...
Got dependencies!
[{"event":"test.startedProcess","params":{"vmServiceUri":"http://127.0.0.1:1/"}}]
{"protocolVersion":"0.1.1","runnerVersion":"1.25.0","pid":1,"type":"start","time":0}
{"suite":{"id":0,"platform":"vm","path":"/w/test/sample_test.dart"},"type":"suite","time":1}

{"test":{"id":1,"name":"adds","suiteID":0,"groupIDs":[],"metadata":{"skip":false,"skipReason":null},"line":3,"column":3,"url":"file:///w/test/sample_test.dart"},"type":"testStart","time":2}
{"testID":1,"result":"success","skipped":false,"hidden":false,"type":"testDone","time":3}
{"success":true,"type":"done","time":4}
EOF
STATUS=0
FILTER_OUT="$("$FILTER" "$WORK_DIR/events.raw" "$WORK_DIR/test-results.json" 2>&1)" || STATUS=$?
assert_true "events: the filter exits 0 and writes the filtered stream" \
  "[[ $STATUS -eq 0 && -s '$WORK_DIR/test-results.json' ]]"
assert_equals "events: pub's progress lines, the array event and the blank line are dropped" \
  "5" "$(wc -l < "$WORK_DIR/test-results.json" | tr -d ' ')"
assert_true "events: every kept line is a JSON object carrying a type" \
  "jq -e -s 'length == 5 and all(.[]; type == \"object\" and (.type | type) == \"string\")' '$WORK_DIR/test-results.json' > /dev/null"
assert_true "events: kept lines are written verbatim" \
  "grep -qF '{\"suite\":{\"id\":0,\"platform\":\"vm\",\"path\":\"/w/test/sample_test.dart\"},\"type\":\"suite\",\"time\":1}' '$WORK_DIR/test-results.json'"
assert_true "events: what was kept and dropped is printed for the job log" \
  "grep -q 'TEST_EVENTS_KEPT=5 (dropped 3 non-event line(s))' <<< \"\$FILTER_OUT\""

# A stream that is all noise must leave NO output: the workflow's `hashFiles`
# guard is what turns "nothing to report" into a skipped step rather than an
# empty check, and a stale file from an earlier run must not be read as this
# run's suite.
printf 'Resolving dependencies...\n' > "$WORK_DIR/noise.raw"
cp "$WORK_DIR/test-results.json" "$WORK_DIR/stale.json"
STATUS=0
FILTER_OUT="$("$FILTER" "$WORK_DIR/noise.raw" "$WORK_DIR/stale.json" 2>&1)" || STATUS=$?
assert_true "events: a stream with no test event exits 0, warns, and removes a stale output" \
  "[[ $STATUS -eq 0 && ! -f '$WORK_DIR/stale.json' ]] && grep -q 'WARNING' <<< \"\$FILTER_OUT\""

assert_true "test/run.sh filters the event stream for the Test Results check" \
  "grep -q 'test/filter-test-events.sh\"' '$DART_DIR/test/run.sh'"
assert_true "test/run.sh treats a stream it could not filter as a warning, not a failure" \
  "grep -A2 'test/filter-test-events.sh\"' '$DART_DIR/test/run.sh' | grep -q 'WARNING: could not filter'"
# The raw stream's location is a contract the filter reads; a rename would make
# the check silently skip through `hashFiles` rather than fail.
assert_true "test/run.sh keeps the raw stream where the filter reads it" \
  "grep -q 'EVENTS_FILE=\"\$DART_TOOL_REPORT_PATH/test-events.json\"' '$DART_DIR/test/run.sh'"
assert_true "test/run.sh writes the filtered stream as build/reports/test-results.json" \
  "grep -q 'TEST_RESULTS_FILE=\"\$REPORT_ROOT/test-results.json\"' '$DART_DIR/test/run.sh'"

# ---------------------------------------------------------------------------
echo ""
echo "--- 7d. Report parity with the Python converters these replaced ---"
# ---------------------------------------------------------------------------

# Every report below was written by the Python converters this family used
# until they were rewritten in POSIX sh and awk, from these same inputs, and is
# asserted byte for byte, but for the `condition-coverage` of the Cobertura lines
# that have branches, which the Python one left out: whatever reads one -- Azure DevOps and GitLab parse
# the Cobertura, a pull request shows the Markdown, `dorny/test-reporter`
# parses the event stream, the GitLab templates scrape the log -- must see no
# change. The inputs gather what a rewrite gets wrong: repeated `SF:` records,
# CRLF, an absolute path, counts with leading zeros and underscores, two
# directories that make one Cobertura package, both quotes in one file name, a
# non-ASCII name that `?` must take as ONE character, a lone UTF-16 surrogate
# escape and `NaN` (both of which Python's JSON parser accepts), a byte order
# mark (which it does not), an escaped key, escaped and surplus pipes, a
# control character, a trailing backslash.
assert_same_file() {
  local description="$1"
  local expected="$2"
  local actual="$3"
  if cmp -s "$expected" "$actual"; then
    echo -e "${GREEN}  PASS: $description${NC}"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo -e "${RED}  FAIL: $description${NC}"
    diff "$expected" "$actual" 2>&1 | head -20 | sed 's/^/        /'
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

PARITY="$WORK_DIR/parity"
mkdir -p "$PARITY/expected"
(
  cd "$PARITY" || exit 1
  {
    printf 'TN:parity\nDA:9,9\n'
    printf 'SF:lib/main.dart\nDA:1,1\nDA:2,0\nDA:3,007\nDA:4,1_0\nDA:5,x\nDA:6,-1\nDA:x,1\n'
    printf 'BRDA:3,0,0,1\nBRDA:3,0,1,-\nLF:99\nend_of_record\n'
    printf 'SF:lib/src/util.dart\r\nDA:10,2\r\nDA:11,0\r\nend_of_record\r\n'
    printf 'SF:lib/main.dart\nDA:2,3\nDA:7,0\nBRDA:3,0,1,2\nend_of_record\n'
    printf 'SF:lib/a.b/dotted.dart\nDA:1,1\nend_of_record\n'
    printf 'SF:lib/a/b/nested.dart\nDA:1,0\nend_of_record\n'
    printf '%s\n' "SF:lib/q\"uote's & <tag>.dart" 'DA:1,1' 'end_of_record'
    printf '%s\n' 'SF:lib/only"double.dart' 'DA:1,1' 'end_of_record' "SF:lib/only'single.dart" 'DA:1,0' 'end_of_record'
    # Malformed UTF-8 -- an encoded surrogate, then a byte no UTF-8 holds -- read
    # as Python read it, with errors="replace".
    printf 'SF:lib/malformed\355\240\200\377.dart\nDA:1,1\nend_of_record\n'
    printf 'SF:lib/\303\251t\303\251.dart\nDA:1,0\nDA:2,0\nDA:3,1\nDA:5,0\nend_of_record\n'
    printf 'SF:lib/empty.dart\nend_of_record\n'
    printf 'SF:%s/lib/absolute.dart\nDA:1,1\nend_of_record\n' "$(pwd -P)"
    printf 'SF:lib/gen/catalog.g.dart\nDA:1,0\nend_of_record\n'
  } > parity.info
  {
    printf '%s\n' 'Resolving dependencies...' '[{"event":"test.startedProcess"}]'
    printf '%s\n' '{"type":"start","protocolVersion":"0.1.1"}'
    printf '%s\n' '  {"type":"print","message":"padded by spaces"}  '
    printf '\302\240{"type":"print","message":"padded by a no-break space"}\302\240\n'
    # A backslash is written `\134` in these, so that the escapes reach the file as escapes.
    printf '{"type":"print","message":"a lone \134ud83d surrogate"}\n'
    printf '{"type":"print","message":"a pair \134ud83d\134ude00 and \134u00e9"}\n'
    printf '%s\n' '{"type":"print","value":NaN}' '{"type":"print","value":01}'
    printf '{"t\134u0079pe":"an escaped key"}\n'
    printf '%s\n' '{"type":1,"type":"the last one wins"}' '{"type":"x","type":1}' '{"nested":{"type":"inner"}}'
    printf '{"type":"a\tb"}\n\357\273\277{"type":"bom"}\n{"type":"cr"}\r{"type":"split"}\n'
    printf '%s\n' '{"type":"done","success":true}'
  } > parity-events.raw
  {
    printf '%s\n' "INFO|LINT|AVOID_PRINT|lib/main.dart|28|3|5|Don't invoke 'print' \"quoted\" & <tagged>."
    printf '%s\n' 'WARNING|HINT|UNUSED|lib/a\|b.dart|7|1|2|Pipe \| escaped and unescaped | surplus | fields'
    printf 'ERROR|COMPILE_TIME_ERROR|E1|lib/\303\251t\303\251.dart|x|2|3|Unicode \303\251 \360\237\230\200 and a control \001 char\n'
    printf '%s\n' 'info|LINT|LOWER|lib/x.dart|1|1|1|lowercase is not a row'
    printf '%s\n' ' INFO|LINT|LEAD|lib/x.dart|1|1|1|leading space is not a row' 'INFO|LINT|SHORT|lib/x.dart|1|1'
    printf 'INFO|LINT|CR|lib/cr.dart|9|9|9|carriage return\r\n'
    printf '%s\n' 'INFO|LINT|TRAIL|.dart|1|2|3|trailing backslash\'
  } > parity-machine.txt
)

# parity_run <name> <command...>
#
# Run one converter among the fixtures, keeping its stdout (with the exit status
# appended) and its stderr apart: how the two interleave in one capture depends
# on buffering, which is no part of any contract.
parity_run() {
  local name="$1"
  shift
  (
    cd "$PARITY" || exit 1
    status=0
    "$@" > "$name.stdout" 2> "$name.stderr" || status=$?
    echo "exit=$status" >> "$name.stdout"
  )
}
parity_run cobertura env DART_COVERAGE_EXCLUDE='*.g.dart lib/?mpty.dart' "$COBERTURA" parity.info cobertura.xml .
parity_run coverage env DART_COVERAGE_EXCLUDE='*.g.dart,lib/?t?.dart' DART_COVERAGE_MINIMUM=66.665 \
  "$MD" parity.info coverage.md
parity_run events "$FILTER" parity-events.raw test-results.json
parity_run analyze env DART_FATAL_INFOS=true sh -c '"$1" an < parity-machine.txt' sh "$DART_DIR/analyze/analyze-report.sh"
# The Cobertura timestamp is the one value that differs between two runs.
sed -E 's/timestamp="[0-9]+"/timestamp="T"/' "$PARITY/cobertura.xml" > "$PARITY/cobertura.normalised.xml"

cat > "$PARITY/expected/cobertura.xml" <<'EOF'
<?xml version="1.0" ?>
<!DOCTYPE coverage SYSTEM 'https://cobertura.sourceforge.net/xml/coverage-04.dtd'>
<coverage line-rate="0.5500" branch-rate="1.0000" lines-covered="11" lines-valid="20" branches-covered="2" branches-valid="2" complexity="0" version="2.0.3" timestamp="T">
  <sources>
    <source>.</source>
  </sources>
  <packages>
    <package name="lib" line-rate="0.5625" branch-rate="1.0000" complexity="0">
      <classes>
        <class name="absolute.dart" filename="lib/absolute.dart" line-rate="1.0000" branch-rate="0.0000" complexity="0">
          <methods/>
          <lines>
            <line number="1" hits="1"/>
          </lines>
        </class>
        <class name="main.dart" filename="lib/main.dart" line-rate="0.5714" branch-rate="1.0000" complexity="0">
          <methods/>
          <lines>
            <line number="1" hits="1"/>
            <line number="2" hits="3"/>
            <line number="3" hits="7" branch="true" condition-coverage="100% (2/2)"/>
            <line number="4" hits="10"/>
            <line number="5" hits="0"/>
            <line number="6" hits="-1"/>
            <line number="7" hits="0"/>
          </lines>
        </class>
        <class name="malformed����.dart" filename="lib/malformed����.dart" line-rate="1.0000" branch-rate="0.0000" complexity="0">
          <methods/>
          <lines>
            <line number="1" hits="1"/>
          </lines>
        </class>
        <class name='only"double.dart' filename='lib/only"double.dart' line-rate="1.0000" branch-rate="0.0000" complexity="0">
          <methods/>
          <lines>
            <line number="1" hits="1"/>
          </lines>
        </class>
        <class name="only'single.dart" filename="lib/only'single.dart" line-rate="0.0000" branch-rate="0.0000" complexity="0">
          <methods/>
          <lines>
            <line number="1" hits="0"/>
          </lines>
        </class>
        <class name="q&quot;uote's &amp; &lt;tag&gt;.dart" filename="lib/q&quot;uote's &amp; &lt;tag&gt;.dart" line-rate="1.0000" branch-rate="0.0000" complexity="0">
          <methods/>
          <lines>
            <line number="1" hits="1"/>
          </lines>
        </class>
        <class name="été.dart" filename="lib/été.dart" line-rate="0.2500" branch-rate="0.0000" complexity="0">
          <methods/>
          <lines>
            <line number="1" hits="0"/>
            <line number="2" hits="0"/>
            <line number="3" hits="1"/>
            <line number="5" hits="0"/>
          </lines>
        </class>
      </classes>
    </package>
    <package name="lib.a.b" line-rate="0.5000" branch-rate="0.0000" complexity="0">
      <classes>
        <class name="dotted.dart" filename="lib/a.b/dotted.dart" line-rate="1.0000" branch-rate="0.0000" complexity="0">
          <methods/>
          <lines>
            <line number="1" hits="1"/>
          </lines>
        </class>
        <class name="nested.dart" filename="lib/a/b/nested.dart" line-rate="0.0000" branch-rate="0.0000" complexity="0">
          <methods/>
          <lines>
            <line number="1" hits="0"/>
          </lines>
        </class>
      </classes>
    </package>
    <package name="lib.src" line-rate="0.5000" branch-rate="0.0000" complexity="0">
      <classes>
        <class name="util.dart" filename="lib/src/util.dart" line-rate="0.5000" branch-rate="0.0000" complexity="0">
          <methods/>
          <lines>
            <line number="10" hits="2"/>
            <line number="11" hits="0"/>
          </lines>
        </class>
      </classes>
    </package>
  </packages>
</coverage>
EOF
cat > "$PARITY/expected/cobertura.stdout" <<'EOF'
COVERAGE_EXCLUDED=2 of 12 file(s) dropped by DART_COVERAGE_EXCLUDE (*.g.dart lib/?mpty.dart)
  excluded: lib/empty.dart
  excluded: lib/gen/catalog.g.dart
COVERAGE_PERCENT=55.00% (11/20 lines across 10 file(s))
exit=0
EOF
cat > "$PARITY/expected/coverage.md" <<'EOF'
## Coverage Report

| Status | Category | Percentage | Covered / Total |
| :---: | :--- | :--- | :--- |
| 🔴 | Lines | 62.50% (🎯 66.67%) | 10 / 16 |
| 🔵 | Branches | 100.00% | 2 / 2 |

Measured over 10 file(s). 2 file(s) excluded by `DART_COVERAGE_EXCLUDE` (`*.g.dart lib/?t?.dart`).
EOF
cat > "$PARITY/expected/coverage.stdout" <<'EOF'
Coverage summary written to 'coverage.md'.
exit=0
EOF
cat > "$PARITY/expected/test-results.json" <<'EOF'
{"type":"start","protocolVersion":"0.1.1"}
{"type":"print","message":"padded by spaces"}
{"type":"print","message":"padded by a no-break space"}
{"type":"print","message":"a lone \ud83d surrogate"}
{"type":"print","message":"a pair \ud83d\ude00 and \u00e9"}
{"type":"print","value":NaN}
{"t\u0079pe":"an escaped key"}
{"type":1,"type":"the last one wins"}
{"type":"cr"}
{"type":"split"}
{"type":"done","success":true}
EOF
cat > "$PARITY/expected/events.stdout" <<'EOF'
TEST_EVENTS_KEPT=11 (dropped 7 non-event line(s))
exit=0
EOF
cat > "$PARITY/expected/analyze.json" <<'EOF'
{
  "tool": "dart analyze",
  "summary": {
    "ERROR": 1,
    "WARNING": 1,
    "INFO": 3,
    "total": 5
  },
  "diagnostics": [
    {
      "severity": "INFO",
      "type": "LINT",
      "code": "AVOID_PRINT",
      "file": "lib/main.dart",
      "line": 28,
      "column": 3,
      "length": 5,
      "message": "Don't invoke 'print' \"quoted\" & <tagged>."
    },
    {
      "severity": "WARNING",
      "type": "HINT",
      "code": "UNUSED",
      "file": "lib/a|b.dart",
      "line": 7,
      "column": 1,
      "length": 2,
      "message": "Pipe | escaped and unescaped | surplus | fields"
    },
    {
      "severity": "ERROR",
      "type": "COMPILE_TIME_ERROR",
      "code": "E1",
      "file": "lib/\u00e9t\u00e9.dart",
      "line": 0,
      "column": 2,
      "length": 3,
      "message": "Unicode \u00e9 \ud83d\ude00 and a control \u0001 char"
    },
    {
      "severity": "INFO",
      "type": "LINT",
      "code": "CR",
      "file": "lib/cr.dart",
      "line": 9,
      "column": 9,
      "length": 9,
      "message": "carriage return"
    },
    {
      "severity": "INFO",
      "type": "LINT",
      "code": "TRAIL",
      "file": ".dart",
      "line": 1,
      "column": 2,
      "length": 3,
      "message": "trailing backslash"
    }
  ]
}
EOF
# The control character is written into the JUnit report and the summary raw,
# as it always was -- it is not valid XML 1.0, which is why this report is not
# given to the XML reader above -- and `@CONTROL@` stands for it here so that
# this file stays text.
cat > "$PARITY/expected/junit-analyze.template" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<testsuites name="dart-analyze" tests="5" failures="5">
  <testsuite name="dart-analyze" tests="5" failures="5">
    <testcase name="AVOID_PRINT lib/main.dart:28:3" classname="lib.main">
      <failure message="Don't invoke 'print' &quot;quoted&quot; &amp; &lt;tagged&gt;." type="INFO">INFO LINT AVOID_PRINT: Don't invoke 'print' "quoted" &amp; &lt;tagged&gt;.</failure>
    </testcase>
    <testcase name="UNUSED lib/a|b.dart:7:1" classname="lib.a|b">
      <failure message="Pipe | escaped and unescaped | surplus | fields" type="WARNING">WARNING HINT UNUSED: Pipe | escaped and unescaped | surplus | fields</failure>
    </testcase>
    <testcase name="E1 lib/été.dart:0:2" classname="lib.été">
      <failure message="Unicode é 😀 and a control @CONTROL@ char" type="ERROR">ERROR COMPILE_TIME_ERROR E1: Unicode é 😀 and a control @CONTROL@ char</failure>
    </testcase>
    <testcase name="CR lib/cr.dart:9:9" classname="lib.cr">
      <failure message="carriage return" type="INFO">INFO LINT CR: carriage return</failure>
    </testcase>
    <testcase name="TRAIL .dart:1:2" classname="dart">
      <failure message="trailing backslash" type="INFO">INFO LINT TRAIL: trailing backslash</failure>
    </testcase>
  </testsuite>
</testsuites>
EOF
cat > "$PARITY/expected/analyze.template" <<'EOF'
dart analyze found 5 issue(s): 1 error(s), 1 warning(s), 3 info(s).

ERROR (1, FATAL):
  - lib/été.dart:0:2 [E1] Unicode é 😀 and a control @CONTROL@ char

WARNING (1, FATAL):
  - lib/a|b.dart:7:1 [UNUSED] Pipe | escaped and unescaped | surplus | fields

INFO (3, FATAL):
  - lib/main.dart:28:3 [AVOID_PRINT] Don't invoke 'print' "quoted" & <tagged>.
  - lib/cr.dart:9:9 [CR] carriage return
  - .dart:1:2 [TRAIL] trailing backslash
exit=1
EOF
CONTROL="$(printf '\001')"
sed "s/@CONTROL@/$CONTROL/g" "$PARITY/expected/junit-analyze.template" > "$PARITY/expected/junit-analyze.xml"
sed "s/@CONTROL@/$CONTROL/g" "$PARITY/expected/analyze.template" > "$PARITY/expected/analyze.stdout"
cat > "$PARITY/expected/analyze.stderr" <<'EOF'

5 finding(s) at or above the configured severity gate; failing.
EOF

assert_same_file "parity: the Cobertura report" "$PARITY/expected/cobertura.xml" "$PARITY/cobertura.normalised.xml"
assert_same_file "parity: the Cobertura converter's log lines and exit status" \
  "$PARITY/expected/cobertura.stdout" "$PARITY/cobertura.stdout"
assert_same_file "parity: the Markdown summary" "$PARITY/expected/coverage.md" "$PARITY/coverage.md"
assert_same_file "parity: the Markdown renderer's log line and exit status" \
  "$PARITY/expected/coverage.stdout" "$PARITY/coverage.stdout"
assert_same_file "parity: the filtered event stream" "$PARITY/expected/test-results.json" "$PARITY/test-results.json"
assert_same_file "parity: the event filter's log line and exit status" \
  "$PARITY/expected/events.stdout" "$PARITY/events.stdout"
assert_true "parity: the coverage converters and the event filter print nothing on stderr" \
  "[[ ! -s '$PARITY/cobertura.stderr' && ! -s '$PARITY/coverage.stderr' && ! -s '$PARITY/events.stderr' ]]"
assert_same_file "parity: the analyzer's JSON report" "$PARITY/expected/analyze.json" "$PARITY/an/analyze.json"
assert_same_file "parity: the analyzer's JUnit report" "$PARITY/expected/junit-analyze.xml" "$PARITY/an/junit-analyze.xml"
assert_same_file "parity: the analyzer's summary and exit status" \
  "$PARITY/expected/analyze.stdout" "$PARITY/analyze.stdout"
assert_same_file "parity: the analyzer's verdict on stderr" "$PARITY/expected/analyze.stderr" "$PARITY/analyze.stderr"

# ---------------------------------------------------------------------------
echo ""
echo "--- 8. dart analyze machine-format parsing and severity gate ---"
# ---------------------------------------------------------------------------

# The fourth row carries an ESCAPED PIPE inside its message. A naive split on
# `|` yields nine fields, shifts every column, and files the finding against the
# wrong source location -- which is why this row exists.
cat > "$WORK_DIR/machine.txt" <<'EOF'
INFO|LINT|AVOID_PRINT|lib/main.dart|28|3|5|Don't invoke 'print' in production code.
WARNING|STATIC_WARNING|UNUSED_LOCAL_VARIABLE|lib/src/util.dart|12|9|3|The value of the local variable 'foo' isn't used.
ERROR|COMPILE_TIME_ERROR|UNDEFINED_METHOD|lib/src/api.dart|44|10|7|The method 'fetchz' isn't defined for the type 'Api'.
INFO|LINT|PREFER_CONST|lib/widgets/card.dart|7|5|9|Use 'a \| b' instead of a pipe here.
Analyzing project...
EOF

# Run from inside $WORK_DIR: the helper confines its report directory to the working
# directory, so the argument is a path relative to it rather than an absolute one.
STATUS=0
(cd "$WORK_DIR" && "$DART_DIR/analyze/analyze-report.sh" "an" < "machine.txt") > /dev/null 2>&1 || STATUS=$?
assert_true "the default gate fails on an ERROR" "[[ $STATUS -eq 1 ]]"
assert_true "the JUnit report is well-formed XML" \
  "'$DP' xml '$WORK_DIR/an/junit-analyze.xml'"
assert_true "the JSON report is valid JSON" \
  "jq -e . '$WORK_DIR/an/analyze.json' > /dev/null"
assert_equals "all four diagnostics are parsed (the progress line is ignored)" \
  "4" "$(jq -r '.summary.total' "$WORK_DIR/an/analyze.json")"
assert_equals "an escaped pipe inside a message is unescaped, not treated as a separator" \
  "Use 'a | b' instead of a pipe here." \
  "$(jq -r '.diagnostics[3].message' "$WORK_DIR/an/analyze.json")"
assert_equals "the row with the escaped pipe keeps its correct file" \
  "lib/widgets/card.dart" \
  "$(jq -r '.diagnostics[3].file' "$WORK_DIR/an/analyze.json")"
# Fatal findings become failures; non-fatal ones stay visible as skipped rather
# than being dropped from the report entirely.
assert_true "fatal findings are recorded as JUnit failures" \
  "grep -c '<failure' '$WORK_DIR/an/junit-analyze.xml' | grep -qx '2'"
assert_true "non-fatal findings stay visible as JUnit skips" \
  "grep -c '<skipped' '$WORK_DIR/an/junit-analyze.xml' | grep -qx '2'"

head -1 "$WORK_DIR/machine.txt" > "$WORK_DIR/infos.txt"
STATUS=0
(cd "$WORK_DIR" && "$DART_DIR/analyze/analyze-report.sh" "an2" < "infos.txt") > /dev/null 2>&1 || STATUS=$?
assert_true "INFO findings alone do not fail by default" "[[ $STATUS -eq 0 ]]"

STATUS=0
(cd "$WORK_DIR" && DART_FATAL_INFOS=true "$DART_DIR/analyze/analyze-report.sh" "an3" \
  < "infos.txt") > /dev/null 2>&1 || STATUS=$?
assert_true "DART_FATAL_INFOS=true makes INFO findings fatal" "[[ $STATUS -eq 1 ]]"

STATUS=0
(cd "$WORK_DIR" && "$DART_DIR/analyze/analyze-report.sh" "an4" < /dev/null) > /dev/null 2>&1 || STATUS=$?
assert_true "a clean analysis passes and still writes a valid JUnit report" \
  "[[ $STATUS -eq 0 ]] && '$DP' xml '$WORK_DIR/an4/junit-analyze.xml'"

# The report directory comes from argv and is CREATED, so it is confined to the
# working directory -- after resolving symlinks, so that one cannot step outside
# after the check -- and a report file left behind as a symlink to elsewhere is
# refused rather than written through.
mkdir -p "$WORK_DIR/outside" "$WORK_DIR/inside"
STATUS=0
(cd "$WORK_DIR/inside" && "$DART_DIR/analyze/analyze-report.sh" "../escaped" < "../machine.txt") \
  > "$WORK_DIR/escape.log" 2>&1 || STATUS=$?
assert_true "a report directory outside the working directory is refused, and not created" \
  "[[ $STATUS -eq 1 && ! -e '$WORK_DIR/escaped' ]] && grep -q 'resolves outside the working directory' '$WORK_DIR/escape.log'"
ln -s ../outside "$WORK_DIR/inside/link"
STATUS=0
(cd "$WORK_DIR/inside" && "$DART_DIR/analyze/analyze-report.sh" "link/reports" < "../machine.txt") \
  > "$WORK_DIR/escape.log" 2>&1 || STATUS=$?
assert_true "a report directory reached through a symlink out of the working directory is refused" \
  "[[ $STATUS -eq 1 && ! -e '$WORK_DIR/outside/reports' ]]"
mkdir -p "$WORK_DIR/inside/an5"
ln -s ../../outside/junit.xml "$WORK_DIR/inside/an5/junit-analyze.xml"
STATUS=0
(cd "$WORK_DIR/inside" && "$DART_DIR/analyze/analyze-report.sh" "an5" < "../machine.txt") \
  > "$WORK_DIR/escape.log" 2>&1 || STATUS=$?
assert_true "a report file left as a symlink out of the report directory is refused, not written through" \
  "[[ $STATUS -eq 1 && ! -e '$WORK_DIR/outside/junit.xml' ]] && grep -q \"refusing to write 'junit-analyze.xml'\" '$WORK_DIR/escape.log'"

# ---------------------------------------------------------------------------
echo ""
echo "--- 9. Tool gap: CodeQL is absent, Semgrep is substituted ---"
# ---------------------------------------------------------------------------

DART_RULES="$SCRIPTS_DIR/global/scripts/tools/semgrep/rules/dart.yaml"

# CodeQL has NO Dart extractor. A `codeql` job in a Dart template could only
# fail, so its absence is the correct state and this case defends it against a
# future "make the languages consistent" edit.
for template in \
  "$SCRIPTS_DIR/gitlab/dart/stages/20-security/dart.yaml" \
  "$SCRIPTS_DIR/azure-devops/dart/stages/20-security/dart.yaml"; do
  assert_true "$(basename "$(dirname "$(dirname "$(dirname "$template")")")"): no CodeQL job is wired for Dart" \
    "! grep -E '^[^#]*codeql' '$template'"
done
assert_true "GitHub: no CodeQL job is wired in the Dart workflow" \
  "! grep -E '^[^#]*20-security/codeql' '$SCRIPTS_DIR/.github/workflows/dart.yaml'"
assert_true "dart.mk leaves CODEQL_LANGUAGE unset so 'make sast' skips CodeQL" \
  "! grep -qE '^CODEQL_LANGUAGE' '$SCRIPTS_DIR/makefiles/dart.mk'"
# The skip has to be a real skip. Before the guard in common.mk, an unset
# language reached the run script and produced a bare usage error on every
# `make sast`.
assert_true "common.mk skips CodeQL cleanly when no language is configured" \
  "grep -q 'skipping CodeQL' '$SCRIPTS_DIR/makefiles/common.mk'"
# The guard must be a RECIPE-level test. A make-level `ifeq` is evaluated while
# common.mk is parsed -- before any language fragment has set the variable -- so
# it would disable CodeQL for every language, not just Dart.
assert_true "the CodeQL guard is evaluated at recipe time, not at parse time" \
  "! grep -qE '^ifeq.*CODEQL_LANGUAGE' '$SCRIPTS_DIR/makefiles/common.mk'"

# The Semgrep Registry publishes no Dart rules at all (`p/dart` is a 404 and
# `r/dart` returns an empty `rules: []`), so this repository ships its own. If
# the file disappears, a Dart scan silently degrades to language-agnostic packs
# while still reporting success.
assert_true "a first-party Dart Semgrep ruleset is shipped" "[[ -f '$DART_RULES' ]]"
assert_true "the Dart ruleset is valid YAML" \
  "'$DP' yaml '$DART_RULES' > /dev/null"
assert_equals "the Dart ruleset declares rules for the 'dart' language" \
  "true" \
  "$(yaml_query "$DART_RULES" '(.rules | length > 0) and all(.rules[]; any(.languages[]; . == "dart"))')"
# The TLS-bypass rule is the one that must never be dropped: an unconditional
# `badCertificateCallback` returning true is the single most common critical
# defect in Flutter networking code.
assert_true "the ruleset covers the TLS-verification bypass" \
  "grep -q 'dart-tls-verification-disabled' '$DART_RULES'"
assert_true "the shared Semgrep runner loads a repo-shipped ruleset by language" \
  "grep -q 'tools/semgrep/rules/\$SEMGREP_LANGUAGE.yaml' '$SCRIPTS_DIR/global/scripts/tools/semgrep/run.sh'"
# Passing an unpublished pack is FATAL to semgrep, taking the language-agnostic
# packs down with it -- so the runner has to probe rather than assume.
assert_true "the shared Semgrep runner skips an unpublished registry pack" \
  "grep -q 'semgrep_registry_pack_exists' '$SCRIPTS_DIR/global/scripts/tools/semgrep/run.sh'"
# The language pack must be added CONDITIONALLY (via the positional-parameter
# list, after the registry probe) and never as a fixed line of the `semgrep`
# invocation. An unconditional `--config p/<lang>` is what made an unpublished
# pack fatal to the whole scan in the first place, so this checks placement
# rather than mere presence.
assert_true "the language pack is added conditionally, not hardcoded into the semgrep invocation" \
  "! grep -qE '^[[:space:]]+--config \"p/\\\$SEMGREP_LANGUAGE\" \\\\\\\\\$' '$SCRIPTS_DIR/global/scripts/tools/semgrep/run.sh'"
assert_equals "the language pack is referenced exactly once, on the conditional 'set --' line" \
  "1" \
  "$(grep -c 'set -- "\$@" --config "p/\$SEMGREP_LANGUAGE"' "$SCRIPTS_DIR/global/scripts/tools/semgrep/run.sh")"

# The probe is lifted out of the runner and executed against a stub `curl` that answers a
# scripted sequence of HTTP statuses, so what is asserted is the DECISION it reaches: 200 keeps
# the pack, 404 drops it, and anything else is retried -- kept if it persists (a network blip
# must never quietly downgrade a scan), dropped if a later attempt answers 404. One inconclusive
# answer followed by semgrep's own 404 is exactly what took a bump merge down on 2026-09-14.
PROBE_WORK="$(mktemp -d)" || exit 1
sed -n '/^semgrep_registry_pack_exists() {/,/^}/p' "$SCRIPTS_DIR/global/scripts/tools/semgrep/run.sh" > "$PROBE_WORK/probe.sh"
assert_true "the registry probe is a self-contained function" "[[ -s '$PROBE_WORK/probe.sh' ]]"
mkdir -p "$PROBE_WORK/bin"
cat > "$PROBE_WORK/bin/curl" <<'STUB'
#!/usr/bin/env bash
# Answers the next status in CURL_STUB_STATUSES (comma-separated), the last one forever after.
IFS=',' read -r -a statuses <<< "$CURL_STUB_STATUSES"
n=$(wc -l < "$CURL_STUB_LOG" | tr -d ' ')
echo "$*" >> "$CURL_STUB_LOG"
idx=$(( n < ${#statuses[@]} ? n : ${#statuses[@]} - 1 ))
printf '%s' "${statuses[$idx]}"
STUB
chmod +x "$PROBE_WORK/bin/curl"

probe() {
  # probe <statuses> [attempts] [delay] -- runs the probe against the stub; PROBE_EXIT and
  # PROBE_CALLS come back, and its output lands in $PROBE_WORK/probe.out.
  : > "$PROBE_WORK/curl.log"
  set +e
  PATH="$PROBE_WORK/bin:$PATH" CURL_STUB_STATUSES="$1" CURL_STUB_LOG="$PROBE_WORK/curl.log" \
    SEMGREP_PROBE_ATTEMPTS="${2:-3}" SEMGREP_PROBE_RETRY_DELAY="${3:-0}" \
    sh -c '. "$1"; semgrep_registry_pack_exists "p/dart"' sh "$PROBE_WORK/probe.sh" > "$PROBE_WORK/probe.out" 2>&1
  PROBE_EXIT=$?
  set -e
  PROBE_CALLS="$(wc -l < "$PROBE_WORK/curl.log" | tr -d ' ')"
}

probe '200'
assert_equals "a published pack (200) is kept" '0' "$PROBE_EXIT"
assert_equals "...settled by a single request" '1' "$PROBE_CALLS"
probe '404'
assert_equals "an unpublished pack (404) is skipped" '1' "$PROBE_EXIT"
assert_equals "...settled by a single request" '1' "$PROBE_CALLS"
probe '503,404'
assert_equals "an inconclusive answer is retried, and a 404 on retry skips the pack" '1' "$PROBE_EXIT"
assert_equals "...after two requests" '2' "$PROBE_CALLS"
probe '000,503,429'
assert_equals "an answer that stays inconclusive keeps the pack (fail-safe)" '0' "$PROBE_EXIT"
assert_equals "...after every attempt was used" '3' "$PROBE_CALLS"
assert_true "...and says so with the status it saw" "grep -q 'WARNING: the Semgrep Registry answered HTTP 429' '$PROBE_WORK/probe.out'"
probe '000,503,429' 'abc' 'x'
assert_equals "a typo'd attempt count falls back to the default instead of looping forever" '3' "$PROBE_CALLS"
assert_true "...and both knobs say so" "grep -q \"SEMGREP_PROBE_ATTEMPTS='abc' is not an integer\" '$PROBE_WORK/probe.out' && grep -q \"SEMGREP_PROBE_RETRY_DELAY='x' is not an integer\" '$PROBE_WORK/probe.out'"
assert_true "the shipped defaults are three attempts, five seconds apart" \
  "grep -q 'SEMGREP_PROBE_ATTEMPTS:-3' '$SCRIPTS_DIR/global/scripts/tools/semgrep/run.sh' && grep -q 'SEMGREP_PROBE_RETRY_DELAY:-5' '$SCRIPTS_DIR/global/scripts/tools/semgrep/run.sh'"
assert_true "the probe reaches the registry over https only" "grep -q -- \"--proto '=https'\" '$PROBE_WORK/probe.sh'"
rm -rf "$PROBE_WORK"

if command -v semgrep > /dev/null 2>&1; then
  assert_true "the Dart ruleset passes 'semgrep --validate'" \
    "semgrep --metrics=off --disable-version-check --validate --config '$DART_RULES' 2>&1 | grep -q 'Configuration is valid'"

  # Matching is asserted against real Dart, not against the rule text: Semgrep's
  # Dart support is experimental, and several intuitive pattern spellings load
  # cleanly and then match nothing (the `"...$..."` string-ellipsis idiom in
  # particular). A rule that silently matches nothing is worse than no rule.
  mkdir -p "$WORK_DIR/dartsrc"
  cat > "$WORK_DIR/dartsrc/vuln.dart" <<'EOF'
import 'dart:io';
import 'dart:math';

void insecure(HttpClient client) {
  client.badCertificateCallback = (X509Certificate cert, String host, int port) => true;
}

Future<void> net() async {
  await Uri.parse("http://api.example.com/v1/items");
  await Uri.parse("http://localhost:8080/health");
  await Uri.parse("https://api.example.com/v1/items");
}

void weak() {
  var sessionToken = Random();
  var particleOffset = Random();
  print(sessionToken.hashCode + particleOffset.hashCode);
}

Future<void> shell(String name) async {
  await Process.run("ls $name", [], runInShell: true);
  await Process.run("ls", [name]);
}

Future<void> query(dynamic db, String user) async {
  await db.rawQuery("SELECT * FROM users WHERE name = '$user'");
  await db.rawQuery("SELECT * FROM users WHERE name = ?", [user]);
}

Future<void> store(dynamic prefs, String v) async {
  await prefs.setString("auth_token", v);
  await prefs.setString("theme_mode", v);
}

void web(dynamic controller) {
  controller.javascriptMode = JavascriptMode.unrestricted;
  controller.settings.allowFileAccessFromFileURLs = true;
}
EOF
  SEMGREP_JSON="$(semgrep --metrics=off --disable-version-check --no-git-ignore \
    --config "$DART_RULES" --json "$WORK_DIR/dartsrc" 2>/dev/null)"
  FIRED="$(jq -r '[.results[].check_id | split(".") | last] | unique | length' <<< "$SEMGREP_JSON")"
  TOTAL_RULES="$(yaml_query "$DART_RULES" '.rules | length')"
  assert_equals "every shipped Dart rule matches its vulnerable sample" "$TOTAL_RULES" "$FIRED"

  # The safe counterparts sit on known lines; a rule firing on them would make
  # the ruleset noise a team disables rather than a gate it trusts.
  HITS="$(jq -r '[.results[].start.line | tostring] | sort | join(" ")' <<< "$SEMGREP_JSON")"
  assert_true "the parameterised SQL query is not flagged" "! grep -qw '27' <<< '$HITS'"
  assert_true "the non-shell Process.run is not flagged" "! grep -qw '22' <<< '$HITS'"
  assert_true "the https:// URL is not flagged" "! grep -qw '11' <<< '$HITS'"
  assert_true "the loopback http:// URL is not flagged" "! grep -qw '10' <<< '$HITS'"
  assert_true "a non-security-named Random() is not flagged" "! grep -qw '16' <<< '$HITS'"
  assert_true "a non-sensitive SharedPreferences key is not flagged" "! grep -qw '33' <<< '$HITS'"
else
  skip "semgrep is not installed; rule validation and matching assertions skipped"
fi

# ---------------------------------------------------------------------------
echo ""
echo "--- 10. Cross-platform wiring ---"
# ---------------------------------------------------------------------------

# A stage added to one platform and forgotten on the other two leaves three
# files that are each valid YAML on their own, so nothing else in CI catches it.
for stage in 10-code-check 20-security 30-tests 35-management; do
  assert_true "GitLab: the $stage stage exists" \
    "[[ -f '$SCRIPTS_DIR/gitlab/dart/stages/$stage/dart.yaml' ]]"
  assert_true "Azure DevOps: the $stage stage exists" \
    "[[ -f '$SCRIPTS_DIR/azure-devops/dart/stages/$stage/dart.yaml' ]]"
done

for entry in dart-docker dart-library flutter-docker flutter-artifacts; do
  assert_true "GitLab: the $entry entry template exists" \
    "[[ -f '$SCRIPTS_DIR/gitlab/dart/$entry.yaml' ]]"
  assert_true "Azure DevOps: the $entry entry template exists" \
    "[[ -f '$SCRIPTS_DIR/azure-devops/dart/$entry.yaml' ]]"
done

for workflow in dart dart-docker dart-library flutter-artifacts; do
  assert_true "GitHub: the $workflow workflow exists" \
    "[[ -f '$SCRIPTS_DIR/.github/workflows/$workflow.yaml' ]]"
done

# `runs-on` is a HARD selector: GitHub matches it against the runner labels and
# never substitutes, so a job that hardcodes `ubuntu-latest` is rejected before it
# starts once an account's hosted minutes run out -- while a registered
# self-hosted runner sits idle, because nothing asked for it. A reusable workflow
# also validates its callers against its declared input list, so a consumer
# cannot work around the omission from outside; the only recourse is abandoning
# the workflow and re-declaring every job locally.
#
# Asserted on the PARSED document rather than by grep: a grep for the name would
# equally pass on a file that only mentions it in a comment. The reader keeps
# `on:` the key `on`, where YAML 1.1 -- and PyYAML, which read these before --
# takes it for the boolean `true`.
WF_DART="$SCRIPTS_DIR/.github/workflows/dart.yaml"
TESTS_ACTION="$SCRIPTS_DIR/github/dart/stages/30-tests/all/action.yaml"
for workflow in dart dart-docker dart-library flutter-artifacts; do
  assert_equals "GitHub: $workflow.yaml declares the runs_on input" \
    "yes" \
    "$(yaml_query "$SCRIPTS_DIR/.github/workflows/$workflow.yaml" \
      'if .on.workflow_call.inputs | has("runs_on") then "yes" else "no" end')"
  assert_equals "GitHub: $workflow.yaml pins no job to a hardcoded runner" \
    "" \
    "$(yaml_query "$SCRIPTS_DIR/.github/workflows/$workflow.yaml" \
      '[.jobs | to_entries[] | select(.value["runs-on"] // "" | tostring | contains("ubuntu-latest")) | .key] | sort | join(" ")')"
done

# A child workflow that declares `runs_on` but forgets to FORWARD it moves its own
# delivery jobs onto the chosen runner while every quality job it calls through
# `dart.yaml` stays on the hosted one -- half a migration, and green either way,
# so nothing reports it.
for workflow in dart-docker dart-library flutter-artifacts; do
  assert_equals "GitHub: $workflow.yaml forwards runs_on into the dart job" \
    "yes" \
    "$(yaml_query "$SCRIPTS_DIR/.github/workflows/$workflow.yaml" \
      'if .jobs.dart.with // {} | has("runs_on") then "yes" else "no" end')"
done

# KI-01: `tests > test:all` had no `timeout-minutes`, so a suite that stopped
# progressing held a self-hosted runner for GitHub's six hours while
# `flutter test --machine` printed nothing. It is bounded by an input with a
# default, so the bound cannot be dropped by a consumer that sets nothing, and
# every workflow composed on `dart.yaml` forwards the input, so a consumer of
# those can still widen it.
assert_equals "GitHub: dart.yaml declares test_timeout_minutes as a number defaulting to 60" \
  "number 60" \
  "$(yaml_query "$WF_DART" \
    '.on.workflow_call.inputs.test_timeout_minutes // {} | "\(.type) \(.default)"')"
assert_equals "GitHub: dart.yaml bounds tests > test:all by test_timeout_minutes" \
  "yes" \
  "$(yaml_query "$WF_DART" \
    'if .jobs["tests-test_all"]["timeout-minutes"] // "" | tostring | contains("inputs.test_timeout_minutes") then "yes" else "no" end')"
for workflow in dart-docker dart-library flutter-artifacts dart-cloudflare; do
  assert_equals "GitHub: $workflow.yaml forwards test_timeout_minutes into dart.yaml" \
    "yes" \
    "$(yaml_query "$SCRIPTS_DIR/.github/workflows/$workflow.yaml" \
      'if (.on.workflow_call.inputs | has("test_timeout_minutes"))
          and ([.jobs[] | select((.uses // "") | contains("/dart.yaml@"))
                | .with.test_timeout_minutes // "" | tostring | contains("inputs.test_timeout_minutes")] | any)
       then "yes" else "no" end')"
done

# `test_build_token` (#834): a credential the caller chooses for
# `test_build_command`, and for nothing else. Asserted on every link -- the
# optional secret on `dart.yaml` and each workflow composed on it, the forward
# into the build action, and the action handing it to the step that runs the
# command and to no other, since the steps before it run the whole dependency
# tree. A secret rather than an input, so it stays masked.
BUILD_ACTION="$SCRIPTS_DIR/github/dart/stages/30-tests/build/action.yaml"
assert_equals "GitHub: dart.yaml declares test_build_token as an optional secret" \
  "false" \
  "$(yaml_query "$WF_DART" '.on.workflow_call.secrets.test_build_token // {} | if has("required") then .required | tostring else "missing" end')"
assert_equals "GitHub: dart.yaml hands test_build_token to the 30-tests/build action" \
  "yes" \
  "$(yaml_query "$WF_DART" \
    'if .jobs["tests-test_build"].steps[0].with.build_token // "" | tostring | contains("secrets.test_build_token") then "yes" else "no" end')"
assert_equals "GitHub: dart.yaml hands test_build_token to no other job" \
  "tests-test_build" \
  "$(yaml_query "$WF_DART" \
    '[.jobs | to_entries[] | select(tostring | contains("secrets.test_build_token")) | .key] | join(" ")')"
assert_equals "GitHub: the 30-tests/build action exposes build_token as TEST_BUILD_TOKEN to the Build step alone" \
  "Build" \
  "$(yaml_query "$BUILD_ACTION" \
    '[.runs.steps[] | select(tostring | contains("inputs.build_token")) | .name] | join(" ")')"
assert_equals "GitHub: ...under the name TEST_BUILD_TOKEN" \
  "yes" \
  "$(yaml_query "$BUILD_ACTION" \
    'if [.runs.steps[] | select(.name == "Build") | .env.TEST_BUILD_TOKEN // "" | contains("inputs.build_token")] | any then "yes" else "no" end')"
for workflow in dart-docker dart-library flutter-artifacts dart-cloudflare; do
  assert_equals "GitHub: $workflow.yaml forwards test_build_token into dart.yaml" \
    "yes" \
    "$(yaml_query "$SCRIPTS_DIR/.github/workflows/$workflow.yaml" \
      'if (.on.workflow_call.secrets // {} | has("test_build_token"))
          and ([.jobs[] | select((.uses // "") | contains("/dart.yaml@"))
                | .secrets.test_build_token // "" | tostring | contains("secrets.test_build_token")] | any)
       then "yes" else "no" end')"
done

# The `30-tests/all` action declared `test_args` and `coverage_exclude` long
# before the reusable workflow exposed them, which made them unreachable: the
# workflow is the only entry point a GitHub consumer has. Assert the whole chain
# -- declared on `dart.yaml`, forwarded to the action, turned into the
# environment variable the runner and the converter actually read -- because a
# break at any one link leaves the other two looking correct.
for input in test_args coverage_exclude; do
  assert_equals "GitHub: dart.yaml declares the $input input" \
    "yes" \
    "$(yaml_query "$WF_DART" \
      'if .on.workflow_call.inputs | has($input) then "yes" else "no" end' --arg input "$input")"
  assert_equals "GitHub: dart.yaml forwards $input to the 30-tests/all action" \
    "yes" \
    "$(yaml_query "$WF_DART" \
      'if .jobs["tests-test_all"].steps[0].with // {} | has($input) then "yes" else "no" end' --arg input "$input")"
done

for pair in 'test_args:DART_TEST_ARGS' 'coverage_exclude:DART_COVERAGE_EXCLUDE' \
            'coverage_diff_base:DART_COVERAGE_DIFF_BASE'; do
  assert_equals "GitHub: the 30-tests/all action maps ${pair%%:*} onto ${pair##*:}" \
    "yes" \
    "$(yaml_query "$TESTS_ACTION" \
      '[.runs.steps[] | select(.env // {} | has($var))]
       | if length > 0 and (.[0].env[$var] | tostring | contains("inputs." + $input)) then "yes" else "no" end' \
      --arg var "${pair##*:}" --arg input "${pair%%:*}")"
done


# The pull request's base reaches the renderer the same way, but from the EVENT
# rather than from a consumer input: `github.event.pull_request.base.sha` on a
# pull request, empty on a push, and nothing a caller could usefully override.
assert_equals "GitHub: dart.yaml hands the pull request's base SHA to the 30-tests/all action" \
  "yes" \
  "$(yaml_query "$WF_DART" \
    'if .jobs["tests-test_all"].steps[0].with.coverage_diff_base // "" | tostring
        | contains("github.event.pull_request.base.sha") then "yes" else "no" end')"

# The comment is the parity the JavaScript pipelines already have, and every
# clause of the step is load-bearing: `always()` reports on a red suite, which
# is when the number matters most; the event guard keeps a push from trying to
# comment on a pull request that does not exist; the `hashFiles` guard keeps a
# project whose suite produced no tracefile from failing on a missing file
# rather than on the cause; and `continue-on-error` keeps a refused post -- a
# caller that granted no `pull-requests: write`, or a pull request from a fork,
# whose token is read-only whatever the caller grants -- a yellow step rather
# than a red test job, which is what makes the change additive for every
# existing consumer. The posting is a THIRD-PARTY action, so it is pinned like
# every other one -- test-supply-chain.sh holds that edge.
STICKY='[.jobs["tests-test_all"].steps[] | select(.uses // "" | startswith("marocchino/sticky-pull-request-comment@"))]'
assert_equals "GitHub: tests-test_all posts the coverage summary as a sticky pull-request comment" \
  "yes" \
  "$(yaml_query "$WF_DART" "$STICKY"'
      | if length == 1 and .[0].with.path == "build/reports/coverage.md"
           and (.[0].if // "" | contains("always()") and contains($event) and contains($guard))
        then "yes" else "no" end' \
    --arg event "github.event_name == 'pull_request'" --arg guard "hashFiles('build/reports/coverage.md')")"
assert_equals "GitHub: a refused comment (no grant, or a fork's read-only token) never fails tests-test_all" \
  "yes" \
  "$(yaml_query "$WF_DART" "$STICKY"' | if length > 0 and .[0]["continue-on-error"] == true then "yes" else "no" end')"
assert_equals "GitHub: tests-test_all writes the same summary to the job summary of every run" \
  "yes" \
  "$(yaml_query "$WF_DART" \
    '[.jobs["tests-test_all"].steps[] | select(.run // "" | contains("GITHUB_STEP_SUMMARY"))]
     | if length == 1 and (.[0].run | contains("build/reports/coverage.md"))
          and (.[0].if // "" | contains("always()") and contains($guard))
       then "yes" else "no" end' \
    --arg guard "hashFiles('build/reports/coverage.md')")"
# A consumer that grants no `pull-requests: write` sees the step fail by name.
# The footer is where every workflow here records what a caller must grant, so
# the requirement is asserted there rather than assumed.
assert_true "GitHub: dart.yaml's permissions note names pull-requests: write for the comment" \
  "grep -q \"^#   pull-requests: 'write' # tests-test_all\" '$SCRIPTS_DIR/.github/workflows/dart.yaml'"

# The Test Results check is the parity `go.yaml` and `yarn.yaml` have through the
# same action. `dart-json` over the FILTERED stream rather than `java-junit` over
# the JUnit, because `tojunit`'s class names are the runner's absolute path with
# the separators turned into dots; `always()` and the `hashFiles` guard as on
# the coverage steps; `continue-on-error` because a fork's token cannot create
# a check run whatever the caller grants.
assert_equals "GitHub: tests-test_all publishes the suite as a Test Results check from the filtered stream" \
  "yes" \
  "$(yaml_query "$WF_DART" \
    '[.jobs["tests-test_all"].steps[] | select(.uses // "" | startswith("dorny/test-reporter@"))]
     | (if length > 0 then .[0].with.reporter // "" else "" end) as $r
     | if length == 1 and ($r | startswith($open)) and ($r | contains("steps.tests.outputs.toolchain"))
          and ($r | contains($select)) and .[0].with.path == "build/reports/test-results.json"
          and (.[0].if // "" | contains("always()") and contains($guard))
          and .[0]["continue-on-error"] == true
       then "yes" else "no" end' \
    --arg open '${{' --arg select "== 'flutter' && 'flutter-json' || 'dart-json'" \
    --arg guard "hashFiles('build/reports/test-results.json')")"
assert_true "GitHub: dart.yaml's permissions note names checks: write for the Test Results check" \
  "grep -q \"^#   checks: 'write' # tests-test_all\" '$SCRIPTS_DIR/.github/workflows/dart.yaml'"

# THE ENFORCING HALF OF THE SAME CONTRACT. The two assertions above cover the
# footer NOTE -- what a caller must grant -- and a note is documentation. This
# covers the block that actually holds a token down.
#
# `tests-test_build` resolves and compiles the whole dependency tree, plus
# whatever a consumer passes as `test_build_command`, so it runs more
# third-party code than any other job here. Without a `permissions:` block of
# its own it runs with the CALLING job's scopes: measured on a consumer whose
# caller grants what `promote_release: true` requires, it held `Contents: write`
# and `Actions: write` -- a token that can push to the default branch and
# dispatch a workflow, on `pull_request` runs too.
#
# Asserted rather than reviewed because deleting those two lines has NO SYMPTOM:
# not a syntax error, not a lint failure, no red job. The pipeline stays green
# and the token silently widens back. That is the same reasoning
# `test-runner-cache-gating.sh` exists for, and why the rule is a test rather
# than a review habit. `test-workflow-composition.sh` cannot cover it: it emits
# `job-has-permissions` but consumes only `needs`, `environment` and `if`.
assert_equals "GitHub: tests-test_build is narrowed to contents: read" \
  '{"contents":"read"}' \
  "$(yaml_query "$WF_DART" '.jobs["tests-test_build"].permissions | tojson')"

# THE CONVERSE, and it is not symmetry for its own sake. `tests-test_all` needs
# `checks: write` and `pull-requests: write`, and a called workflow's job may
# never request MORE than its caller granted -- so hardcoding a block there
# turns every consumer that grants only `contents: read` into a hard
# permissions error instead of the degraded report that job is written for.
# The "restore consistency" edit that adds one is exactly what this catches.
assert_equals "GitHub: tests-test_all deliberately carries no permissions block" \
  "null" \
  "$(yaml_query "$WF_DART" '.jobs["tests-test_all"].permissions | tojson')"

# The reporter follows the toolchain the suite RAN under -- `dorny/test-reporter`
# reads a Flutter failure's real message and stack frame only under
# `flutter-json` -- and `inputs.toolchain` cannot supply it: it is `auto` for
# the consumers that matter. So the action resolves it before the tests, with
# the same `dart_detect_toolchain` every runner uses, and publishes it as an
# output the workflow reads by step id. Each link is asserted because a break
# at any one leaves the others looking correct and the check quietly reverting
# to the Dart parser.
assert_equals "GitHub: the 30-tests/all step carries the id its toolchain output is read by" \
  "tests" \
  "$(yaml_query "$WF_DART" '.jobs["tests-test_all"].steps[0].id // ""')"
assert_equals "GitHub: the 30-tests/all action publishes the resolved toolchain as an output" \
  "yes" \
  "$(yaml_query "$TESTS_ACTION" \
    'if .outputs.toolchain.value // "" | contains("steps.toolchain.outputs.toolchain") then "yes" else "no" end')"
assert_equals "GitHub: the toolchain is resolved BEFORE the tests, from the input, by dart_detect_toolchain" \
  "yes" \
  "$(yaml_query "$TESTS_ACTION" \
    '.runs.steps as $s
     | ([$s[] | .id] | index("toolchain")) as $t
     | ([$s[] | .name] | index("Run tests with coverage")) as $r
     | if $t != null and $r != null and $t < $r
          and ($s[$t].env.DART_TOOLCHAIN // "" | contains("inputs.toolchain"))
          and ($s[$t].run // "" | contains("dart_detect_toolchain") and contains("GITHUB_OUTPUT"))
       then "yes" else "no" end')"

# The output is the resolution sections 2 to 4 asserted on the argv, run the
# way the step runs it: sourced `common.sh`, then `dart_detect_toolchain`.
resolve_toolchain() {
  local project="$1"
  shift
  (cd "$project" && hermetic "$@" SCRIPTS_DIR="$SCRIPTS_DIR" \
    bash -c '. "$SCRIPTS_DIR/global/scripts/languages/dart/common.sh" && dart_detect_toolchain')
}
TC_FLUTTER="$(make_project toolchainflutter flutter)"
TC_DART="$(make_project toolchaindart dart)"
assert_equals "toolchain output: a Flutter pubspec resolves to flutter" \
  "flutter" "$(resolve_toolchain "$TC_FLUTTER" DART_TOOLCHAIN=auto)"
assert_equals "toolchain output: a pure Dart pubspec resolves to dart" \
  "dart" "$(resolve_toolchain "$TC_DART" DART_TOOLCHAIN=auto)"
assert_equals "toolchain output: an explicit toolchain wins over the pubspec" \
  "dart" "$(resolve_toolchain "$TC_FLUTTER" DART_TOOLCHAIN=dart)"

for action in 10-code-check/format 10-code-check/analyze 10-code-check/unused \
              20-security/osv-scanner 30-tests/all \
              40-delivery/build 40-delivery/publish; do
  assert_true "GitHub: the $action composite action exists" \
    "[[ -f '$SCRIPTS_DIR/github/dart/stages/$action/action.yaml' ]]"
done

# `upload-artifact` splits its `path` input on NEWLINES. A quoted multi-line YAML
# scalar folds into one space-separated line, so several patterns written that way
# arrive as a single glob containing spaces and match nothing -- and with
# `if-no-files-found: warn` the job still goes green, publishing an empty artifact.
# Assert on the PARSED value, since both spellings look identical in the source.
assert_equals "the build action's artifact path stays newline-separated (not YAML-folded)" \
  "4" \
  "$(yaml_query "$SCRIPTS_DIR/github/dart/stages/40-delivery/build/action.yaml" \
    '[.runs.steps[] | select(.uses // "" | startswith("actions/upload-artifact"))][0].with.path
     | split("\n") | map(select(test("[^ \t]"))) | length')"

# Every `run.sh` path referenced by any Dart template must exist. A renamed
# script is otherwise discovered only when the job runs.
MISSING=""
while IFS= read -r referenced; do
  [[ -f "$SCRIPTS_DIR/$referenced" ]] || MISSING="$MISSING $referenced"
done < <(grep -rhoE 'global/scripts/languages/dart/[a-z-]+/run\.sh' \
  "$SCRIPTS_DIR/gitlab/dart" "$SCRIPTS_DIR/azure-devops/dart" \
  "$SCRIPTS_DIR/github/dart" "$SCRIPTS_DIR/makefiles/dart.mk" 2>/dev/null | sort -u)
assert_equals "every dart run.sh referenced by a template exists" "" "$MISSING"

# Each platform must reach every runner, or a stage silently does less there.
for runner in format analyze unused test sca build publish; do
  for platform in gitlab/dart azure-devops/dart github/dart; do
    assert_true "$platform references the $runner runner" \
      "grep -rq 'languages/dart/$runner/run.sh' '$SCRIPTS_DIR/$platform'"
  done
done

# No SBOM generator is asserted: pub has no native CycloneDX generator, so the
# BOM was produced by Trivy, which has been removed from this repository. The
# assertion below is the inverse -- nothing may reference the deleted runner.
for platform in gitlab/dart azure-devops/dart github/dart; do
  assert_true "$platform does NOT reference the removed cyclonedx runner" \
    "! grep -rq 'languages/dart/cyclonedx/run.sh' '$SCRIPTS_DIR/$platform'"
done

# ---------------------------------------------------------------------------
echo ""
echo "--- 11. Makefile fragment ---"
# ---------------------------------------------------------------------------

assert_true "makefiles/dart.mk exists" "[[ -f '$SCRIPTS_DIR/makefiles/dart.mk' ]]"
assert_true "dart.mk sets SEMGREP_LANGUAGE=dart" \
  "grep -qE '^SEMGREP_LANGUAGE \?= dart' '$SCRIPTS_DIR/makefiles/dart.mk'"

if command -v make > /dev/null 2>&1; then
  MK_PROJECT="$(make_project mkproj dart)"
  cat > "$MK_PROJECT/Makefile" <<EOF
SCRIPTS_DIR ?= $SCRIPTS_DIR
-include \$(SCRIPTS_DIR)/makefiles/common.mk
-include \$(SCRIPTS_DIR)/makefiles/dart.mk
EOF
  MK_OUT="$( (cd "$MK_PROJECT" && make -n sast 2>&1) || true )"
  assert_true "make sast skips CodeQL on a Dart project" \
    "grep -q 'skipping CodeQL' <<< \"\$MK_OUT\""
  assert_true "make sast runs Semgrep with the dart language" \
    "grep -q 'semgrep/run.sh \"dart\"' <<< \"\$MK_OUT\""
  assert_true "make sast includes the Dart-native SCA" \
    "grep -q 'languages/dart/sca/run.sh' <<< \"\$MK_OUT\""
  # Redefining a target that already has a recipe emits "overriding recipe for
  # target"; appending to a prerequisite-only rule (which is what `sast` is)
  # does not. This case keeps the fragment on the quiet side of that line.
  assert_true "including dart.mk after common.mk emits no make warning" \
    "! grep -qi 'overriding recipe' <<< \"\$MK_OUT\""

  # The same guard must NOT disable CodeQL for languages that do support it.
  cat > "$MK_PROJECT/Makefile.py" <<EOF
SCRIPTS_DIR ?= $SCRIPTS_DIR
-include \$(SCRIPTS_DIR)/makefiles/common.mk
-include \$(SCRIPTS_DIR)/makefiles/python.mk
EOF
  PY_OUT="$( (cd "$MK_PROJECT" && make -f Makefile.py -n codeql 2>&1) || true )"
  assert_true "a Python project still runs CodeQL (the guard is language-scoped)" \
    "grep -q 'codeql/run.sh \"python\"' <<< \"\$PY_OUT\""
else
  skip "make is not installed; Makefile fragment assertions skipped"
fi

# ---------------------------------------------------------------------------
echo ""
echo "--- 12. YAML validity of every Dart template ---"
# ---------------------------------------------------------------------------

# GitLab's `!reference` and every other custom tag parse as plain values, as the
# platforms read them; the examples' own `.github/` workflows are included.
YAML_FILES=0
YAML_ERRORS=""
while IFS= read -r template; do
  YAML_FILES=$((YAML_FILES + 1))
  "$DP" yaml "$template" > /dev/null 2>&1 || YAML_ERRORS="$YAML_ERRORS $template"
done < <({
  find "$SCRIPTS_DIR/gitlab/dart" "$SCRIPTS_DIR/azure-devops/dart" "$SCRIPTS_DIR/github/dart" \
    "$SCRIPTS_DIR/.docs/examples/github-flutter-artifacts" -name '*.yaml'
  find "$SCRIPTS_DIR/.github/workflows" -maxdepth 1 \( -name 'dart*.yaml' -o -name 'flutter*.yaml' \)
  find "$SCRIPTS_DIR/global/scripts/tools/semgrep/rules" -maxdepth 1 -name '*.yaml'
  find "$SCRIPTS_DIR/.docs/examples/gitlab-dart-library" -maxdepth 1 -name '*.yml'
} | LC_ALL=C sort -u)
assert_true "the YAML sweep found the templates it checks" "[[ $YAML_FILES -ge 30 ]]"
assert_equals "every Dart template and example is valid YAML" "" "$YAML_ERRORS"

# ---------------------------------------------------------------------------
echo ""
echo "--- 13. A pinned FLUTTER_VERSION is the Flutter every later step runs ---"
# ---------------------------------------------------------------------------

# Every case above runs under DART_DRY_RUN, which skips the SDK entirely. These
# drive `dart_ensure_sdk` for real, and still offline: fixture SDKs whose
# `flutter` answers `--version --machine` and nothing else, release archives of
# them with a manifest carrying their digests, and a `curl` that serves both
# from disk and records every URL it is asked for. Each case runs under a HOME of
# its own, and the PATH holds no directory with a `flutter` or a `dart` in it, so
# a developer's own SDK cannot change the verdict.
if command -v xz > /dev/null 2>&1 && command -v sha256sum > /dev/null 2>&1; then
  # Physical, because a `flutter` found on PATH is reported by its physical root.
  PIN_DIR="$(cd -P "$WORK_DIR" && pwd -P)/pin" || exit 1
  PIN_STUBS="$PIN_DIR/stubs"
  PIN_RELEASES="$PIN_DIR/releases"
  mkdir -p "$PIN_STUBS" "$PIN_RELEASES"

  # The launcher every fixture SDK carries: `--version --machine` prints the
  # `.machine.json` beside it, found through links the way the real launcher
  # finds its own root; anything else succeeds and does nothing.
  cat > "$PIN_DIR/launcher" <<'EOF'
#!/usr/bin/env sh
self="$0"
while [ -L "$self" ]; do
  link="$(readlink "$self")"
  case "$link" in
    /*) self="$link" ;;
    *) self="${self%/*}/$link" ;;
  esac
done
if [ "$1" = "--version" ] && [ "$2" = "--machine" ]; then
  exec cat "${self%/*}/.machine.json"
fi
exit 0
EOF

  # fake_flutter_sdk <root> <version> [json|legacy|machine|unreadable]
  #
  # A Flutter SDK as far as these scripts can tell -- `bin/flutter`, `bin/dart`,
  # `packages/flutter_tools` -- recording <version> the way the layout says:
  #   json        `bin/cache/flutter.version.json`, as current SDKs and their archives do
  #   legacy      a root `version` file, as SDKs before that did
  #   machine     no file: only `flutter --version --machine` says, as for a checkout never run
  #   unreadable  no file, and `flutter --version --machine` fails
  fake_flutter_sdk() {
    local root="$1" version="$2" layout="${3:-json}"
    mkdir -p "$root/bin/cache" "$root/packages/flutter_tools"
    cp "$PIN_DIR/launcher" "$root/bin/flutter"
    printf '#!/usr/bin/env sh\nexit 0\n' > "$root/bin/dart"
    chmod +x "$root/bin/flutter" "$root/bin/dart"
    case "$layout" in
      json)
        printf '{\n  "frameworkVersion": "%s",\n  "channel": "stable"\n}\n' "$version" \
          > "$root/bin/cache/flutter.version.json"
        ;;
      legacy) printf '%s\n' "$version" > "$root/version" ;;
      *) ;;
    esac
    if [[ "$layout" != "unreadable" ]]; then
      printf '{\n  "frameworkVersion": "%s",\n  "channel": "stable",\n  "flutterRoot": "%s"\n}\n' \
        "$version" "$root" > "$root/bin/.machine.json"
    fi
  }

  # The release archive of a fixture Flutter <version>, under both names
  # `dart_resolve_flutter_archive` composes (x64 and arm64), so the suite runs on
  # either architecture.
  make_release() {
    local version="$1"
    fake_flutter_sdk "$PIN_DIR/build/$version/flutter" "$version" json
    tar -cJf "$PIN_RELEASES/flutter_linux_${version}-stable.tar.xz" -C "$PIN_DIR/build/$version" flutter
    cp "$PIN_RELEASES/flutter_linux_${version}-stable.tar.xz" \
      "$PIN_RELEASES/flutter_linux_arm64_${version}-stable.tar.xz"
  }
  for version in 3.47.0 3.50.1 3.50.2; do
    make_release "$version"
  done
  # Two releases that are not what they say: 3.49.9 is not an archive at all,
  # and 3.49.8 unpacks a Flutter that reports 3.47.0. The manifest below
  # publishes the digest of what is served, so both pass the download check and
  # are caught only after it.
  for name in flutter_linux_3.49.9-stable.tar.xz flutter_linux_arm64_3.49.9-stable.tar.xz; do
    printf 'not an archive\n' > "$PIN_RELEASES/$name"
  done
  for name in flutter_linux_3.49.8-stable.tar.xz flutter_linux_arm64_3.49.8-stable.tar.xz; do
    cp "$PIN_RELEASES/flutter_linux_3.47.0-stable.tar.xz" "$PIN_RELEASES/$name"
  done

  # `releases_linux.json` as Google publishes it: every archive with its sha256,
  # and 3.50.2 as the current stable release.
  for archive in "$PIN_RELEASES"/flutter_linux_*.tar.xz; do
    name="${archive##*/}"
    version="${name#flutter_linux_}"
    arch="x64"
    if [[ "$version" == arm64_* ]]; then
      arch="arm64"
      version="${version#arm64_}"
    fi
    version="${version%-stable.tar.xz}"
    jq -n --arg archive "stable/linux/$name" --arg version "$version" --arg arch "$arch" \
      --arg sha "$(sha256sum "$archive" | cut -d' ' -f1)" \
      '{hash: ("hash-" + $version), channel: "stable", version: $version, dart_sdk_arch: $arch,
        archive: $archive, sha256: $sha}'
  done | jq -s '{current_release: {stable: "hash-3.50.2"}, releases: .}' \
    > "$PIN_RELEASES/releases_linux.json"

  # `curl` as the SDK install calls it: serves a release or the manifest from
  # disk, `-o` or stdout, and records the URL; a name it does not hold is a 404,
  # which `curl -f` reports as exit 22. PIN_CURL_DELAY holds every transfer, so
  # jobs started together are all downloading at once.
  cat > "$PIN_STUBS/curl" <<'EOF'
#!/usr/bin/env sh
out=""
url=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift ;;
    https://*) url="$1" ;;
  esac
  shift
done
printf '%s\n' "$url" >> "$PIN_CURL_LOG"
src="$PIN_RELEASES/${url##*/}"
[ -f "$src" ] || exit 22
sleep "${PIN_CURL_DELAY:-0}"
if [ -n "$out" ]; then
  cat "$src" > "$out"
else
  cat "$src"
fi
EOF
  chmod +x "$PIN_STUBS/curl"

  # The suite's PATH less every directory that holds a `flutter` or a `dart`
  # (`~/.local/bin` on a developer's machine), behind the stub `curl`.
  PIN_PATH="$PIN_STUBS"
  IFS=: read -r -a PIN_ENTRIES <<< "$HERMETIC_PATH"
  for entry in "${PIN_ENTRIES[@]}"; do
    if [[ -n "$entry" && ! -e "$entry/flutter" && ! -e "$entry/dart" ]]; then
      PIN_PATH="$PIN_PATH:$entry"
    fi
  done

  PIN_PROJECT="$(make_project pinapp flutter)"

  # pin_job <home> [VAR=value...]
  #
  # One CI step's worth of `dart_ensure_sdk` in the Flutter fixture project,
  # under <home>, with PIN_EXTRA_PATH (a runner's own SDK, say) ahead of the PATH
  # above. Prints `status=`, then the `flutter` and `dart` it leaves first on
  # PATH and the version that `flutter` reports -- what every later command of
  # the step runs, read with nothing but `sed` so the verdict depends on no
  # helper of the code under test. The log goes to PIN_LOG (default
  # <home>/ensure.log), every URL fetched to <home>/curl.log.
  pin_job() {
    local home="$1"
    shift
    mkdir -p "$home"
    : >> "$home/curl.log"
    (
      cd "$PIN_PROJECT" || exit 1
      status=0
      hermetic env -u GITHUB_PATH -u TF_BUILD -u CI HOME="$home" \
        PATH="${PIN_EXTRA_PATH:+$PIN_EXTRA_PATH:}$PIN_PATH" PIN_RELEASES="$PIN_RELEASES" \
        PIN_CURL_LOG="$home/curl.log" PIN_LOG="$home/ensure.log" "$@" \
        sh -c '
          . "$SCRIPTS_DIR/global/scripts/languages/dart/common.sh"
          dart_ensure_sdk > "$PIN_LOG" 2>&1
          echo "flutter=$(command -v flutter)"
          echo "dart=$(command -v dart)"
          echo "runs=$(flutter --version --machine 2> /dev/null \
            | sed -n "s/^.*\"frameworkVersion\": \"\([^\"]*\)\".*\$/\1/p")"
        ' || status=$?
      echo "status=$status"
    )
  }

  # publish_job <home> [VAR=value...]: `dart_ensure_sdk` and then
  # `dart_publish_sdk_path`, as a setup step runs them; prints what the second
  # wrote to stdout, the channel Azure DevOps reads.
  publish_job() {
    local home="$1"
    shift
    mkdir -p "$home"
    (
      cd "$PIN_PROJECT" || exit 1
      hermetic env -u GITHUB_PATH -u TF_BUILD -u CI HOME="$home" PATH="$PIN_PATH" \
        PIN_RELEASES="$PIN_RELEASES" PIN_CURL_LOG="$home/curl.log" "$@" \
        sh -c '
          . "$SCRIPTS_DIR/global/scripts/languages/dart/common.sh"
          dart_ensure_sdk > "$HOME/publish.log" 2>&1
          dart_publish_sdk_path
        ' || true
    )
  }

  # field <name> <output>: the value of a `name=value` line a job printed
  field() { sed -n "s/^$1=//p" <<< "$2"; }

  # reports <flutter>: the version a fixture `flutter` reports, read with `sed`
  # alone, as `pin_job` reads it
  reports() { "$1" --version --machine 2> /dev/null | sed -n 's/^.*"frameworkVersion": "\([^"]*\)".*$/\1/p'; }

  # fingerprint <dir>: changes when anything under <dir> is added, removed,
  # renamed or rewritten
  fingerprint() {
    { find "$1" -print | LC_ALL=C sort; find "$1" -type f -exec cksum {} + | LC_ALL=C sort; } | cksum
  }

  # version_of <sdk-root>: what `dart_flutter_sdk_version` reads there
  version_of() {
    hermetic env PATH="$PIN_PATH" sh -c \
      '. "$SCRIPTS_DIR/global/scripts/languages/dart/common.sh" && dart_flutter_sdk_version "$1"' sh "$1"
  }

  # stale_host <home>: a self-hosted runner's HOME after an earlier pin -- 3.47.0
  # unpacked at `~/.local/share/flutter` and linked from `~/.local/bin`, which the
  # scripts put on PATH. The state of the runners that built with an older
  # Flutter whatever FLUTTER_VERSION said.
  stale_host() {
    fake_flutter_sdk "$1/.local/share/flutter" 3.47.0 json
    mkdir -p "$1/.local/bin"
    ln -s "$1/.local/share/flutter/bin/flutter" "$1/.local/bin/flutter"
    ln -s "$1/.local/share/flutter/bin/dart" "$1/.local/bin/dart"
  }

  echo "  (the pin)"
  # given
  for value in 3.50.1 3.51.0-0.3.pre; do
    # when
    PIN="$(hermetic env FLUTTER_VERSION="$value" sh -c \
      '. "$SCRIPTS_DIR/global/scripts/languages/dart/common.sh" && dart_flutter_pin || echo "(none)"')"
    # then
    assert_equals "FLUTTER_VERSION=$value pins $value" "$value" "$PIN"
  done
  # given: values that name no exact version, two of which would climb out of the install root
  for value in '' stable latest 3.50 v1.12.13+hotfix.9 ../3.50.1 '3.50.1/../../x' '3.50.1 '; do
    # when
    PIN="$(hermetic env FLUTTER_VERSION="$value" sh -c \
      '. "$SCRIPTS_DIR/global/scripts/languages/dart/common.sh" && dart_flutter_pin || echo "(none)"')"
    # then
    assert_equals "FLUTTER_VERSION='$value' pins nothing" "(none)" "$PIN"
  done

  echo "  (reading an SDK's version)"
  # given: SDKs of 3.50.1 recording it every way one does, and one that cannot
  for layout in json legacy machine unreadable; do
    fake_flutter_sdk "$PIN_DIR/layout-$layout" 3.50.1 "$layout"
  done
  fake_flutter_sdk "$PIN_DIR/layout-minified" 3.50.1 unreadable
  printf '{"frameworkVersion":"3.50.1","channel":"stable"}' \
    > "$PIN_DIR/layout-minified/bin/cache/flutter.version.json"
  # when
  VERSION_JSON="$(version_of "$PIN_DIR/layout-json")"
  VERSION_MINIFIED="$(version_of "$PIN_DIR/layout-minified")"
  VERSION_LEGACY="$(version_of "$PIN_DIR/layout-legacy")"
  VERSION_MACHINE="$(version_of "$PIN_DIR/layout-machine")"
  VERSION_UNREADABLE="$(version_of "$PIN_DIR/layout-unreadable")"

  # then
  assert_equals "version: read from bin/cache/flutter.version.json" "3.50.1" "$VERSION_JSON"
  assert_equals "version: read from a one-line flutter.version.json" "3.50.1" "$VERSION_MINIFIED"
  assert_equals "version: read from an older SDK's root version file" "3.50.1" "$VERSION_LEGACY"
  assert_equals "version: asked of flutter --version --machine when no file records it" \
    "3.50.1" "$VERSION_MACHINE"
  assert_equals "version: nothing when no file records it and flutter cannot say" "" "$VERSION_UNREADABLE"

  echo "  (a runner whose ~/.local/bin links another Flutter -- the defect)"
  # given
  HOME_STALE="$PIN_DIR/home-stale"
  stale_host "$HOME_STALE"
  STALE_SDK="$HOME_STALE/.local/share/flutter"
  PINNED_SDK="$HOME_STALE/.local/share/flutter-versions/3.50.1"
  STALE_BEFORE="$(fingerprint "$STALE_SDK")"

  # when
  OUT="$(pin_job "$HOME_STALE" FLUTTER_VERSION=3.50.1)"

  # then
  assert_equals "pinned: the step succeeds" "0" "$(field status "$OUT")"
  assert_equals "pinned: every later command runs the pinned Flutter, not the 3.47.0 on PATH" \
    "3.50.1" "$(field runs "$OUT")"
  assert_equals "pinned: flutter resolves to the pinned SDK, installed beside the stale one" \
    "$PINNED_SDK/bin/flutter" "$(field flutter "$OUT")"
  assert_equals "pinned: dart is the pinned SDK's own, not the stale ~/.local/bin/dart" \
    "$PINNED_SDK/bin/dart" "$(field dart "$OUT")"
  assert_true "pinned: one line names the version found, the pin and where the pin is installed" \
    "grep -qxF 'FLUTTER_VERSION is 3.50.1, but the Flutter at $STALE_SDK is 3.47.0; this job uses Flutter 3.50.1 from $PINNED_SDK.' '$HOME_STALE/ensure.log'"
  assert_equals "pinned: the pinned release is downloaded once" \
    "1" "$(grep -c 'flutter_linux_\(arm64_\)\{0,1\}3\.50\.1-stable\.tar\.xz$' "$HOME_STALE/curl.log" || true)"
  assert_true "pinned: ...and checked against the digest the release manifest publishes" \
    "grep -q 'Checksum OK' '$HOME_STALE/ensure.log'"
  assert_equals "pinned: the stale SDK is left byte for byte, since another job may be running it" \
    "$STALE_BEFORE" "$(fingerprint "$STALE_SDK")"
  assert_equals "pinned: ~/.local/bin/flutter still links the stale SDK, for the jobs running through it" \
    "$STALE_SDK/bin/flutter" "$(readlink "$HOME_STALE/.local/bin/flutter")"
  assert_equals "pinned: nothing is left of the download or the unpack but the SDK" \
    "3.50.1" "$(ls -A "$HOME_STALE/.local/share/flutter-versions")"

  # given: the same host, where that job installed 3.50.1 beside the stale SDK
  : > "$HOME_STALE/curl.log"

  # when
  OUT="$(pin_job "$HOME_STALE" FLUTTER_VERSION=3.50.1)"

  # then
  assert_equals "pinned, the next job: runs 3.50.1" "3.50.1" "$(field runs "$OUT")"
  assert_equals "pinned, the next job: from the SDK installed beside the stale one" \
    "$PINNED_SDK/bin/flutter" "$(field flutter "$OUT")"
  assert_equals "pinned, the next job: downloads nothing" "" "$(cat "$HOME_STALE/curl.log")"
  assert_true "pinned, the next job: still says the Flutter on PATH is not the pin" \
    "grep -qF 'but the Flutter at $STALE_SDK is 3.47.0; this job uses Flutter 3.50.1 from $PINNED_SDK.' '$HOME_STALE/ensure.log'"

  echo "  (a Flutter on PATH that is the pin, or is somebody else's)"
  # given: a runner whose own Flutter, outside HOME like /opt/flutter, is the pinned version
  RUNNER_SDK="$PIN_DIR/runner-sdk-3.50.1"
  fake_flutter_sdk "$RUNNER_SDK" 3.50.1 json
  HOME_MATCH="$PIN_DIR/home-match"

  # when
  OUT="$(PIN_EXTRA_PATH="$RUNNER_SDK/bin" pin_job "$HOME_MATCH" FLUTTER_VERSION=3.50.1)"

  # then
  assert_equals "pin met on PATH: runs 3.50.1" "3.50.1" "$(field runs "$OUT")"
  assert_equals "pin met on PATH: from the runner's own SDK" "$RUNNER_SDK/bin/flutter" "$(field flutter "$OUT")"
  assert_equals "pin met on PATH: downloads nothing" "" "$(cat "$HOME_MATCH/curl.log")"
  assert_true "pin met on PATH: installs nothing" "[[ ! -e '$HOME_MATCH/.local/share/flutter-versions' ]]"
  assert_true "pin met on PATH: says which Flutter it uses" \
    "grep -qxF 'Using Flutter 3.50.1 from $RUNNER_SDK (FLUTTER_VERSION).' '$HOME_MATCH/ensure.log'"

  # given: a version manager's shim on PATH -- not an SDK's own launcher, so
  # only `flutter --version --machine` can say what it runs, and from where --
  # running that same 3.50.1
  SHIM_DIR="$PIN_DIR/shims"
  mkdir -p "$SHIM_DIR"
  printf '#!/usr/bin/env sh\nexec "%s/bin/flutter" "$@"\n' "$RUNNER_SDK" > "$SHIM_DIR/flutter"
  chmod +x "$SHIM_DIR/flutter"
  HOME_SHIM="$PIN_DIR/home-shim"

  # when
  OUT="$(PIN_EXTRA_PATH="$SHIM_DIR" pin_job "$HOME_SHIM" FLUTTER_VERSION=3.50.1)"

  # then
  assert_equals "a shim that runs the pin: runs 3.50.1" "3.50.1" "$(field runs "$OUT")"
  assert_equals "a shim that runs the pin: the SDK it reports is put first, so a re-pointed shim cannot move the job" \
    "$RUNNER_SDK/bin/flutter" "$(field flutter "$OUT")"
  assert_equals "a shim that runs the pin: downloads nothing" "" "$(cat "$HOME_SHIM/curl.log")"

  # given: a runner whose own Flutter is 3.47.0, read-only as an install by somebody else is
  FOREIGN_SDK="$PIN_DIR/runner-sdk-3.47.0"
  fake_flutter_sdk "$FOREIGN_SDK" 3.47.0 json
  chmod -R a-w "$FOREIGN_SDK"
  FOREIGN_BEFORE="$(fingerprint "$FOREIGN_SDK")"
  HOME_FOREIGN="$PIN_DIR/home-foreign"

  # when
  OUT="$(PIN_EXTRA_PATH="$FOREIGN_SDK/bin" pin_job "$HOME_FOREIGN" FLUTTER_VERSION=3.50.1)"
  chmod -R u+w "$FOREIGN_SDK"

  # then
  assert_equals "somebody else's Flutter: the job runs the pinned 3.50.1" "3.50.1" "$(field runs "$OUT")"
  assert_equals "somebody else's Flutter: through the pinned SDK, put ahead of it on PATH" \
    "$HOME_FOREIGN/.local/share/flutter-versions/3.50.1/bin/flutter" "$(field flutter "$OUT")"
  assert_equals "somebody else's Flutter: is left byte for byte" "$FOREIGN_BEFORE" "$(fingerprint "$FOREIGN_SDK")"
  assert_true "somebody else's Flutter: the line names it and its version" \
    "grep -qF 'but the Flutter at $FOREIGN_SDK is 3.47.0;' '$HOME_FOREIGN/ensure.log'"
  assert_true "somebody else's Flutter: no ~/.local/bin link is written while a flutter is on PATH" \
    "[[ ! -e '$HOME_FOREIGN/.local/bin/flutter' && ! -L '$HOME_FOREIGN/.local/bin/flutter' ]]"

  # given: a runner whose own Flutter cannot say which version it is
  HOME_UNREADABLE="$PIN_DIR/home-unreadable"

  # when
  OUT="$(PIN_EXTRA_PATH="$PIN_DIR/layout-unreadable/bin" pin_job "$HOME_UNREADABLE" FLUTTER_VERSION=3.50.1)"

  # then
  assert_equals "an unreadable version is not the pin: the pinned 3.50.1 is installed and run" \
    "3.50.1" "$(field runs "$OUT")"
  assert_true "an unreadable version is not the pin: the line says so" \
    "grep -qF 'but the Flutter at $PIN_DIR/layout-unreadable is of a version that cannot be read;' '$HOME_UNREADABLE/ensure.log'"

  echo "  (no pin: today's behaviour)"
  # given: a stale host, and no FLUTTER_VERSION
  HOME_UNPINNED="$PIN_DIR/home-unpinned"
  stale_host "$HOME_UNPINNED"

  # when
  OUT="$(pin_job "$HOME_UNPINNED")"

  # then
  assert_equals "unpinned: the Flutter already on PATH is used, whatever its version" \
    "3.47.0" "$(field runs "$OUT")"
  assert_equals "unpinned: through PATH as it was" "$HOME_UNPINNED/.local/bin/flutter" "$(field flutter "$OUT")"
  assert_equals "unpinned: downloads nothing" "" "$(cat "$HOME_UNPINNED/curl.log")"
  assert_true "unpinned: installs nothing" "[[ ! -e '$HOME_UNPINNED/.local/share/flutter-versions' ]]"

  # given: a machine with no Flutter anywhere, and no FLUTTER_VERSION
  HOME_BARE="$PIN_DIR/home-bare"

  # when
  OUT="$(pin_job "$HOME_BARE")"

  # then
  assert_equals "unpinned, bare machine: the current stable release is installed and run" \
    "3.50.2" "$(field runs "$OUT")"
  assert_equals "unpinned, bare machine: unpacked at ~/.local/share/flutter, as it always was" \
    "3.50.2" "$(reports "$HOME_BARE/.local/share/flutter/bin/flutter")"
  assert_equals "unpinned, bare machine: linked from ~/.local/bin, as it always was" \
    "$HOME_BARE/.local/share/flutter/bin/flutter" "$(readlink "$HOME_BARE/.local/bin/flutter")"
  assert_true "unpinned, bare machine: nothing is unpacked beside it" \
    "[[ ! -e '$HOME_BARE/.local/share/flutter-versions' ]]"

  # given: no FLUTTER_VERSION, and at ~/.local/share/flutter what an unpack that
  # died half way leaves -- no runnable `flutter`, the link to it leading nowhere
  HOME_HALF="$PIN_DIR/home-half"
  mkdir -p "$HOME_HALF/.local/share/flutter/bin/cache" "$HOME_HALF/.local/bin"
  printf 'partial\n' > "$HOME_HALF/.local/share/flutter/bin/cache/partial"
  ln -s "$HOME_HALF/.local/share/flutter/bin/flutter" "$HOME_HALF/.local/bin/flutter"
  HALF_BEFORE="$(fingerprint "$HOME_HALF/.local/share/flutter")"

  # when
  OUT="$(pin_job "$HOME_HALF")"

  # then
  assert_equals "unpinned, half an SDK in place: the current release is installed and run" \
    "3.50.2" "$(field runs "$OUT")"
  assert_equals "unpinned, half an SDK in place: beside it, under its own version" \
    "$HOME_HALF/.local/share/flutter-versions/3.50.2/bin/flutter" "$(field flutter "$OUT")"
  assert_equals "unpinned, half an SDK in place: what is there is no longer deleted, in case a job is writing it" \
    "$HALF_BEFORE" "$(fingerprint "$HOME_HALF/.local/share/flutter")"
  assert_equals "unpinned, half an SDK in place: the link that led nowhere now leads the next job to the new SDK" \
    "$HOME_HALF/.local/share/flutter-versions/3.50.2/bin/flutter" "$(readlink "$HOME_HALF/.local/bin/flutter")"

  echo "  (a download that is not the SDK it names)"
  # given: a bare host, and a pinned release whose download is not an archive
  HOME_GARBAGE="$PIN_DIR/home-garbage"

  # when
  OUT="$(pin_job "$HOME_GARBAGE" FLUTTER_VERSION=3.49.9)"

  # then
  assert_equals "a download that does not unpack: the step fails" "1" "$(field status "$OUT")"
  assert_true "a download that does not unpack: says so" \
    "grep -q 'flutter_linux_\(arm64_\)\{0,1\}3\.49\.9-stable\.tar\.xz did not unpack into a Flutter SDK' '$HOME_GARBAGE/ensure.log'"
  assert_equals "a download that does not unpack: leaves nothing behind" \
    "" "$(ls -A "$HOME_GARBAGE/.local/share/flutter-versions" 2> /dev/null)"

  # given: a bare host, and a pinned release that unpacks a Flutter of another version
  HOME_MISLABELLED="$PIN_DIR/home-mislabelled"

  # when
  OUT="$(pin_job "$HOME_MISLABELLED" FLUTTER_VERSION=3.49.8)"

  # then
  assert_equals "an archive whose SDK reports another version: the step fails" "1" "$(field status "$OUT")"
  assert_true "an archive whose SDK reports another version: names both" \
    "grep -q 'unpacked Flutter 3.47.0, not 3.49.8\.' '$HOME_MISLABELLED/ensure.log'"
  assert_equals "an archive whose SDK reports another version: places nothing" \
    "" "$(ls -A "$HOME_MISLABELLED/.local/share/flutter-versions" 2> /dev/null)"

  # given: stale hosts, and a FLUTTER_VERSION that names no exact version
  for value in 3.50 stable ../../3.50.1; do
    HOME_LOOSE="$PIN_DIR/home-loose-$(printf '%s' "$value" | cksum | cut -d' ' -f1)"
    stale_host "$HOME_LOOSE"

    # when
    OUT="$(pin_job "$HOME_LOOSE" FLUTTER_VERSION="$value")"

    # then
    assert_equals "FLUTTER_VERSION='$value': not enforced, the Flutter on PATH runs" "3.47.0" "$(field runs "$OUT")"
    assert_true "FLUTTER_VERSION='$value': says it is not enforced" \
      "grep -qF \"FLUTTER_VERSION='$value' names no exact Flutter version\" '$HOME_LOOSE/ensure.log'"
    assert_equals "FLUTTER_VERSION='$value': downloads nothing" "" "$(cat "$HOME_LOOSE/curl.log")"
    assert_equals "FLUTTER_VERSION='$value': creates nothing named after it" \
      "" "$(find "$HOME_LOOSE" -name "${value##*/}")"
  done

  echo "  (DART_SDK_INSTALL_DIR, and an SDK an earlier run unpacked there)"
  # given: a GitLab CI job -- a fresh HOME, and DART_SDK_INSTALL_DIR holding the
  # 3.47.0 an earlier pin unpacked at `flutter/`, restored from the cache
  SDK_DIR="$PIN_DIR/project-cache/.sdk"
  fake_flutter_sdk "$SDK_DIR/flutter" 3.47.0 json
  CACHED_BEFORE="$(fingerprint "$SDK_DIR/flutter")"
  HOME_GITLAB="$PIN_DIR/home-gitlab"

  # when
  OUT="$(pin_job "$HOME_GITLAB" DART_SDK_INSTALL_DIR="$SDK_DIR" FLUTTER_VERSION=3.50.1)"

  # then
  assert_equals "DART_SDK_INSTALL_DIR: runs the pinned 3.50.1" "3.50.1" "$(field runs "$OUT")"
  assert_equals "DART_SDK_INSTALL_DIR: installed under it, beside the cached SDK" \
    "$SDK_DIR/flutter-versions/3.50.1/bin/flutter" "$(field flutter "$OUT")"
  assert_equals "DART_SDK_INSTALL_DIR: the cached 3.47.0 is left byte for byte" \
    "$CACHED_BEFORE" "$(fingerprint "$SDK_DIR/flutter")"
  assert_true "DART_SDK_INSTALL_DIR: the line names the cached SDK it did not use" \
    "grep -qxF 'FLUTTER_VERSION is 3.50.1, but the Flutter at $SDK_DIR/flutter is 3.47.0; this job uses Flutter 3.50.1 from $SDK_DIR/flutter-versions/3.50.1.' '$HOME_GITLAB/ensure.log'"
  assert_true "DART_SDK_INSTALL_DIR: nothing is unpacked under HOME" "[[ ! -e '$HOME_GITLAB/.local/share/flutter-versions' ]]"
  assert_equals "DART_SDK_INSTALL_DIR: with no flutter on PATH, ~/.local/bin links the SDK installed, as a first install always did" \
    "$SDK_DIR/flutter-versions/3.50.1/bin/flutter" "$(readlink "$HOME_GITLAB/.local/bin/flutter")"

  # given: an install root whose `flutter/` IS the pin, recorded in an older SDK's root `version` file
  SDK_DIR_PINNED="$PIN_DIR/install-pinned"
  fake_flutter_sdk "$SDK_DIR_PINNED/flutter" 3.50.1 legacy
  HOME_REUSE="$PIN_DIR/home-reuse"

  # when
  OUT="$(pin_job "$HOME_REUSE" DART_SDK_INSTALL_DIR="$SDK_DIR_PINNED" FLUTTER_VERSION=3.50.1)"

  # then
  assert_equals "an SDK unpacked at the install root that is the pin: reused" \
    "$SDK_DIR_PINNED/flutter/bin/flutter" "$(field flutter "$OUT")"
  assert_equals "an SDK unpacked at the install root that is the pin: nothing downloaded" "" "$(cat "$HOME_REUSE/curl.log")"

  echo "  (jobs that run together on one HOME)"
  # given: a fresh host and four jobs pinned to 3.50.1 that start together, each
  # held a second in its download so that all four are unpacking at once
  HOME_RACE="$PIN_DIR/home-race"
  RACE_PIDS=()

  # when
  for job in 1 2 3 4; do
    pin_job "$HOME_RACE" FLUTTER_VERSION=3.50.1 PIN_CURL_DELAY=1 PIN_LOG="$HOME_RACE/job-$job.log" \
      > "$PIN_DIR/race-$job.out" &
    RACE_PIDS+=("$!")
  done
  for pid in "${RACE_PIDS[@]}"; do
    wait "$pid" || true
  done

  # then
  for job in 1 2 3 4; do
    OUT="$(cat "$PIN_DIR/race-$job.out")"
    assert_equals "together, job $job: succeeds" "0" "$(field status "$OUT")"
    assert_equals "together, job $job: runs 3.50.1" "3.50.1" "$(field runs "$OUT")"
    assert_equals "together, job $job: from the one SDK placed for all of them" \
      "$HOME_RACE/.local/share/flutter-versions/3.50.1/bin/flutter" "$(field flutter "$OUT")"
    assert_true "together, job $job: never finds the place taken by something that is not the SDK" \
      "! grep -q 'holds something that is not' '$HOME_RACE/job-$job.log'"
  done
  assert_equals "together: one SDK is placed, and nothing is left of the copies that lost" \
    "3.50.1" "$(ls -A "$HOME_RACE/.local/share/flutter-versions")"
  assert_equals "together: the SDK placed is whole" \
    "3.50.1" "$(version_of "$HOME_RACE/.local/share/flutter-versions/3.50.1")"
  echo "        ($(grep -c 'flutter_linux_' "$HOME_RACE/curl.log" || true) downloads; $(cat "$HOME_RACE"/job-*.log | grep -c 'Another job unpacked' || true) jobs used another's copy)"

  # given: that host, whose 3.50.1 jobs may still be running, and a job pinned to 3.47.0
  RACE_BEFORE="$(fingerprint "$HOME_RACE/.local/share/flutter-versions/3.50.1")"
  LINK_BEFORE="$(readlink "$HOME_RACE/.local/bin/flutter" || true)"

  # when
  OUT="$(pin_job "$HOME_RACE" FLUTTER_VERSION=3.47.0)"

  # then
  assert_equals "another pin on the same host: runs 3.47.0" "3.47.0" "$(field runs "$OUT")"
  assert_equals "another pin on the same host: from its own side-by-side install" \
    "$HOME_RACE/.local/share/flutter-versions/3.47.0/bin/flutter" "$(field flutter "$OUT")"
  assert_equals "another pin on the same host: leaves the 3.50.1 the other jobs run byte for byte" \
    "$RACE_BEFORE" "$(fingerprint "$HOME_RACE/.local/share/flutter-versions/3.50.1")"
  assert_equals "another pin on the same host: re-points no ~/.local/bin link" \
    "$LINK_BEFORE" "$(readlink "$HOME_RACE/.local/bin/flutter" || true)"

  # given: a host whose flutter-versions/3.50.1 holds a Flutter that reports
  # 3.47.0 -- a damaged or hand-made directory nothing proves is unused
  HOME_OCCUPIED="$PIN_DIR/home-occupied"
  OCCUPIED="$HOME_OCCUPIED/.local/share/flutter-versions/3.50.1"
  fake_flutter_sdk "$OCCUPIED" 3.47.0 json
  OCCUPIED_BEFORE="$(fingerprint "$OCCUPIED")"

  # when
  OUT="$(pin_job "$HOME_OCCUPIED" FLUTTER_VERSION=3.50.1)"
  PRIVATE_FLUTTER="$(field flutter "$OUT")"

  # then
  assert_equals "a taken place: the job still runs 3.50.1" "3.50.1" "$(field runs "$OUT")"
  assert_true "a taken place: from a copy of its own, beside it" \
    "[[ \"\$PRIVATE_FLUTTER\" == '$HOME_OCCUPIED/.local/share/flutter-versions/.3.50.1.'*'/flutter/bin/flutter' ]]"
  assert_equals "a taken place: what holds it is left byte for byte" "$OCCUPIED_BEFORE" "$(fingerprint "$OCCUPIED")"
  assert_true "a taken place: a warning names it for a person to remove" \
    "grep -qF 'WARNING: $OCCUPIED holds something that is not Flutter 3.50.1;' '$HOME_OCCUPIED/ensure.log'"

  echo "  (git trust, and a dry run)"
  # given: a CI runner (CI=true) on a bare host, its global git configuration a file of this case's own
  HOME_TRUST="$PIN_DIR/home-trust"
  TRUST_CONFIG="$PIN_DIR/trust.gitconfig"
  : > "$TRUST_CONFIG"

  # when
  pin_job "$HOME_TRUST" FLUTTER_VERSION=3.50.1 CI=true GIT_CONFIG_GLOBAL="$TRUST_CONFIG" > /dev/null

  # then
  assert_true "git trust: the pinned SDK installed beside the default one is marked safe" \
    "git config --file '$TRUST_CONFIG' --get-all safe.directory | grep -qxF '$HOME_TRUST/.local/share/flutter-versions/3.50.1'"

  # given: a stale host, in a dry run
  HOME_DRY="$PIN_DIR/home-dry"
  stale_host "$HOME_DRY"

  # when
  OUT="$(pin_job "$HOME_DRY" DART_DRY_RUN=true FLUTTER_VERSION=3.50.1)"

  # then
  assert_equals "dry run: downloads nothing" "" "$(cat "$HOME_DRY/curl.log")"
  assert_true "dry run: installs nothing" "[[ ! -e '$HOME_DRY/.local/share/flutter-versions' ]]"

  echo "  (the SDK handed to the steps after this one)"
  # given: a stale self-hosted host, a pinned setup step, and the file GitHub
  # reads every later step's PATH from
  HOME_PUBLISH="$PIN_DIR/home-publish"
  stale_host "$HOME_PUBLISH"
  PUBLISHED_BIN="$HOME_PUBLISH/.local/share/flutter-versions/3.50.1/bin"
  GH_PATH_FILE="$PIN_DIR/github-path"
  : > "$GH_PATH_FILE"

  # when
  publish_job "$HOME_PUBLISH" GITHUB_PATH="$GH_PATH_FILE" FLUTTER_VERSION=3.50.1 > /dev/null
  # The runner's own rule applied: each line moved to the front of PATH in turn.
  LATER_PATH="$(awk '{ line[NR] = $0 } END { for (i = NR; i > 0; i--) printf "%s:", line[i] }' "$GH_PATH_FILE")$PIN_PATH"

  # then
  assert_equals "GitHub: the pinned SDK's bin is the LAST line, which the runner puts first" \
    "$PUBLISHED_BIN" "$(tail -n 1 "$GH_PATH_FILE")"
  assert_true "GitHub: ~/.local/bin is handed over too, before it" \
    "grep -qxF '$HOME_PUBLISH/.local/bin' '$GH_PATH_FILE'"
  assert_equals "GitHub: a later step's flutter is the pinned one, though ~/.local/bin/flutter links 3.47.0" \
    "3.50.1" "$(hermetic env HOME="$HOME_PUBLISH" PATH="$LATER_PATH" sh -c 'flutter --version --machine' \
      | sed -n 's/^.*"frameworkVersion": "\(.*\)".*$/\1/p')"

  # given: the same step on Azure DevOps

  # when
  AZURE_OUT="$(publish_job "$HOME_PUBLISH" TF_BUILD=True FLUTTER_VERSION=3.50.1)"

  # then
  assert_equals "Azure DevOps: the pinned SDK's bin is the last task.prependpath, which the agent puts first" \
    "##vso[task.prependpath]$PUBLISHED_BIN" "$(grep '^##vso\[task\.prependpath\]' <<< "$AZURE_OUT" | tail -n 1)"
  assert_true "Azure DevOps: ~/.local/bin is prepended too, before it" \
    "grep -qxF '##vso[task.prependpath]$HOME_PUBLISH/.local/bin' <<< \"\$AZURE_OUT\""

  # given: neither GITHUB_PATH nor TF_BUILD -- GitLab CI, or a developer's machine

  # when
  LOCAL_OUT="$(publish_job "$HOME_PUBLISH" FLUTTER_VERSION=3.50.1)"

  # then
  assert_equals "GitLab CI and a developer's machine: nothing is written" "" "$LOCAL_OUT"

  echo "  (the templates)"
  # given
  BUILD_ACTION="$SCRIPTS_DIR/github/dart/stages/30-tests/build/action.yaml"
  AZURE_ABSTRACT="$SCRIPTS_DIR/azure-devops/dart/abstracts/dart.yaml"
  GITLAB_ABSTRACT="$SCRIPTS_DIR/gitlab/dart/abstracts/dart.yaml"

  # when
  INSTALL_RUN="$(yaml_query "$BUILD_ACTION" '[.runs.steps[] | select(.name == "Install the toolchain")][0].run // ""')"
  AZURE_SETUP="$(yaml_query "$AZURE_ABSTRACT" '[.steps[] | select(.displayName == "Install the Dart/Flutter SDK")][0].script // ""')"

  # then
  assert_true "GitHub: 'Install the toolchain' hands the SDK on with dart_publish_sdk_path, after resolving it" \
    "awk '/dart_ensure_sdk/ { e = NR } /dart_publish_sdk_path/ { p = NR } END { exit !(e && p > e) }' <<< \"\$INSTALL_RUN\""
  assert_true "GitHub: ...and writes no GITHUB_PATH line of its own, which could land after the SDK's" \
    "! grep -q 'GITHUB_PATH' <<< \"\$INSTALL_RUN\""
  assert_true "the setup runner hands the SDK it resolved to the steps after it" \
    "grep -v '^[[:space:]]*#' '$DART_DIR/setup/run.sh' | awk '/^dart_ensure_sdk\$/ { e = NR } /^dart_publish_sdk_path\$/ { p = NR } END { exit !(e && p > e) }'"
  assert_true "Azure DevOps: the SDK step runs the setup runner, which hands the SDK on" \
    "grep -q 'languages/dart/setup/run.sh' <<< \"\$AZURE_SETUP\""
  assert_true "Azure DevOps: ...and prepends nothing itself, which would come before the pinned SDK" \
    "! grep -qF '##vso[task.prependpath]' <<< \"\$AZURE_SETUP\""
  for abstract in .dart .dart-android; do
    assert_equals "GitLab: $abstract resolves the SDK in the job's own shell, last in before_script" \
      '. "$SCRIPTS_DIR/global/scripts/languages/dart/common.sh" && dart_ensure_sdk' \
      "$(yaml_query "$GITLAB_ABSTRACT" '.[$job].before_script | last | tostring' --arg job "$abstract")"
    assert_equals "GitLab: $abstract resolves it after the PATH export, so it lands in front" \
      "yes" \
      "$(yaml_query "$GITLAB_ABSTRACT" \
        '.[$job].before_script | map(tostring) as $s
         | ([$s | to_entries[] | select(.value | startswith("export PATH=")) | .key] | last) as $p
         | if $p != null and $p < ($s | length) - 1 then "yes" else "no" end' --arg job "$abstract")"
  done

  # given: every GitHub Dart action that caches the SDK unpacked at ~/.local/share/flutter
  CACHING_ACTIONS="$(grep -rlx --include=action.yaml '[[:space:]]*[~]/.local/share/flutter' "$SCRIPTS_DIR/github/dart" | LC_ALL=C sort)"
  MISSING_CACHE=""

  # when
  for action in $CACHING_ACTIONS; do
    if ! yaml_query "$action" '.runs.steps[] | select(.uses // "" | startswith("actions/cache@")) | .with.path' \
      | grep -qx '[~]/.local/share/flutter-versions'; then
      MISSING_CACHE="$MISSING_CACHE ${action#"$SCRIPTS_DIR"/}"
    fi
  done

  # then
  assert_true "GitHub: the sweep found the Dart actions that cache the SDK" \
    "[[ $(wc -l <<< "$CACHING_ACTIONS") -ge 8 ]]"
  assert_equals "GitHub: each caches the versions unpacked beside it too, or a hosted runner downloads a pinned SDK every run" \
    "" "$MISSING_CACHE"
else
  skip "xz or sha256sum is not installed; the FLUTTER_VERSION enforcement cases need both"
fi

# ---------------------------------------------------------------------------
echo ""
echo "=========================================="
echo -e "Passed:  ${GREEN}$TESTS_PASSED${NC}"
echo -e "Failed:  ${RED}$TESTS_FAILED${NC}"
[[ $TESTS_SKIPPED -gt 0 ]] && echo -e "Skipped: ${YELLOW}$TESTS_SKIPPED${NC}"
echo "=========================================="

if [[ $TESTS_FAILED -gt 0 ]]; then
  echo -e "${RED}Dart pipeline validation FAILED${NC}"
  exit 1
fi
echo -e "${GREEN}Dart pipeline validation passed${NC}"
exit 0
