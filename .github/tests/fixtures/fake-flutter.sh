#!/usr/bin/env bash
# A `flutter` for `.github/tests/test-dart-test-shards.sh`: `test --machine --coverage <file>...` with
# no SDK, writing the events the real one writes. Every shape here was recorded from Flutter 3.50.4.
#
# A test file is a line `void main() {` and its `test('<name>'` lines; what it does is in its comments:
#
#   // fake: fails          its last test fails, in any company
#   // fake: leaves-state   a later file of its process that `needs-clean` fails
#   // fake: needs-clean
#   // fake: throws-late    a timer its last test left throws once the next file has run a test
#   // fake: sets-up        a later file of its process that `needs-setup` passes, and fails otherwise
#   // fake: needs-setup
#   // fake: setup-fails    its `setUpAll` fails, so none of its tests starts
#   // fake: killed         the tester dies in its last test
#   // fake: no-compile     its process cannot be loaded
#   // fake: throws-beside  its process cannot be loaded, unless it is alone there
#   // fake: killed-loading the tester dies before it has declared its tests
#   // fake: flutter-dies   `flutter test` itself is killed when it gets to this file
#   // fake: flutter-lies   the same, and it exits 0
#   // covers: <source> <line>...
#
# Every process it ran is a line of $FAKE_LOG: the files it held.
set -u

[[ "${1:-}" = 'test' ]] || { echo 'Flutter 3.50.4'; exit 0; }
entries=()
for argument in "${@:2}"; do
  case "$argument" in *.dart) entries+=("$argument") ;; *) ;; esac
done
[[ "${#entries[@]}" -gt 0 ]] || mapfile -t entries < <(find test -name '*_test.dart' | sort)

id=0
success=true
covered="$(mktemp)"
trap 'rm -f "$covered"' EXIT
emit() { jq -nc "$@"; }
has() { local marker="$1" file="$2"; grep -q "^// fake: $marker\$" "$file"; }
started() { # started <test id> <suite id> <group ids> <name> [url]
  local test_id="$1" suite_id="$2" group_ids="$3" name="$4" url="${5:-}"
  emit --argjson i "$test_id" --argjson s "$suite_id" --argjson g "$group_ids" --arg n "$name" --arg u "$url" \
    '{test: {id: $i, name: $n, suiteID: $s, groupIDs: $g, metadata: {skip: false, skipReason: null}, line: (if $u == "" then null else 9 end), column: null, url: (if $u == "" then null else $u end)}, type: "testStart", time: 1}'
}
threw() { # threw <test id> <error> <stack>
  local test_id="$1" error="$2" stack="$3"
  success=false
  emit --argjson i "$test_id" --arg e "$error" --arg s "$stack" '{testID: $i, error: $e, stackTrace: $s, isFailure: true, type: "error", time: 2}'
}
ended() { # ended <test id> <result> <hidden>
  local test_id="$1" outcome="$2" hidden="$3"
  emit --argjson i "$test_id" --arg r "$outcome" --argjson h "$hidden" '{testID: $i, result: $r, skipped: false, hidden: $h, type: "testDone", time: 3}'
}
group() { # group <id> <suite id> <parent> <name> <tests>
  local group_id="$1" suite_id="$2" parent="$3" name="$4" tests="$5"
  emit --argjson i "$group_id" --argjson s "$suite_id" --argjson p "$parent" --arg n "$name" --argjson c "$tests" \
    '{group: {id: $i, suiteID: $s, parentID: $p, name: $n, metadata: {skip: false, skipReason: null}, testCount: $c, line: null, column: null, url: null}, type: "group", time: 1}'
}

