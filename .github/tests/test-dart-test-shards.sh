#!/usr/bin/env bash
set -u

# Pin the opt-in ways to run a Flutter suite: `test_files_per_process` and `test_shards`.
#
# WHY THIS EXISTS
#
# Both make a large suite quicker, and both could make it weaker without a word: a file nobody ran, a
# tester that died, a coverage figure over half the suite all look like a green run. The verdict must
# be the one a process per file gives, so this suite breaks each of those on purpose:
#
#   - a file is green when it is green alone, and a second run never hides a process that died;
#   - a file that no shard ran, or two did, fails the merge;
#   - the floor applies once, over the whole suite;
#   - who shares a process does not change because an unrelated file came or went;
#   - with neither input set, the runner and the job are what they always were.
#
# The runner is executed against a stand-in `flutter` (`fixtures/fake-flutter.sh`), whose events were
# recorded from a real one, killed testers included. The workflow is parsed by Go test support
# (`internal/testsuites/darttestshards`), which evaluates the jobs' gates. Offline: it needs Go, jq
# and bash.

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)" || exit 1
export SCRIPTS_DIR
RUNNER="$SCRIPTS_DIR/global/scripts/languages/dart/test/run.sh"
PLAN="$SCRIPTS_DIR/global/scripts/languages/dart/test/plan.sh"

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

TESTS_PASSED=0
TESTS_FAILED=0

pass() {
  echo -e "${GREEN}  PASS: $1${NC}"
  TESTS_PASSED=$((TESTS_PASSED + 1))
}

fail() {
  local description="$1" detail="${2:-}"
  echo -e "${RED}  FAIL: $description${NC}"
  if [[ -n "$detail" ]]; then printf '%s\n' "$detail" | sed 's/^/        /'; fi
  TESTS_FAILED=$((TESTS_FAILED + 1))
}

assert_empty() { # assert_empty <description> <findings>
  local description="$1" findings="$2"
  if [[ -z "$findings" ]]; then pass "$description"; else fail "$description" "$findings"; fi
}

assert_eq() { # assert_eq <description> <expected> <actual>
  local description="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then pass "$description"; else fail "$description" "expected $(printf '%q' "$expected"), got $(printf '%q' "$actual")"; fi
}

assert_contains() { # assert_contains <description> <needle> <haystack>
  local description="$1" needle="$2" haystack="$3"
  if [[ "$haystack" == *"$needle"* ]]; then pass "$description"; else fail "$description" "$(printf 'no %q in:\n%s' "$needle" "$haystack")"; fi
}

assert_lacks() { # assert_lacks <description> <needle> <haystack>
  local description="$1" needle="$2" haystack="$3"
  if [[ "$haystack" != *"$needle"* ]]; then pass "$description"; else fail "$description" "$(printf '%q in:\n%s' "$needle" "$haystack")"; fi
}

echo "================================"
echo "Flutter test shards and shared processes"
echo "================================"
echo ""

WORK_DIR="$(mktemp -d)" || exit 1
WORK_DIR="$(cd "$WORK_DIR" && pwd -P)" || exit 1
trap 'rm -rf "$WORK_DIR"' EXIT

mkdir -p "$WORK_DIR/bin" "$WORK_DIR/home" || exit 1
cp "$SCRIPTS_DIR/.github/tests/fixtures/fake-flutter.sh" "$WORK_DIR/bin/flutter" || exit 1
printf '#!/bin/sh\nexit 0\n' > "$WORK_DIR/bin/dart"
# The JUnit report is the converter's; what it is given is asserted instead.
# shellcheck disable=SC2016 # the script's own argument
printf '#!/bin/sh\necho "<testsuites/>" > "$4"\n' > "$WORK_DIR/bin/tojunit"
chmod +x "$WORK_DIR/bin/"* || exit 1

