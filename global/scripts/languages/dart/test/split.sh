# shellcheck shell=sh
#
# The opt-in ways to run a Flutter suite, SOURCED by run.sh when one is asked
# for and never executed:
#
#   DART_TEST_FILES_PER_PROCESS=<n>  up to n test files in one tester process
#   DART_TEST_SHARDS=<n>             the suite split in n, with
#   DART_TEST_SHARD=<i>|merged         which part this job runs, or the job that
#                                      joins them and gives the verdict
#
# `flutter test` starts one process per test file: each one loads the
# application again and has its coverage read through the VM service again, which
# in a large suite costs about as much as the tests. Several files in one
# process share both.
#
# WHAT STAYS THE SAME. A file is green when it is green in a process of its own.
# A file that fails beside others is run a second time, alone, and THAT result
# is its result; so is every file of a process that could not be loaded, since
# one that does not compile keeps the others from running. When a file passes
# alone, a warning names it and the files it shared a process with, because one
# of them leaks state into the other. Nothing else earns a second run: not a
# file that already ran alone, not more than DART_SPLIT_RERUNS files at once, and
# never a process that died or did not run every test it held (split-events.jq
# says how that is told), since a second run would hide exactly that. `flutter
# test` can exit 0 after its testers were killed, so its exit status alone passes
# nothing.
#
# WHAT SHARING CAN HIDE. A file that relies on something it does not set up, and
# that a file before it did (a locale, a mock handler), is green beside it and
# red alone, and nothing here can see that: only a failure has a second run.
#
# Reports name the test files, never the entry files written for the run. Those
# live in a hidden directory under `test/`, where flutter_test_config.dart still
# applies: the analyzer and the formatter skip hidden directories, and the
# directory carries a .gitignore that hides it from git. They are removed when
# the run ends, is cancelled, or starts again after a kill nothing could catch.

DART_SPLIT_DIR="$SCRIPTS_DIR/global/scripts/languages/dart/test"
DART_SPLIT_FOLDER='.dart_test_processes'
DART_SPLIT_RERUNS=20
DART_SPLIT_MAX=16
DART_SPLIT_PID=''

dart_split_error() {
  if [ -n "${TF_BUILD:-}" ]; then
    echo "##vso[task.logissue type=error]$1"
  elif [ -n "${GITHUB_ACTIONS:-}" ]; then
    echo "::error::$1"
  else
    echo "ERROR: $1" >&2
  fi
}

# dart_split_warn <test file> <message>
dart_split_warn() {
  if [ -n "${TF_BUILD:-}" ]; then
    echo "##vso[task.logissue type=warning;sourcepath=$1]$2"
  elif [ -n "${GITHUB_ACTIONS:-}" ]; then
    echo "::warning file=$1::$2"
  else
    echo "WARNING: $2" >&2
  fi
}

# dart_split_number <name> <value> <largest>
dart_split_number() {
  _dsn_name="$1"
  _dsn_value="$2"
  _dsn_most="$3"
  case "$_dsn_value" in
    [1-9] | [1-9][0-9]) [ "$_dsn_value" -le "$_dsn_most" ] && return 0 ;;
    *) ;;
  esac
  dart_split_error "$_dsn_name is '$_dsn_value', but it takes a whole number from 1 to $_dsn_most"
  return 1
}