run_entry() {
  local entry="$1" suite loading root dead='' dirty='' ready='' late='' parent prefix ids own last result name count total=0 files=("$1") file
  if [[ "$entry" != *_test.dart ]]; then
    mapfile -t files < <(sed -n "s/^  group('\(.*\)', f[0-9]*\.main);\$/\1/p" "$entry")
  fi
  echo "${files[*]}" >> "$FAKE_LOG"
  suite=$id; loading=$((id + 1)); id=$((id + 2))
  emit --argjson i "$suite" --arg p "$PWD/$entry" '{suite: {id: $i, platform: "vm", path: $p}, type: "suite", time: 0}'
  started "$loading" "$suite" '[]' "loading $PWD/$entry"
  for file in "${files[@]}"; do
    total=$((total + $(grep -c "^  test('" "$file")))
    if has no-compile "$file"; then
      threw "$loading" "Failed to load \"$PWD/$entry\":"$'\n'"Compilation failed for testPath=$PWD/$entry: $file:5:19: Error: Method not found." ''
    elif has throws-beside "$file" && [[ "${#files[@]}" -gt 1 ]]; then
      threw "$loading" "Failed to load \"$PWD/$entry\": Bad state: at load" "$file 5:20 main"$'\n'"package:test_api Declarer.group"$'\n'"$entry 15:3     main"
    elif has killed-loading "$file"; then
      threw "$loading" "Failed to load \"$PWD/$entry\": Connection closed before test suite loaded." 'dart:async/zone.dart 474:14  Zone.runGuarded'
    else
      continue
    fi
    ended "$loading" error false
    return 0
  done
  ended "$loading" success true
  root=$id; id=$((id + 1))
  group "$root" "$suite" null '' "$total"

  for file in "${files[@]}"; do
    sed -n 's|^// covers: ||p' "$file" >> "$covered"
    count="$(grep -c "^  test('" "$file")"
    parent=$root; prefix=''; ids="[$root]"
    if [[ "$file" != "$entry" ]]; then
      parent=$id; id=$((id + 1)); prefix="$file "; ids="[$root,$parent]"
      group "$parent" "$suite" "$root" "$file" "$count"
    fi
    last=$((id + count))
    if has setup-fails "$file"; then
      own=$id; id=$((id + 1))
      started "$own" "$suite" "$ids" "${prefix}(setUpAll)" "file://$PWD/$file"
      threw "$own" 'no set up' "$file 9:3 main.<fn>"
      ended "$own" error false
      continue
    fi
    while IFS= read -r name; do
      own=$id; id=$((id + 1)); result=success
      if has flutter-dies "$file"; then exit 137; fi
      if has flutter-lies "$file"; then exit 0; fi
      started "$own" "$suite" "$ids" "$prefix$name" "file://$PWD/$file"
      if [[ -n "$dead" ]]; then result=error
      elif [ "$id" -ge "$last" ]; then
        if has fails "$file" || { has needs-clean "$file" && [[ -n "$dirty" ]]; } || { has needs-setup "$file" && [[ -z "$ready" ]]; }; then
          result=failure
        fi
        if has killed "$file"; then result=error; dead=yes; fi
      fi
      if [[ "$result" = failure ]]; then threw "$own" "wrong in $file" "$file 9:3 main.<fn>"; fi
      [[ "$result" = success ]] || success=false
      ended "$own" "$result" false
      if [[ -n "$late" ]]; then threw "$late" 'a timer threw' 'dart:async/timer.dart 9:3  Timer._run'; late=''; fi
    done < <(sed -n "s/^  test('\([^']*\)'.*/\1/p" "$file")
    if has leaves-state "$file"; then dirty=yes; fi
    if has sets-up "$file"; then ready=yes; fi
    if has throws-late "$file"; then late=$own; fi
  done

  if [[ "$entry" != "${files[0]}" ]]; then
    own=$id; id=$((id + 1))
    started "$own" "$suite" "[$root]" '(tearDownAll)' "file://$PWD/$entry"
    if [[ -n "$dead" ]]; then ended "$own" error false; else ended "$own" success true; fi
  fi
}

echo 'Resolving dependencies...'
echo '{"protocolVersion":"0.1.1","runnerVersion":null,"pid":1,"type":"start","time":0}'
echo "{\"count\":${#entries[@]},\"time\":0,\"type\":\"allSuites\"}"
[[ -z "${FAKE_SLEEP:-}" ]] || { : > "$FAKE_SLEEP"; sleep 30 & wait; }
for entry in "${entries[@]}"; do run_entry "$entry"; done
echo "{\"success\":$success,\"type\":\"done\",\"time\":9}"
# Files that reach no source of the project leave no tracefile at all.
if [[ -z "${FAKE_NO_COVERAGE:-}" ]] && [[ -s "$covered" ]]; then
  mkdir -p coverage
  # Every source has ten lines; a file covers those it names.
  { cat "$covered"; for source in lib/*.dart; do echo "$source"; done; } | awk '
    { if (!($1 in seen)) { seen[$1] = 1; order[++n] = $1 } for (i = 2; i <= NF; i++) hits[$1, $i]++ }
    END { for (i = 1; i <= n; i++) { print "SF:" order[i]; for (l = 1; l <= 10; l++) print "DA:" l "," hits[order[i], l] + 0; print "end_of_record" } }
  ' > coverage/lcov.info
fi
[[ "$success" = true ]]