# project: a Flutter package of six test files, all green, one line of `lib/a.dart` covered by each.
project() {
  local directory number
  directory="$(mktemp -d "$WORK_DIR/project.XXXXXX")" || exit 1
  mkdir -p "$directory/test/deep" "$directory/lib" || exit 1
  printf 'name: sample\ndependencies:\n  flutter:\n    sdk: flutter\n' > "$directory/pubspec.yaml"
  : > "$directory/lib/a.dart"
  for number in 1 2 3 4 5; do
    test_file "$directory/test/file${number}_test.dart" "// covers: lib/a.dart $number"
  done
  test_file "$directory/test/deep/file6_test.dart" "// covers: lib/a.dart 6"
  printf '%s' "$directory"
}

# test_file <path> [comment ...]: a test file with two tests, behaving as its comments say.
test_file() {
  local file="$1"
  shift
  {
    echo "import 'package:flutter_test/flutter_test.dart';"
    echo ""
    [[ "$#" -eq 0 ]] || printf '%s\n' "$@"
    printf 'void main() {\n  test('\''does one thing'\'', () {});\n  test('\''does another'\'', () {});\n}\n'
  } > "$file"
}

# run_suite <project> [NAME=value ...]: the runner, with no environment but what is named. Leaves its
# output in OUT, its status in RC, and the files of each process, one process a line, in RAN.
run_suite() {
  local directory="$1"
  shift
  RC=0
  : > "$WORK_DIR/ran"
  OUT="$(
    cd "$directory" || exit 99
    env -i HOME="$WORK_DIR/home" PATH="$WORK_DIR/bin:$PATH" SCRIPTS_DIR="$SCRIPTS_DIR" FAKE_LOG="$WORK_DIR/ran" \
      GITHUB_ACTIONS=true "$@" sh "$RUNNER" 2>&1
  )" || RC=$?
  RAN="$(cat "$WORK_DIR/ran")"
}

# results <project>: `<file> <test> <result>` of every test the published events hold.
results() {
  local project="$1"
  jq -rs --arg root "$project/" '
    (map(select(.type == "suite") | {("\(.suite.id)"): (.suite.path | ltrimstr($root))}) | add) as $suites
    | (map(select(.type == "testStart") | {("\(.test.id)"): [$suites["\(.test.suiteID)"], .test.name]}) | add) as $tests
    | .[] | select(.type == "testDone" and .hidden == false) | ($tests["\(.testID)"] + [.result]) | join(" ")
  ' "$project/build/reports/test-results.json" | LC_ALL=C sort
}

leftovers() { local project_directory="$1"; find "$project_directory/test" -name '.dart_test_processes'; }

echo "Test 1: with neither input, the runner does what it always did"
directory="$(project)"
run_suite "$directory" DART_TEST_ARGS='--exclude-tags slow'
assert_eq "the suite passes" 0 "$RC"
assert_eq "one plain command, naming no file" $'flutter pub get\nflutter test --machine --coverage --exclude-tags slow' \
  "$(cat "$directory/build/reports/dart-test/command.txt")"
assert_eq "each file has a process of its own" 6 "$(wc -l <<< "$RAN")"
alone="$(results "$directory")"
alone_coverage="$(grep COVERAGE_PERCENT <<< "$OUT")"
run_suite "$directory" DART_TEST_FILES_PER_PROCESS=1 DART_TEST_SHARDS=1 DART_TEST_SHARD=
assert_eq "the inputs' defaults are the same command" $'flutter pub get\nflutter test --machine --coverage' \
  "$(cat "$directory/build/reports/dart-test/command.txt")"
echo ""

echo "Test 2: several files share a process, and the reports cannot tell"
directory="$(project)"
run_suite "$directory" DART_TEST_FILES_PER_PROCESS=6
assert_eq "the suite passes" 0 "$RC"
processes="$(wc -l <<< "$RAN")"
if [ "$processes" -lt 6 ]; then pass "fewer processes than files"; else fail "fewer processes than files" "$processes processes for 6 files"; fi
assert_eq "every file ran once" "$(cd "$directory" && find test -name '*_test.dart' | LC_ALL=C sort)" \
  "$(tr ' ' '\n' <<< "$RAN" | LC_ALL=C sort)"
assert_eq "the events hold the same files, test names and results as one process per file" "$alone" "$(results "$directory")"
assert_eq "...and the same coverage" "$alone_coverage" "$(grep COVERAGE_PERCENT <<< "$OUT")"
assert_empty "no report names a file written for the run" \
  "$(grep -rl 'process_[0-9]' "$directory/build/reports" --include='*.json' --include='*.xml' --include='*.md' --exclude-dir=dart-test)"