# Everything that can be refused before an SDK is installed.
dart_split_validate() {
  dart_split_number test_files_per_process "$DART_TEST_FILES_PER_PROCESS" 64 || return 1
  dart_split_number test_shards "$DART_TEST_SHARDS" "$DART_SPLIT_MAX" || return 1
  if [ "$DART_TEST_SHARDS" -gt 1 ] && [ -z "$DART_TEST_SHARD" ]; then
    dart_split_error "test_shards is $DART_TEST_SHARDS, but DART_TEST_SHARD does not say which shard this job runs"
    return 1
  fi
  if [ -n "$DART_TEST_SHARD" ] && [ "$DART_TEST_SHARD" != 'merged' ]; then
    dart_split_number DART_TEST_SHARD "$DART_TEST_SHARD" "$DART_TEST_SHARDS" || return 1
  fi
  if ! command -v jq > /dev/null 2>&1; then
    dart_split_error 'jq is required to run several test files in one process or to split the suite'
    return 1
  fi
  for _dsv_argument in ${DART_TEST_ARGS:-}; do
    case "$_dsv_argument" in
      *_test.dart | test | test/* | ./test | ./test/* | --total-shards* | --shard-index* | --coverage-path* | --no-coverage)
        dart_split_error "test_args holds '$_dsv_argument', which test_shards and test_files_per_process decide themselves"
        return 1
        ;;
      *) ;;
    esac
  done
  unset _dsv_argument
}

dart_split_clean() {
  [ ! -d test ] || find test -type d -name "$DART_SPLIT_FOLDER" -prune -exec rm -rf {} +
}

# dart_split_stop <exit status>
dart_split_stop() {
  _dso_status="$1"
  trap - EXIT HUP INT TERM
  if [ -n "$DART_SPLIT_PID" ]; then
    # `|| true`: under `set -e` the status of a killed command would end this here.
    kill -TERM "$DART_SPLIT_PID" 2> /dev/null || true
    wait "$DART_SPLIT_PID" 2> /dev/null || true
  fi
  dart_split_clean
  exit "$_dso_status"
}

# dart_split_flutter <processes> <events>
#
# Run every entry file of <processes> in one `flutter test`, and leave the
# coverage at `coverage/lcov.info`. In the background, so that a cancelled job
# reaches the traps at once rather than when the suite ends.
dart_split_flutter() {
  _dsf_entries="$1"
  _dsf_events="$2"
  _dsf_ifs="$IFS"
  IFS='
'
  set -f
  # shellcheck disable=SC2046 # one argument per line
  set -- $(awk -F '\t' '!seen[$1]++ { print $1 }' "$_dsf_entries")
  set +f
  IFS="$_dsf_ifs"

  # shellcheck disable=SC2086 # word splitting is intended
  if dart_is_dry_run; then
    dart_run flutter test --machine --coverage $DART_TEST_ARGS "$@"
    return 0
  fi
  printf '%s\n' "flutter test --machine --coverage $DART_TEST_ARGS $*" >> "$DART_COMMAND_LOG"
  echo "Running: flutter test --machine --coverage $DART_TEST_ARGS, in $# process(es)" >&2

  rm -f coverage/lcov.info
  # shellcheck disable=SC2086 # word splitting is intended
  flutter test --machine --coverage $DART_TEST_ARGS "$@" > "$_dsf_events" &
  DART_SPLIT_PID=$!
  _dsf_status=0
  wait "$DART_SPLIT_PID" || _dsf_status=$?
  DART_SPLIT_PID=''
  return "$_dsf_status"
}

# dart_split_read <processes> <events> <first id> <records>
dart_split_read() {
  _dsr_plan="$1"
  _dsr_events="$2"
  _dsr_base="$3"
  _dsr_records="$4"
  jq -nRr --arg root "$(pwd -P)" --rawfile plan "$_dsr_plan" --argjson base "$_dsr_base" \
    -f "$DART_SPLIT_DIR/split-events.jq" < "$_dsr_events" > "$_dsr_records"
}

# dart_split_verdicts <verdict> <records>: the files that ended so.
dart_split_verdicts() {
  _dsv_verdict="$1"
  _dsv_records="$2"
  awk -F '\t' -v verdict="$_dsv_verdict" '$1 == "V" && $2 == verdict { print $3 }' "$_dsv_records"
}

# dart_split_failures <records> [heading]: what every failed test said, for the
# log.
dart_split_failures() {
  _dsa_records="$1"
  # One jq for all of them: a broken shared helper fails thousands at once.
  jq -Rr --arg heading "${2:-FAILED}" 'select(startswith("T\t")) | split("\t") | (.[2] | fromjson) as $test
    | "\n--- \($heading): \(.[1])\n    \($test.name)\n\($test.said)"' "$_dsa_records"
}

# dart_split_problem <flutter's exit status> <records> [again]
#
# Print why the run cannot be trusted, whatever its tests say, or nothing. With
# `again` it may leave no coverage: the few files of a second run can be ones
# that reach no source of the project.
dart_split_problem() {
  _dsp_status="$1"
  _dsp_records="$2"
  _dsp_note="${3:-}"
  _dsp_success="$(awk -F '\t' '$1 == "R" { print $2 }' "$_dsp_records")"
  _dsp_failed="$(awk -F '\t' '$1 == "V" && $2 != "passed" { n++ } END { print n + 0 }' "$_dsp_records")"
  if [ "$_dsp_success" = 'none' ]; then
    echo "\`flutter test\` stopped before its end (exit status $_dsp_status): it crashed or was killed"
  elif grep -q '^D	' "$_dsp_records"; then
    echo "a test process died, or did not run every test it held: $(awk -F '\t' '$1 == "D" { for (i = 2; i <= NF; i++) printf "%s%s", (n++ ? ", " : ""), $i }' "$_dsp_records")"
  elif [ ! -s coverage/lcov.info ] && [ "$_dsp_failed" -eq 0 ] && [ -z "$_dsp_note" ]; then
    echo "\`flutter test\` left no coverage (exit status $_dsp_status)"
  elif [ "$_dsp_failed" -eq 0 ] && { [ "$_dsp_status" -ne 0 ] || [ "$_dsp_success" != 'true' ]; }; then
    echo "\`flutter test\` failed (exit status $_dsp_status) and names no failed test"
  elif [ "$_dsp_failed" -gt 0 ] && [ "$_dsp_status" -ne 1 ]; then
    echo "\`flutter test\` ended with exit status $_dsp_status"
  fi
}

# dart_split_tests <events>
#
# Run this job's share of the suite and write its events, in the names a run of
# one process per file gives them. Leaves the records in `records.tsv`.
dart_split_tests() {
  _dst_merged="$1"
  _dst_work="$DART_TOOL_REPORT_PATH"
  _dst_records="$_dst_work/records.tsv"
  trap dart_split_clean EXIT
  trap 'dart_split_stop 130' INT
  trap 'dart_split_stop 143' HUP TERM
  dart_split_clean

  "$DART_SPLIT_DIR/plan.sh" "$DART_TEST_FILES_PER_PROCESS" "$DART_TEST_SHARDS" > "$_dst_work/plan.tsv" || return 1
  cut -f 3 "$_dst_work/plan.tsv" | LC_ALL=C sort -u | while IFS= read -r _dst_dir; do
    [ "$_dst_dir" = '.' ] && continue
    mkdir -p "$_dst_dir/$DART_SPLIT_FOLDER" && echo '*' > "$_dst_dir/$DART_SPLIT_FOLDER/.gitignore" || exit 1
  done || return 1
  awk -v shard="${DART_TEST_SHARD:-1}" -v folder="$DART_SPLIT_FOLDER" -f "$DART_SPLIT_DIR/split-entries.awk" \
    < "$_dst_work/plan.tsv" > "$_dst_work/processes.tsv" || return 1

  _dst_status=0
  dart_split_flutter "$_dst_work/processes.tsv" "$_dst_work/flutter.json" || _dst_status=$?
  if dart_is_dry_run; then return 0; fi

  # Ids of their own for every shard, so the merge can join the streams.
  if ! dart_split_read "$_dst_work/processes.tsv" "$_dst_work/flutter.json" \
    "$((${DART_TEST_SHARD:-1} * 10000000))" "$_dst_records"; then
    dart_split_error 'could not read the events of flutter test'
    return 1
  fi

  _dst_result=0
  _dst_problem="$(dart_split_problem "$_dst_status" "$_dst_records")"
  { dart_split_verdicts failed "$_dst_records" && dart_split_verdicts unloaded "$_dst_records"; } > "$_dst_work/again.txt"
  _dst_again="$(awk 'END { print NR }' "$_dst_work/again.txt")"
  if [ -n "$_dst_problem" ]; then
    dart_split_error "$_dst_problem"
    _dst_result=1
  elif [ -n "$(dart_split_verdicts alone "$_dst_records")" ]; then
    _dst_result=1
  fi
  if [ "$_dst_again" -gt "$DART_SPLIT_RERUNS" ]; then
    dart_split_error "$_dst_again test files failed: more than $DART_SPLIT_RERUNS have no second run, each alone"
    _dst_result=1
  elif [ "$_dst_again" -gt 0 ] && [ -z "$_dst_problem" ]; then
    dart_split_again || _dst_result=1
  fi

  dart_split_failures "$_dst_records"
  dart_split_events "$_dst_result" "$_dst_records" > "$_dst_merged" || return 1
  awk -F '\t' -v processes="$(cut -f 1 "$_dst_work/processes.tsv" | LC_ALL=C sort -u | awk 'END { print NR }')" '
    $1 == "V" { files++; if ($2 != "passed") bad++ }
    END { printf "\n%d test file(s) in %d process(es): %d passed, %d did not\n", files, processes, files - bad, bad }
  ' "$_dst_records"
  return "$_dst_result"
}

# Run the files that failed beside others once more, each in a process of its
# own, and put what they did there in the place of what they did before.
dart_split_again() {
  # What broke beside the others is what leads to the leak, and the second run
  # takes its place in the records.
  awk -F '\t' 'FILENAME == ARGV[1] { again[$0] = 1; next } $1 == "T" && $2 in again' \
    "$_dst_work/again.txt" "$_dst_records" > "$_dst_work/records-beside.tsv" || return 1
  dart_split_failures "$_dst_work/records-beside.tsv" 'FAILED BESIDE OTHER FILES, running again alone'
  echo ""
  echo "Running $_dst_again test file(s) again, each in a process of its own" >&2
  # None when not one process could be loaded.
  mv coverage/lcov.info "$_dst_work/shared.lcov" 2> /dev/null || : > "$_dst_work/shared.lcov"
  awk '{ print $0 "\t" $0 }' "$_dst_work/again.txt" > "$_dst_work/processes-again.tsv"
  _dsa_status=0
  dart_split_flutter "$_dst_work/processes-again.tsv" "$_dst_work/flutter-again.json" || _dsa_status=$?
  dart_split_read "$_dst_work/processes-again.tsv" "$_dst_work/flutter-again.json" \
    "$(awk -F '\t' '$1 == "R" { print $3 }' "$_dst_records")" "$_dst_work/records-again.tsv" || return 1

  _dsa_result=0
  _dsa_problem="$(dart_split_problem "$_dsa_status" "$_dst_work/records-again.tsv" again)"
  if [ -n "$_dsa_problem" ]; then
    dart_split_error "in the second run, $_dsa_problem"
    _dsa_result=1
  fi

  dart_split_verdicts passed "$_dst_work/records-again.tsv" > "$_dst_work/leaked.txt"
  # A process that could not be loaded is explained by a file that fails alone
  # too, one that does not compile for instance; only without one is it a leak.
  awk -F '\t' '
    FILENAME == ARGV[1] { passed[$0] = 1; next }
    FILENAME == ARGV[2] { if ($1 == "V") verdict[$3] = $2; next }
    { entry[++n] = $1; name[n] = $2; if (verdict[$2] == "unloaded" && !($2 in passed)) explained[$1] = 1 }
    END {
      for (i = 1; i <= n; i++) {
        if (!(name[i] in passed) || entry[i] in explained) continue
        others = ""
        for (j = 1; j <= n; j++) if (entry[j] == entry[i] && j != i) others = others (others == "" ? "" : ", ") name[j]
        if (verdict[name[i]] == "failed")
          print name[i] "\t" name[i] " failed beside other test files and passes alone: state leaks between it and one of " others
        else if (!(entry[i] in told)) {
          told[entry[i]] = 1
          print name[i] "\t" name[i] " could not be loaded in one process with " others ", and each passes alone: state leaks between them"
        }
      }
    }' "$_dst_work/leaked.txt" "$_dst_records" "$_dst_work/processes.tsv" > "$_dst_work/leaks.txt" || return 1
  while IFS='	' read -r _dsa_file _dsa_leak; do
    dart_split_warn "$_dsa_file" "$_dsa_leak"
  done < "$_dst_work/leaks.txt"
  [ "$(awk 'END { print NR }' "$_dst_work/leaked.txt")" -eq "$_dst_again" ] || _dsa_result=1

  # The first run executed those lines too, whatever its tests said.
  cp coverage/lcov.info "$_dst_work/alone.lcov" 2> /dev/null || : > "$_dst_work/alone.lcov"
  LC_ALL=C awk -f "$DART_SPLIT_DIR/lcov-join.awk" "$_dst_work/shared.lcov" "$_dst_work/alone.lcov" > coverage/lcov.info || return 1

  awk -F '\t' 'FILENAME == ARGV[1] { again[$0] = 1; next }
    $1 == "R" || $1 == "D" || ($1 == "V" ? $3 : $2) in again { next }
    { print }' "$_dst_work/again.txt" "$_dst_records" > "$_dst_work/records-kept.tsv" || return 1
  cat "$_dst_work/records-kept.tsv" "$_dst_work/records-again.tsv" > "$_dst_records" || return 1
  return "$_dsa_result"
}

# dart_split_events <result> <records>: the event stream of those records.
dart_split_events() {
  _dse_status="$1"
  _dse_records="$2"
  echo '{"protocolVersion":"0.1.1","runnerVersion":null,"pid":0,"type":"start","time":0}'
  sed -n 's/^E	[^	]*	//p' "$_dse_records"
  dart_split_end "$_dse_status"
}

dart_split_end() {
  _dsd_status="$1"
  if [ "$_dsd_status" -eq 0 ]; then _dse_success='true'; else _dse_success='false'; fi
  printf '{"success":%s,"type":"done","time":0}\n' "$_dse_success"
}

# dart_split_hand_off <result> <report root>
#
# Leave what `merged` needs from this shard in `<report root>/shards/<i>/`.
# `shard.txt` last: a shard cut off before it is a shard that left nothing.
dart_split_hand_off() {
  _dsh_status="$1"
  _dsh_reports="$2"
  _dsh_dir="$_dsh_reports/shards/$DART_TEST_SHARD"
  rm -rf "$_dsh_reports/shards"
  mkdir -p "$_dsh_dir" || return 1
  [ -s "$_dst_records" ] || return 1
  sed -n 's/^V	//p' "$_dst_records" > "$_dsh_dir/files.tsv" || return 1
  sed -n 's/^E	[^	]*	//p' "$_dst_records" > "$_dsh_dir/events.json" || return 1
  if [ -s coverage/lcov.info ]; then cp coverage/lcov.info "$_dsh_dir/lcov.info" || return 1; fi
  printf '%s/%s\n%s\n%s\n' "$DART_TEST_SHARD" "$DART_TEST_SHARDS" "$_dsh_status" "$(pwd -P)" > "$_dsh_dir/shard.txt"
}

# dart_split_merge <events> <report root>
#
# Join the shards under `<report root>/shards` into the events and the coverage
# one job running the whole suite leaves. Fails, and leaves no coverage, unless
# every shard passed and together they ran every test file once: a figure over
# part of the suite is not this project's coverage.
dart_split_merge() {
  _dsm_events="$1"
  _dsm_reports="$2"
  _dsm_from="$_dsm_reports/shards"
  _dsm_result=0
  _dsm_work="$DART_TOOL_REPORT_PATH"
  rm -f coverage/lcov.info
  : > "$_dsm_work/files.tsv"
  echo '{"protocolVersion":"0.1.1","runnerVersion":null,"pid":0,"type":"start","time":0}' > "$_dsm_events"

  if [ "${DART_TEST_SHARDS_RESULT:-}" != 'success' ]; then
    dart_split_error "not every shard passed (the shards finished '${DART_TEST_SHARDS_RESULT:-}'): the failed 'shard <i>/$DART_TEST_SHARDS' jobs say why"
    _dsm_result=1
  fi

  _dsm_shard=1
  while [ "$_dsm_shard" -le "$DART_TEST_SHARDS" ]; do
    _dsm_dir="$_dsm_from/$_dsm_shard"
    if [ "$(sed -n 1p "$_dsm_dir/shard.txt" 2> /dev/null)" != "$_dsm_shard/$DART_TEST_SHARDS" ]; then
      dart_split_error "shard $_dsm_shard/$DART_TEST_SHARDS left nothing to merge: it was stopped, or no runner took it. Run the failed jobs again; every job, only if the artifacts of the others have expired"
      _dsm_result=1
    else
      if [ "$(sed -n 2p "$_dsm_dir/shard.txt")" != '0' ] || [ ! -s "$_dsm_dir/lcov.info" ]; then
        dart_split_error "shard $_dsm_shard/$DART_TEST_SHARDS did not pass"
        _dsm_result=1
      fi
      cat "$_dsm_dir/files.tsv" >> "$_dsm_work/files.tsv"
      # Every shard ran in a workspace of its own, and the reports read one.
      awk -v from="$(sed -n 3p "$_dsm_dir/shard.txt")/" -v to="$(pwd -P)/" '{
        out = ""
        while (i = index($0, from)) { out = out substr($0, 1, i - 1) to; $0 = substr($0, i + length(from)) }
        print out $0
      }' "$_dsm_dir/events.json" >> "$_dsm_events" || _dsm_result=1
    fi
    _dsm_shard=$((_dsm_shard + 1))
  done
  for _dsm_dir in "$_dsm_from"/*; do
    [ -e "$_dsm_dir" ] || continue
    _dsm_shard="${_dsm_dir##*/}"
    case "$_dsm_shard" in
      [1-9] | [1-9][0-9]) [ "$_dsm_shard" -le "$DART_TEST_SHARDS" ] && continue ;;
      *) ;;
    esac
    dart_split_error "'$_dsm_shard' was handed over beside shards 1 to $DART_TEST_SHARDS, and no shard of this run is called that"
    _dsm_result=1
  done

  if ! "$DART_SPLIT_DIR/plan.sh" "$DART_TEST_FILES_PER_PROCESS" "$DART_TEST_SHARDS" > "$_dsm_work/plan.tsv"; then
    _dsm_result=1
  elif ! awk -F '\t' -v shards="$DART_TEST_SHARDS" '
    FILENAME == ARGV[1] { expected[$4] = 1; order[++n] = $4; next }
    { ran[$2]++; if ($1 != "passed") failed[$2] = 1; if (!($2 in expected) && ran[$2] == 1) say("is no test file of this project", $2) }
    function say(what, file) { bad++; if (bad <= 50) print "  " file " " what }
    END {
      for (i = 1; i <= n; i++) {
        if (!(order[i] in ran)) say("was run by no shard", order[i])
        else if (ran[order[i]] > 1) say("was run " ran[order[i]] " times", order[i])
        if (order[i] in failed) say("did not pass", order[i])
      }
      if (bad) { print "  " bad " in all"; exit 1 }
      print n " test file(s), each run once by the " shards " shards"
    }' "$_dsm_work/plan.tsv" "$_dsm_work/files.tsv"; then
    dart_split_error 'the shards did not run every test file once, and green'
    _dsm_result=1
  fi

  if [ "$_dsm_result" -eq 0 ]; then
    mkdir -p coverage
    LC_ALL=C awk -f "$DART_SPLIT_DIR/lcov-join.awk" "$_dsm_from"/*/lcov.info > coverage/lcov.info || _dsm_result=1
  fi
  dart_split_end "$_dsm_result" >> "$_dsm_events"
  # Out of the published reports: they hold what one job leaves there.
  rm -rf "$_dsm_from"
  return "$_dsm_result"
}