assert_empty "the entry files are gone" "$(leftovers "$directory")"
echo ""

echo "Test 3: a failing test inside a shared process"
directory="$(project)"
test_file "$directory/test/file3_test.dart" '// fake: fails'
run_suite "$directory" DART_TEST_FILES_PER_PROCESS=64
assert_eq "it fails" 1 "$RC"
assert_eq "...after a second run of that file, alone" 'test/file3_test.dart' "$(tail -n 1 <<< "$RAN")"
assert_contains "...the log naming the file and the test" "--- FAILED: test/file3_test.dart"$'\n'"    does another" "$OUT"
assert_eq "...and one failed test in the events, under the file's own name" \
  'test/file3_test.dart does another failure' "$(results "$directory" | grep -v ' success$')"
echo ""

echo "Test 4: state that leaks between two files"
directory="$(project)"
test_file "$directory/test/file2_test.dart" '// fake: leaves-state'
test_file "$directory/test/file4_test.dart" '// fake: needs-clean'
run_suite "$directory" DART_TEST_FILES_PER_PROCESS=64
assert_eq "it passes, as it does with a process per file" 0 "$RC"
warning="$(grep '^::warning' <<< "$OUT")"
assert_contains "...with a warning on the file" '::warning file=test/file4_test.dart::' "$warning"
assert_contains "...naming those it shared the process with" 'test/file2_test.dart' "$warning"
assert_contains "...what it said there in the log, though the run is green" \
  "--- FAILED BESIDE OTHER FILES, running again alone: test/file4_test.dart"$'\n'"    does another"$'\n'"wrong in test/file4_test.dart" "$OUT"
assert_lacks "...and no other failure" '--- FAILED: ' "$OUT"
assert_eq "...one warning" 1 "$(grep -c '^::warning' <<< "$OUT")"
assert_lacks "...and the events hold the second result alone" 'failure' "$(results "$directory")"

directory="$(project)"
test_file "$directory/test/file2_test.dart" '// fake: throws-late'
run_suite "$directory" DART_TEST_FILES_PER_PROCESS=64
assert_eq "an error that arrives after its test ended, while another file runs, passes alone too" 0 "$RC"
assert_contains "...with the warning on the file whose test it was" '::warning file=test/file2_test.dart::' "$OUT"
assert_eq "...which ran again" 'test/file2_test.dart' "$(tail -n 1 <<< "$RAN")"

# The documented limit: a file that is green only for what a neighbour set up. Nothing sees it, and this
# holds the documentation to saying so.
directory="$(project)"
test_file "$directory/test/file2_test.dart" '// fake: sets-up'
test_file "$directory/test/file4_test.dart" '// fake: needs-setup'
run_suite "$directory" DART_TEST_FILES_PER_PROCESS=64
assert_eq "a file that needs what a neighbour set up passes beside it" 0 "$RC"
run_suite "$directory"
assert_eq "...though it fails alone, which sharing hides" 1 "$RC"
assert_contains "...and the README says so" 'can hide one thing' "$(cat "$SCRIPTS_DIR/README.md")"
echo ""

echo "Test 5: a tester that died is a failure, whatever a second run would say"
for behaviour in killed killed-loading flutter-dies flutter-lies; do
  directory="$(project)"
  test_file "$directory/test/file5_test.dart" "// fake: $behaviour"
  run_suite "$directory" DART_TEST_FILES_PER_PROCESS=64
  assert_eq "$behaviour: it fails" 1 "$RC"
  assert_contains "...saying why" '::error::' "$OUT"
  assert_eq "...and nothing runs again" 1 "$(grep -c 'file5_test.dart' <<< "$RAN")"
  assert_contains "...and the events hold a failure" 'error' "$(results "$directory")"
done
directory="$(project)"
rm "$directory"/test/file[1-5]_test.dart
test_file "$directory/test/file1_test.dart" '// covers: lib/a.dart 1'
test_file "$directory/test/file2_test.dart" '// fake: killed'
run_suite "$directory" DART_TEST_FILES_PER_PROCESS=64
assert_eq "killed in the last test of the last file, where every test was counted: it fails" 1 "$RC"
directory="$(project)"
run_suite "$directory" DART_TEST_FILES_PER_PROCESS=64 FAKE_NO_COVERAGE=true
assert_eq "a run that left no coverage fails" 1 "$RC"
echo ""

echo "Test 6: a process that cannot be loaded"
directory="$(project)"
test_file "$directory/test/file5_test.dart" '// fake: no-compile'
run_suite "$directory" DART_TEST_FILES_PER_PROCESS=64
assert_eq "a file that does not compile fails, alone as well" 1 "$RC"
assert_eq "...and the others report their own results" 10 "$(results "$directory" | grep -c ' success$')"
assert_lacks "...with no word of a leak" '::warning' "$OUT"
directory="$(project)"
test_file "$directory/test/file5_test.dart" '// fake: throws-beside'
run_suite "$directory" DART_TEST_FILES_PER_PROCESS=64
assert_eq "a file that throws at load only beside others passes" 0 "$RC"
assert_contains "...with the warning" 'could not be loaded in one process with' "$(grep '^::warning' <<< "$OUT")"
directory="$(project)"
test_file "$directory/test/file5_test.dart" '// fake: setup-fails'
run_suite "$directory" DART_TEST_FILES_PER_PROCESS=64
assert_eq "a file whose setUpAll fails is a failed file, not a dead process" 1 "$RC"
assert_eq "...so it runs again" 'test/file5_test.dart' "$(tail -n 1 <<< "$RAN")"
echo ""

echo "Test 7: above 20 failing files there is no second run"
directory="$(project)"
for number in $(seq 10 49); do
  test_file "$directory/test/many${number}_test.dart" '// fake: fails'
done
run_suite "$directory" DART_TEST_FILES_PER_PROCESS=2
assert_eq "it fails" 1 "$RC"
# The files that happen to be alone in their process are failed files already.
assert_contains "...saying so" 'more than 20 have no second run' "$OUT"
assert_eq "...and no file ran twice" "$(tr ' ' '\n' <<< "$RAN" | sort -u | wc -l)" "$(tr ' ' '\n' <<< "$RAN" | wc -l)"
echo ""

echo "Test 8: who shares a process"
plan() { local project="$1" shard_index="$2" shard_count="$3"; (cd "$project" && "$PLAN" "$shard_index" "$shard_count"); }
# groups: one line per process, its files, from a plan.
groups() { awk -F '\t' '{ files[$2] = files[$2] " " $4 } END { for (p in files) print files[p] }' | LC_ALL=C sort; }
directory="$(mktemp -d "$WORK_DIR/plan.XXXXXX")" || exit 1
mkdir -p "$directory/test/own" || exit 1
for number in $(seq 100 499); do test_file "$directory/test/unit${number}_test.dart"; done
before="$(plan "$directory" 8 4 | groups)"
assert_eq "every file is planned once" 400 "$(tr ' ' '\n' <<< "$before" | grep -c .)"
assert_empty "no process holds more files than asked" "$(awk 'NF > 8' <<< "$before")"
assert_eq "another split changes no process" "$before" "$(plan "$directory" 8 1 | groups)"
printf '// %05000d\n' 0 >> "$directory/test/unit250_test.dart"
assert_eq "a file that grows changes no process" "$before" "$(plan "$directory" 8 4 | groups)"
most=0
for number in 120 200 280 360 440; do
  mv "$directory/test/unit${number}_test.dart" "$WORK_DIR/away" || exit 1
  changed="$(comm -13 <(printf '%s\n' "$before") <(plan "$directory" 8 4 | groups) | grep -c .)"
  [ "$changed" -le "$most" ] || most="$changed"
  mv "$WORK_DIR/away" "$directory/test/unit${number}_test.dart" || exit 1
done
if [ "$most" -le 8 ]; then pass "a file that goes changes $most processes at most, of $(wc -l <<< "$before")"; else fail "a file that goes changes $most processes"; fi

rm -f "$directory"/test/unit[1-4][0-9][0-9]_test.dart
test_file "$directory/test/plain1_test.dart"
test_file "$directory/test/plain2_test.dart"
test_file "$directory/test/golden_test.dart" "// x" "final comparison = matchesGoldenFile('a.png');"
{ echo "@Tags(['slow'])"; cat "$directory/test/plain1_test.dart"; } > "$directory/test/tagged_test.dart"
sed 's/^void main() {/Future<void> main() async {/' "$directory/test/plain1_test.dart" > "$directory/test/late_test.dart"
test_file "$directory/test/font_test.dart" "final loader = FontLoader('Inter');"
test_file "$directory/test/rawfont_test.dart" 'final font = loadFontFromList(bytes);'
test_file "$directory/test/both_test.dart" 'final a = HttpServer.bind;' 'final b = testWidgets;'
test_file "$directory/test/odd name_test.dart"
test_file "$directory/test/screen_test.dart" 'final a = testWidgets;'
test_file "$directory/test/server1_test.dart" 'final a = HttpServer.bind;'
test_file "$directory/test/own/inner_test.dart"
printf '  testWidgets(name, body);\n%.0s' $(seq 60) > "$WORK_DIR/widgets" || exit 1
{ echo 'void main() {'; cat "$WORK_DIR/widgets"; echo '}'; } > "$directory/test/crowded_test.dart"
{ echo 'void main() {'; sed 1d "$WORK_DIR/widgets"; echo '}'; } > "$directory/test/fewer_test.dart"
: > "$directory/test/own/flutter_test_config.dart"
ran_alone="$(plan "$directory" 64 1 | awk -F '\t' '$3 == "." { print $4 }')"
assert_eq "goldens, a loaded font, a library annotation, an async main, widgets beside a server, 60 widget tests and an odd name run alone" \
  $'test/both_test.dart\ntest/crowded_test.dart\ntest/font_test.dart\ntest/golden_test.dart\ntest/late_test.dart\ntest/odd name_test.dart\ntest/rawfont_test.dart\ntest/tagged_test.dart' "$ran_alone"
assert_empty "widget tests share with no plain test, nor either with a server" \
  "$(plan "$directory" 64 1 | groups | awk '/screen/ && /plain|server/')"
assert_eq "a server and a file under another flutter_test_config.dart share with neither" 1 \
  "$(plan "$directory" 64 1 | groups | grep -c 'inner_test.dart')"
assert_empty "...nor with each other" "$(plan "$directory" 64 1 | groups | awk '/inner|server/ && NF > 1')"
assert_eq "...and its entry file belongs where that configuration applies" 'test/own' \
  "$(plan "$directory" 64 1 | awk -F '\t' '$4 ~ /inner/ { print $3 }')"
mkdir -p "$directory/test/.dart_test_processes" && test_file "$directory/test/.dart_test_processes/left_test.dart"
assert_lacks "what a killed run left behind is never planned" 'left_test' "$(plan "$directory" 64 1)"

directory="$(mktemp -d "$WORK_DIR/plan.XXXXXX")" || exit 1
mkdir -p "$directory/test" || exit 1
{ echo 'void main() {'; head -n 13 "$WORK_DIR/widgets"; echo '}'; } > "$WORK_DIR/thirteen"
for number in $(seq 100 199); do cp "$WORK_DIR/thirteen" "$directory/test/page${number}_test.dart" || exit 1; done
before="$(plan "$directory" 8 1 | groups)"
assert_eq "a process takes files until one more would pass 60 widget tests" 4 \
  "$(awk '{ if (NF > most) most = NF } END { print most }' <<< "$before")"
printf '  testWidgets(name, body);\n%.0s' $(seq 9) >> "$directory/test/page150_test.dart"
after="$(plan "$directory" 8 1 | groups)"
moved="$(comm -13 <(printf '%s\n' "$before") <(printf '%s\n' "$after") | tr ' ' '\n' | grep . | LC_ALL=C sort)"
assert_eq "widget tests added to a file move files from its own process on, up to the next cut" \
  "$(cd "$directory" && find test -name '*_test.dart' | LC_ALL=C sort | grep -A 999 -F "$(head -n 1 <<< "$moved")" | head -n "$(wc -l <<< "$moved")")" "$moved"
if [ "$(wc -l <<< "$moved")" -lt 40 ]; then pass "...$(wc -l <<< "$moved") files of 100"; else fail "...$(wc -l <<< "$moved") files of 100"; fi

directory="$(mktemp -d "$WORK_DIR/plan.XXXXXX")" || exit 1
mkdir -p "$directory/test" || exit 1
for name in big1 big2; do printf '// %020000d\n' 0 > "$directory/test/${name}_test.dart"; done
for number in $(seq 8); do printf '// %05000d\n' 0 > "$directory/test/small${number}_test.dart"; done
assert_eq "a heavy process starts with light ones beside it, never with the next heavy one" '1 4' \
  "$(plan "$directory" 1 1 | awk -F '\t' '$4 ~ /big/ { print $2 }' | sort -n | paste -sd ' ' -)"
echo ""

echo "Test 9: two files with the same test names in one process stay apart"
directory="$(project)"
test_file "$directory/test/file4_test.dart" '// fake: fails'
run_suite "$directory" DART_TEST_FILES_PER_PROCESS=64
assert_eq "each result is its own file's" "$(sed 's/^\(test\/file4_test.dart does another\) success$/\1 failure/' <<< "$alone")" \
  "$(results "$directory")"
echo ""

echo "Test 10: a cancelled run leaves nothing behind"
directory="$(project)"
(
  cd "$directory" || exit 99
  exec env -i HOME="$WORK_DIR/home" PATH="$WORK_DIR/bin:$PATH" SCRIPTS_DIR="$SCRIPTS_DIR" FAKE_LOG="$WORK_DIR/ran" \
    FAKE_SLEEP="$WORK_DIR/asleep" DART_TEST_FILES_PER_PROCESS=64 sh "$RUNNER" > /dev/null 2>&1
) &
cancelled=$!
for _ in $(seq 100); do [[ -e "$WORK_DIR/asleep" ]] && break; sleep 0.1; done
if [[ -n "$(leftovers "$directory")" ]]; then pass "the entry files exist while the tests run"; else fail "the entry files exist while the tests run"; fi
assert_eq "...hidden from git by a .gitignore of their own" '*' "$(cat "$directory/test/.dart_test_processes/.gitignore" 2> /dev/null)"
started="$SECONDS"
kill -TERM "$cancelled"
RC=0
wait "$cancelled" || RC=$?
assert_eq "...and it ends as a cancelled command does" 143 "$RC"
if [[ "$((SECONDS - started))" -lt 10 ]]; then pass "...at once, not when the tests end"; else fail "...at once, not when the tests end"; fi
assert_empty "...with the entry files gone" "$(leftovers "$directory")"
echo ""

echo "Test 11: the suite in shards, and their merge"
# sharded <shards> [NAME=value ...]: runs every shard of $directory in a workspace of its own and
# leaves their hand-offs in HANDOFF, unpacked as the merge's job does.
sharded() {
  local shards="$1" shard workspace
  shift
  HANDOFF="$(mktemp -d "$WORK_DIR/handoff.XXXXXX")" || exit 1
  SHARDS_RC=''
  for shard in $(seq "$shards"); do
    workspace="$(mktemp -d "$WORK_DIR/shard$shard.XXXXXX")" || exit 1
    cp -R "$directory/." "$workspace/" || exit 1
    run_suite "$workspace" DART_TEST_SHARDS="$shards" DART_TEST_SHARD="$shard" DART_TEST_FILES_PER_PROCESS=2 "$@"
    SHARDS_RC="$SHARDS_RC $RC"
    if [[ -d "$workspace/build/reports/shards" ]]; then cp -R "$workspace/build/reports/shards/." "$HANDOFF/" || exit 1; fi
  done
}
# merge <shards> [NAME=value ...]
merge() {
  local shards="$1"
  shift
  rm -rf "$directory/build"
  mkdir -p "$directory/build/reports/shards" || exit 1
  cp -R "$HANDOFF/." "$directory/build/reports/shards/" || exit 1
  run_suite "$directory" DART_TEST_SHARDS="$shards" DART_TEST_SHARD=merged DART_TEST_FILES_PER_PROCESS=2 \
    DART_TEST_SHARDS_RESULT=success "$@"
}
directory="$(project)"
sharded 3
assert_eq "every shard passes" ' 0 0 0' "$SHARDS_RC"
merge 3 DART_COVERAGE_MINIMUM=60
assert_eq "the merge passes" 0 "$RC"
assert_empty "...running no test" "$RAN"
assert_eq "...with the events of one job, in this job's own paths" "$alone" "$(results "$directory")"
assert_eq "...and its coverage" "$alone_coverage" "$(grep COVERAGE_PERCENT <<< "$OUT")"
assert_empty "...and no id twice" "$(jq -r 'select(.type == "testStart") | .test.id' "$directory/build/reports/test-results.json" | sort | uniq -d)"
assert_eq "...and one record per source in coverage/lcov.info" 1 "$(grep -c '^SF:' "$directory/coverage/lcov.info")"
if [[ ! -e "$directory/build/reports/shards" ]]; then pass "...and the hand-offs out of the published reports"; else fail "...and the hand-offs out of the published reports"; fi
merge 3 DART_COVERAGE_MINIMUM=61
assert_eq "coverage below the floor fails it" 1 "$RC"
assert_contains "...once, over the whole suite" 'coverage 60.00% is below the required 61.00%' "$OUT"
merge 3 DART_TEST_SHARDS_RESULT=cancelled
assert_eq "a cancelled shard fails it" 1 "$RC"
assert_lacks "...and prints no coverage" 'COVERAGE_PERCENT' "$OUT"

intact="$HANDOFF"
# broken <description> <what the merge must say> <command run inside a copy of the hand-off>
broken() {
  local description="$1" needle="$2" break_command="$3"
  HANDOFF="$(mktemp -d "$WORK_DIR/handoff.XXXXXX")" || exit 1
  cp -R "$intact/." "$HANDOFF/" || exit 1
  (cd "$HANDOFF" && eval "$break_command") || exit 1
  merge 3
  assert_eq "$description fails it" 1 "$RC"
  assert_contains "...by name" "$needle" "$OUT"
  assert_lacks "...and prints no coverage" 'COVERAGE_PERCENT' "$OUT"
}
first="$(head -n 1 "$intact/1/files.tsv" | cut -f 2)"
broken "a file no shard ran" "$first was run by no shard" 'sed -i.bak 1d 1/files.tsv'
broken "a file two shards ran" "$first was run 2 times" 'head -n 1 1/files.tsv >> 2/files.tsv'
broken "a file this project does not have" 'test/ghost_test.dart is no test file' "printf 'passed\ttest/ghost_test.dart\n' >> 2/files.tsv"
broken "a file that did not pass" "$first did not pass" "sed -i.bak '1s/^passed/failed/' 1/files.tsv"
broken "a shard that left nothing" 'shard 2/3 left nothing to merge' 'rm -r 2'
assert_contains "...saying what to run again" 'Run the failed jobs again' "$OUT"
broken "a shard cut off while it wrote" 'shard 2/3 left nothing to merge' 'rm 2/shard.txt'
broken "a shard without coverage" 'shard 2/3 did not pass' 'rm 2/lcov.info'
broken "a shard of another split" 'shard 2/3 left nothing to merge' "sed -i.bak '1s/.*/2\/4/' 2/shard.txt"
broken "a hand-off no shard made" "'4' was handed over beside shards 1 to 3" 'cp -R 1 4'

directory="$(project)"
test_file "$directory/test/file3_test.dart" '// fake: fails'
sharded 2
assert_contains "a shard with a failing test fails" '1' "$SHARDS_RC"
merge 2 DART_TEST_SHARDS_RESULT=failure
assert_eq "...and the merge" 1 "$RC"
assert_contains "...whose events still name the test" 'test/file3_test.dart does another failure' "$(results "$directory")"
echo ""

echo "Test 12: what is refused before a test starts"
directory="$(project)"
# refused <description> <what it must say> [NAME=value ...]
refused() {
  local description="$1" words="$2"
  shift 2
  run_suite "$directory" "$@"
  assert_eq "$description is refused" 1 "$RC"
  assert_contains "...saying why" "$words" "$OUT"
  assert_empty "...before any test" "$RAN"
}
refused "test_shards past the end" "test_shards is '17', but it takes a whole number from 1 to 16" DART_TEST_SHARDS=17 DART_TEST_SHARD=1
refused "test_shards that is no whole number" "test_shards is '2.5'" DART_TEST_SHARDS=2.5 DART_TEST_SHARD=merged
refused "test_shards of nothing" "test_shards is '0'" DART_TEST_SHARDS=0
refused "test_files_per_process past the end" "test_files_per_process is '65', but it takes a whole number from 1 to 64" DART_TEST_FILES_PER_PROCESS=65
refused "a shard past the split" "DART_TEST_SHARD is '3'" DART_TEST_SHARDS=2 DART_TEST_SHARD=3
refused "a split with no shard" 'does not say which shard' DART_TEST_SHARDS=2
refused "more shards than processes" 'a shard would run nothing' DART_TEST_SHARDS=16 DART_TEST_SHARD=1
refused "a file named in test_args" "test_args holds 'test/file1_test.dart'" DART_TEST_FILES_PER_PROCESS=8 DART_TEST_ARGS='test/file1_test.dart'
refused "a pure Dart project" 'are for Flutter projects' DART_TEST_FILES_PER_PROCESS=8 DART_TOOLCHAIN=dart
mkdir -p "$WORK_DIR/nojq" || exit 1
for tool in sh env dirname realpath sed cat rm mkdir awk grep; do ln -sf "$(command -v "$tool")" "$WORK_DIR/nojq/$tool"; done
refused "a machine without jq" 'jq is required' DART_TEST_FILES_PER_PROCESS=8 PATH="$WORK_DIR/nojq"
echo ""

echo "Test 13: the workflows"
FINDINGS="$WORK_DIR/findings"
CHECKER="$WORK_DIR/darttestshards"
# A checker that does not build, or cannot read the workflows, stops the suite: every assertion below
# would otherwise read an empty findings file and pass for it.
if ! CGO_ENABLED=0 GOFLAGS=-mod=readonly GOWORK=off \
  go build -C "$SCRIPTS_DIR" -trimpath -o "$CHECKER" ./internal/testsuites/darttestshards; then
  echo -e "${RED}could not build ./internal/testsuites/darttestshards, so no assertion can run${NC}"
  exit 1
fi
if ! "$CHECKER" "$SCRIPTS_DIR" > "$FINDINGS"; then
  echo -e "${RED}./internal/testsuites/darttestshards could not read the workflows, so no assertion can run${NC}"
  exit 1
fi
group() { local group_name="$1"; awk -F '\t' -v group="$group_name" '$1 == group { sub(/^[^\t]*\t/, ""); print }' "$FINDINGS"; }
assert_empty "both inputs are optional numbers defaulting to 1, declared and forwarded by every workflow composed on dart.yaml" \
  "$(group input)"
assert_empty "the default 'tests > test:all' is the job it was, but for its two additions" "$(group default)"
assert_empty "each check name is one job's, and the merge and the gate wait for what they must" "$(group jobs)"
assert_empty "the shards are 1..n, all of them report, and the table ends where the runner does" "$(group matrix)"
assert_empty "the gates, evaluated: a shard that failed or ran out of time fails the merge, never skips it" "$(group gates)"
assert_empty "every job runs the same action with the same settings, and the merge publishes what 'tests > test:all' does" \
  "$(group steps)"
assert_empty "what a shard uploads is what the merge downloads, and neither may fail quietly" "$(group handoff)"
assert_empty "the documentation states what the workflow does" "$(group docs)"
echo ""

echo "================================"
echo -e "Tests passed: ${GREEN}${TESTS_PASSED}${NC}"
echo -e "Tests failed: ${RED}${TESTS_FAILED}${NC}"
echo "================================"

if [[ "$TESTS_FAILED" -gt 0 ]]; then
  exit 1
fi

echo "All test_shards and test_files_per_process tests passed!"
