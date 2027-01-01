#!/usr/bin/env sh
set -e

FINAL_EXIT_CODE=0

cleanup() {
  rm -f unit_coverage.txt integration_coverage.txt \
       junit-unit.xml junit-integration.xml
}
trap cleanup EXIT

# GitLab CI/CD steps/jobs leverages this variable to perform other commands
if [ -z "$SCRIPTS_DIR" ]; then
  SCRIPTS_DIR="$(echo "$(dirname "$(realpath "$0")")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi
. "$SCRIPTS_DIR/global/scripts/shared/pinned-versions.sh"

# Resolves GOPATH (GitLab CI/CD just supports cache in the project directory) and
# keeps the resulting module cache out of $TMPDIR, where its read-only entries
# cannot be deleted again.
. "$SCRIPTS_DIR/global/scripts/shared/go-modcache.sh"
resolve_go_paths

# GO_TEST_INTEGRATION_ENV holds dotenv-style `KEY=value` lines, one per line,
# that are exported into the environment of the integration phase's `go test`
# (phase 2 below) and of nothing else: the go command, the compiler and the test
# binaries all inherit them, so a consumer can bound the memory of a large test
# package's compile (`GOMEMLIMIT=6GiB`, `GOGC=50`) or its CPU (`GOMAXPROCS=4`)
# without slowing the unit phase down. Blank lines and lines starting with `#`
# are skipped; empty or unset changes nothing.
#
# Each line is handed to `export` as ONE word, so the value reaches the process
# environment verbatim and is never parsed as shell: quotes, `$` and backticks
# stay literal. A line that is not `NAME=value`, with NAME a valid variable
# name, fails the job here -- before the unit phase spends minutes -- naming its
# line number but never its text, which could hold a value meant to stay out of
# the log. A silently skipped line would leave the limit it carried unapplied,
# and the job would fail later the way the limit exists to prevent.
integration_env_apply() {
  integration_env_line_number=0
  while IFS= read -r integration_env_line; do
    integration_env_line_number=$((integration_env_line_number + 1))
    integration_env_line="${integration_env_line%"$(printf '\r')"}"
    case "$integration_env_line" in
      '' | '#'*) continue ;;
      *) ;;
    esac
    case "$integration_env_line" in
      *[![:space:]]*) ;;
      *) continue ;;
    esac
    integration_env_name="${integration_env_line%%=*}"
    case "$integration_env_name" in
      "$integration_env_line" | '' | [0-9]* | *[!A-Za-z0-9_]*)
        echo "GO_TEST_INTEGRATION_ENV line $integration_env_line_number is not NAME=value (NAME: letters, digits and underscores, not starting with a digit)" >&2
        return 1
        ;;
      *) ;;
    esac
    # shellcheck disable=SC2163  # exports the NAME=value the line holds, by design
    export "$integration_env_line"
  done << EOF
${GO_TEST_INTEGRATION_ENV:-}
EOF
}

# Validated up front, in a subshell, so nothing it exports leaks into phase 1.
if ! (integration_env_apply); then
  exit 1
fi

# GO_TEST_RACE runs the tests under Go's race detector, which reports two goroutines touching the
# same memory without synchronisation. Nothing ran it, so a real data race in a consumer's chart
# drawing showed up only on a developer's machine. It is opt-in and off by default, so no project's
# tests change until it sets it, and it is read from the environment like GO_TEST_INTEGRATION_ENV
# above (a pipeline or variable-group variable; on GitHub Actions the `race` input of `go.yaml`):
#
#   off   (default; also empty or `false`) no race detector
#   unit  (also `true`) the unit phase runs with `-race`
#   all   both phases do; the integration phase then pays the detector's cost, about double the
#         run time on a database-backed suite, so a project opts into it on its own
#
# `-race` needs cgo, and so a C compiler, and it refuses `-covermode=count`. So the run stops with
# the reason when either is missing, before anything installs, and both phases record `atomic`
# coverage when the detector is on, which counts the same blocks and keeps the profiles mergeable.
go_test_race="${GO_TEST_RACE:-off}"
case "$go_test_race" in
  '' | off | false) go_test_race='off' ;;
  true) go_test_race='unit' ;;
  unit | all) ;;
  *)
    echo "WARNING: GO_TEST_RACE='$go_test_race' is none of off, unit, all; the race detector stays off." >&2
    go_test_race='off'
    ;;
esac
cover_mode='count'
unit_race=''
integration_race=''
if [ "$go_test_race" != 'off' ]; then
  go_test_race_cc="$(go env CC)"
  if ! command -v "${go_test_race_cc%% *}" > /dev/null 2>&1; then
    echo "ERROR: GO_TEST_RACE=$go_test_race runs the tests with -race, which needs cgo and so a C compiler," >&2
    echo "       and the compiler '${go_test_race_cc}' (go env CC) is not on PATH. Install one (gcc), or leave GO_TEST_RACE unset." >&2
    exit 1
  fi
  if [ "$(go env CGO_ENABLED)" != '1' ]; then
    echo "ERROR: GO_TEST_RACE=$go_test_race runs the tests with -race, which needs cgo, and cgo is off here" >&2
    echo "       (CGO_ENABLED=$(go env CGO_ENABLED)). Unset CGO_ENABLED or set it to 1, or leave GO_TEST_RACE unset." >&2
    exit 1
  fi
  cover_mode='atomic'
  unit_race='-race'
  if [ "$go_test_race" = 'all' ]; then
    integration_race='-race'
    echo "Race detector: on in the unit and integration phases (GO_TEST_RACE=all)."
  else
    echo "Race detector: on in the unit phase (GO_TEST_RACE=$go_test_race)."
  fi
fi

touch coverage.xml

# find the directories to test
directories=""
[ -d "$(pwd)/cmd" ] && directories="$directories ./cmd/..."
[ -d "$(pwd)/pkg" ] && directories="$directories ./pkg/..."
[ -d "$(pwd)/internal" ] && directories="$directories ./internal/..."

# Fall back to the whole module when none of the conventional directories
# exist. The standard layout is only a convention: a Go module is free to keep
# its packages at the repository root or under a differently named directory,
# and such a project previously failed here before a single test could run --
# adding tests could not fix it, because they would never be discovered.
# Projects that do use cmd/pkg/internal keep their narrower, unchanged scope.
if [ -z "$directories" ]; then
  echo "No cmd/, pkg/ or internal/ directory found - falling back to ./..."
  directories="./..."
fi

# trim leading or trailing spaces
# shellcheck disable=SC2086
directories=$(echo $directories | sed 's/^ *//;s/ *$//')
echo "Testing code in the following directories: $directories"

# A module may keep its shared test kit -- builders, in-memory doubles,
# fixtures -- under a top-level test/ directory, with unit tests that pin the
# kit itself (a double that must write what the real store writes). `go test
# ./...` runs them locally; the list above never named ./test/..., so CI did
# not, and a broken double passed every pipeline. The unit phase now tests it
# too. It stays out of `directories`, and so out of `-coverpkg`: the kit is not
# the code the coverage gate measures, and the integration phase keeps its own
# selection. Under the ./... fall-back it is already included.
test_kit=""
if [ -d "$(pwd)/test" ] && [ "$directories" != "./..." ]; then
  test_kit="./test/..."
  echo "Testing the shared test kit in the unit phase too: $test_kit"
fi

# GO_TEST_SELECTION=affected narrows both phases to the packages a change can
# reach; `all`, the default, runs everything. selection.sh holds the rules, and
# when it falls back to everything, why. It is read from the environment like
# GO_TEST_INTEGRATION_ENV below, and the GitHub path threads a `test_selection`
# input into it. Decided before the tools install, so an unknown value fails
# the job at once. go-test-selection.txt records a narrowed run for whatever
# reads the coverage afterwards: a run of some packages cannot meet a threshold
# set for all of them, so the GitHub coverage gate reports it and does not fail.
. "$SCRIPTS_DIR/global/scripts/languages/golang/test/selection.sh"
rm -f go-test-selection.txt
go_test_selection_prepare || exit 1
unit_targets="$directories${test_kit:+ $test_kit}"
if [ "$GO_TEST_SELECTION_EFFECTIVE" = "affected" ]; then
  echo "affected" > go-test-selection.txt
  if [ -n "$GO_TEST_SELECTION_CHANGED" ]; then
    echo "Test selection: affected packages only. Packages the change touches:"
    echo "$GO_TEST_SELECTION_CHANGED" | sed 's/^/  /'
  else
    echo "Test selection: affected packages only. The change touches no Go package."
  fi
  # shellcheck disable=SC2086
  unit_targets="$(go_test_selection_affected test,unit $directories $test_kit | tr '\n' ' ' | sed 's/ *$//')"
  # shellcheck disable=SC2086
  echo "Test selection: $(echo $unit_targets | wc -w | tr -d ' ') package(s) affected in the unit phase"
else
  echo "Test selection: all packages (${GO_TEST_SELECTION_REASON})"
fi

echo "Installing dependencies..."
# Skip `go install` when the binary is already on disk so CI runs that
# restored a cached Go bin directory (e.g. via `actions/cache@v4` in
# the GitHub Actions test job) can avoid a network round-trip and a
# rebuild on every run. Matches the same pattern already used by
# `govulncheck/run.sh`. Resolves the bin dir from `go env GOBIN` first
# (which `go install` honours when set) and only falls back to
# `$(go env GOPATH)/bin` so the existence checks always reflect where
# `go install` actually drops the binaries.
GOBIN_DIR="$(go env GOBIN)"
[ -n "$GOBIN_DIR" ] || GOBIN_DIR="$(go env GOPATH)/bin"

# PINNED. These three shape the test report and the coverage number the quality
# gate reads, so `@latest` meant the measurement could move without the measured
# code moving.
#
# The presence check is a VERSION STAMP rather than `[ -x <binary> ]`, because
# the restored cache is what defeats a per-binary existence test: the GitHub
# cache key (`...-test-tools-v1`) does not include these versions, so a cache
# populated before a version bump still contains the old binaries, `[ -x ]`
# finds them, and the bump never takes effect. Two of these tools also expose no
# `--version` flag, so the installed versions cannot be read back from the
# binaries themselves. Writing what was installed next to them keeps the cache
# useful (no reinstall when it already matches) while making a bump actually
# reinstall.
GO_TOOLS_STAMP="$GOBIN_DIR/.pipelines-test-tool-versions"
GO_TOOLS_WANTED="gotestsum=$GOTESTSUM_VERSION gocovmerge=$GOCOVMERGE_VERSION gocover-cobertura=$GOCOVER_COBERTURA_VERSION"

if [ "$(cat "$GO_TOOLS_STAMP" 2>/dev/null)" != "$GO_TOOLS_WANTED" ] \
  || [ ! -x "$GOBIN_DIR/gotestsum" ] \
  || [ ! -x "$GOBIN_DIR/gocovmerge" ] \
  || [ ! -x "$GOBIN_DIR/gocover-cobertura" ]; then
  go install "gotest.tools/gotestsum@$GOTESTSUM_VERSION"
  go install "github.com/wadey/gocovmerge@$GOCOVMERGE_VERSION"
  go install "github.com/boumenot/gocover-cobertura@$GOCOVER_COBERTURA_VERSION"
  printf '%s\n' "$GO_TOOLS_WANTED" > "$GO_TOOLS_STAMP"
fi

echo ""
echo "=========================================="
echo "PHASE 1: RUNNING UNIT TESTS"
echo "Started at: $(date '+%Y-%m-%d %H:%M:%S')"
echo "=========================================="
unit_start_time=$(date +%s)

if [ -z "$unit_targets" ]; then
  echo "No affected package in the unit phase - nothing to run."
  echo "mode: $cover_mode" > unit_coverage.txt
else
  # shellcheck disable=SC2086
  "$GOBIN_DIR"/gotestsum \
    --format pkgname \
    --junitfile junit-unit.xml \
    -- -tags test,unit $unit_race \
    -coverpkg="$(echo $directories | tr ' ' ',')" \
    -covermode="$cover_mode" \
    -coverprofile=unit_coverage.txt \
    $unit_targets || UNIT_EXIT_CODE=$?
fi

unit_end_time=$(date +%s)
unit_duration=$((unit_end_time - unit_start_time))

if [ -n "$UNIT_EXIT_CODE" ] && [ "$UNIT_EXIT_CODE" -ne 0 ]; then
  if grep -q '<testsuites.*failures="0"' junit-unit.xml 2>/dev/null; then
    echo "⚠ Unit tests passed with warnings (covdata tool missing) - continuing..."
  else
    FINAL_EXIT_CODE=$UNIT_EXIT_CODE
  fi
fi

echo "✓ Unit tests phase completed at $(date '+%Y-%m-%d %H:%M:%S') (took ${unit_duration}s)"
echo ""

# run integration tests
echo "=========================================="
echo "PHASE 2: RUNNING INTEGRATION TESTS"
echo "Started at: $(date '+%Y-%m-%d %H:%M:%S')"
echo "=========================================="
integration_start_time=$(date +%s)

# TODO: this should be in another step to run in parallel along the unit tests

# Narrow this phase to the packages that actually gain test files under the
# `integration` tag. Phase 1 above runs `-tags test,unit`, and this phase used
# to run the SAME package list with `-tags integration` -- which is only
# harmless when every unit test carries a `unit` build tag. A consumer whose
# unit tests are untagged (the Go default, and what a plain `go test ./...`
# runs) has them compiled into both phases, so the entire unit suite runs a
# second time here, serially under `-p 1`, and every test is reported twice in
# the merged `junit.xml`. Narrowing costs two `go list` calls and removes both
# the wasted wall time and the duplicated test counts.
#
# The selection compares, per package, the test files visible WITH the tag
# against the ones visible without it, and keeps only the packages where the tag
# makes at least one file APPEAR. Four details are load-bearing:
#
#   1. `-e` is mandatory. Every element of a pipeline runs in its own subshell
#      that inherits `set -e`, so a `go list` exiting non-zero -- one unresolved
#      import anywhere in the module is enough -- would kill the brace group
#      before the second `go list` ever ran. The pipeline reports `sort`'s
#      status, so it still exits 0 and `set -e` never fires: `plain` stays
#      empty, every tagged package then compares as unique, and the narrowing
#      silently reverts to running everything, which is exactly the bug this
#      block exists to fix. `-e` reports those errors in the package's Error
#      field and exits 0, keeping both lists complete and comparable.
#   2. The test is a set DIFFERENCE, not an inequality: a package qualifies only
#      when some file is present WITH the tag and absent without it. Inequality
#      alone is too weak, and the gap is not academic. A package holding one
#      untagged test beside one `!integration` test presents a SMALLER list under
#      the tag while gaining nothing; an inequality would select it, and the
#      untagged test it still carries would run a second time here -- the exact
#      duplication this block exists to remove. The same rule excludes a package
#      that loses ALL of its tests, which `go test` would otherwise have failed
#      outright with "build constraints exclude all Go files".
#   3. It compares file LISTS, not counts, so a package that swaps one
#      `!integration` file for one `integration` file is still selected: the
#      counts match, but the tagged file is new, so the difference is non-empty.
#   4. An empty result must skip the phase rather than fall through. `go test`
#      with no package argument tests the current directory, which at a module
#      root is either a hard error or, worse, quietly the wrong suite.
#
# The trailing `sort` is not cosmetic: awk iterates `for (pkg in ...)` in an
# unspecified order, and a serial `-p 1` run deserves a reproducible log.
# shellcheck disable=SC2086
integration_directories=$(
  {
    go list -e -tags integration -f 'T {{.ImportPath}} {{.TestGoFiles}} {{.XTestGoFiles}}' $directories
    go list -e                   -f 'U {{.ImportPath}} {{.TestGoFiles}} {{.XTestGoFiles}}' $directories
  } | awk '
      { kind = $1; key = $2; $1 = ""; $2 = ""; files = $0 }
      kind == "T" { tagged[key] = files; next }
                  { plain[key] = files }
      END {
        for (pkg in tagged) {
          split("", without)
          total = split(plain[pkg], plain_files, /[][ ]+/)
          for (i = 1; i <= total; i++) {
            if (plain_files[i] != "") { without[plain_files[i]] = 1 }
          }
          total = split(tagged[pkg], tagged_files, /[][ ]+/)
          for (i = 1; i <= total; i++) {
            if (tagged_files[i] != "" && !(tagged_files[i] in without)) {
              print pkg
              break
            }
          }
        }
      }
    ' | sort
)

integration_skip=""
if [ -z "$integration_directories" ]; then
  integration_skip="No package adds test files under the 'integration' tag - skipping this phase."
elif [ "$GO_TEST_SELECTION_EFFECTIVE" = "affected" ]; then
  # shellcheck disable=SC2086
  integration_directories="$(go_test_selection_affected integration $integration_directories)"
  echo "Test selection: $(printf '%s' "$integration_directories" | grep -c .) package(s) affected in the integration phase"
  [ -n "$integration_directories" ] \
    || integration_skip="No affected package adds test files under the 'integration' tag - skipping this phase."
fi

if [ -n "$integration_skip" ]; then
  echo "$integration_skip"
  # A lone mode line parses as zero coverage blocks, so phase 3 merges it with
  # the unit profile and emits that profile unchanged. Writing the file matters:
  # the merge step branches on its presence.
  echo "mode: $cover_mode" > integration_coverage.txt
else
  echo "Testing integration code in the following packages:"
  echo "$integration_directories" | sed 's/^/  /'

  # `-coverpkg` deliberately stays the FULL directory set rather than the
  # narrowed one, so the denominator of the coverage ratio is identical to what
  # it was before this narrowing existed.
  #
  # GO_TEST_INTEGRATION_PARALLEL controls how many test binaries `go test`
  # runs concurrently in this phase (`-p`). The default stays 1 because most
  # consumers' integration suites assume exclusive access to shared fixtures
  # (an embedded PostgreSQL on a fixed port, for one); a consumer whose
  # fixtures allocate per-instance resources can raise it to cut the phase's
  # wall time.
  #
  # It is read from the environment of the job that runs this script. On
  # GitLab CI and Azure DevOps a pipeline variable IS that environment, so
  # setting one is enough. On GitHub Actions it is NOT: a workflow that
  # `uses:` a reusable workflow cannot pass arbitrary environment variables
  # into it -- only `inputs` and `secrets` cross that boundary -- so an `env:`
  # at the call site would silently never arrive. The GitHub path therefore
  # threads an `integration_parallel` INPUT through `go.yaml` into the test
  # action, which maps it onto this variable.
  #
  # GO_TEST_INTEGRATION_TIMEOUT is `go test`'s `-timeout` for this phase: the
  # limit on each test binary, not on the phase. Go's own default is 10m, and an
  # integration package that drives a real database through hundreds of flows
  # can need most of that on a quiet runner, then die as `panic: test timed out
  # after 10m0s` as soon as the runner is busy -- with nothing actually hung.
  # 30m still bounds a genuine hang. `0` disables the limit. It is read from the
  # environment like the variable above, and the GitHub path threads an
  # `integration_timeout` input into it the same way, because a package that
  # keeps growing reaches any fixed limit in the end: one took 22 to 28 minutes
  # on normal runs and then failed a release on a busy runner at 30.
  #
  # GO_TEST_INTEGRATION_ENV (see `integration_env_apply` above) is applied in
  # the subshell below, so its variables reach this `gotestsum` -- and the go
  # command, compiler and test binaries under it -- and nothing that runs after
  # it. It is read from the environment like the two variables above, and the
  # GitHub path threads an `integration_env` input into it the same way. Its
  # main use is memory: one test package with hundreds of files can need more
  # memory to COMPILE than a runner allows a job, and only this phase builds
  # it, so a `GOMEMLIMIT` here keeps the compiler under that ceiling (at the
  # price of more GC CPU) without touching the unit phase.
  # shellcheck disable=SC2086
  (
    integration_env_apply || exit 1
    exec "$GOBIN_DIR"/gotestsum \
      --format pkgname \
      --junitfile junit-integration.xml \
      -- -p "${GO_TEST_INTEGRATION_PARALLEL:-1}" -tags integration $integration_race \
      -timeout "${GO_TEST_INTEGRATION_TIMEOUT:-30m}" \
      -coverpkg="$(echo $directories | tr ' ' ',')" \
      -covermode="$cover_mode" \
      -coverprofile=integration_coverage.txt \
      $integration_directories
  ) || INTEGRATION_EXIT_CODE=$?
fi

integration_end_time=$(date +%s)
integration_duration=$((integration_end_time - integration_start_time))

if [ -n "$INTEGRATION_EXIT_CODE" ] && [ "$INTEGRATION_EXIT_CODE" -ne 0 ]; then
  if grep -q '<testsuites.*failures="0"' junit-integration.xml 2>/dev/null; then
    echo "⚠ Integration tests passed with warnings (covdata tool missing) - continuing..."
  else
    FINAL_EXIT_CODE=$INTEGRATION_EXIT_CODE
  fi
fi

echo "✓ Integration tests phase completed at $(date '+%Y-%m-%d %H:%M:%S') (took ${integration_duration}s)"
echo ""

echo "=========================================="
echo "PHASE 3: GENERATING COVERAGE REPORTS"
echo "Started at: $(date '+%Y-%m-%d %H:%M:%S')"
echo "=========================================="
reports_start_time=$(date +%s)

# Try to merge coverage files with gocovmerge, fallback if it fails due to overlap merge issues
if ! "$GOBIN_DIR"/gocovmerge unit_coverage.txt integration_coverage.txt > coverage.txt 2>/dev/null; then
  echo "⚠ gocovmerge failed due to overlapping coverage blocks - using fallback strategy"
  
  # Fallback: Merge coverage files by summing coverage counts for overlapping blocks
  if [ -f unit_coverage.txt ] && [ -f integration_coverage.txt ] && [ -s unit_coverage.txt ] && [ -s integration_coverage.txt ]; then
    # Get the mode from the first file
    unit_mode=$(head -n 1 unit_coverage.txt)
    integration_mode=$(head -n 1 integration_coverage.txt)
    
    if [ "$unit_mode" = "$integration_mode" ]; then
      echo "$unit_mode" > coverage.txt
      
      # Extract coverage lines (skip mode line) and merge by summing coverage
      (tail -n +2 unit_coverage.txt; tail -n +2 integration_coverage.txt) | sort | awk '
      BEGIN { FS=" "; OFS=" " }
      {
        # Extract file:start.startcol,end.endcol as the key
        file_block = $1
        num_stmt = $(NF-1)
        count = $NF
        
        if (file_block in blocks) {
          # If we have seen this block before, sum the coverage counts
          blocks[file_block] = blocks[file_block] + count
        } else {
          # New block, store it
          blocks[file_block] = count
          statements[file_block] = num_stmt
          # Store the original line structure for reconstruction
          split($0, parts, " ")
          for (i = 1; i < NF-1; i++) {
            line_parts[file_block] = line_parts[file_block] parts[i] " "
          }
        }
      }
      END {
        # Output all blocks with summed coverage
        for (block in blocks) {
          print line_parts[block] statements[block] " " blocks[block]
        }
      }' | sort >> coverage.txt
      
      echo "✓ Coverage files merged using intelligent fallback (summed coverage per block)"
    else
      echo "⚠ Coverage modes differ between unit and integration tests"
      echo "⚠ Using unit test coverage only"
      cp unit_coverage.txt coverage.txt
    fi
  elif [ -f unit_coverage.txt ] && [ -s unit_coverage.txt ]; then
    echo "⚠ Using unit test coverage only (integration coverage missing or empty)"
    cp unit_coverage.txt coverage.txt
  elif [ -f integration_coverage.txt ] && [ -s integration_coverage.txt ]; then
    echo "⚠ Using integration test coverage only (unit coverage missing or empty)"
    cp integration_coverage.txt coverage.txt
  else
    echo "⚠ No valid coverage files found, creating empty coverage report"
    echo "mode: $cover_mode" > coverage.txt
  fi
  
  echo "✓ Coverage report generated using fallback strategy"
else
  echo "✓ Coverage files merged successfully with gocovmerge"
fi

# Merge JUnit XML files from both test phases into a single report.
# Strip XML headers and the outer <testsuites> wrapper from each file,
# keeping all inner <testsuite> elements (one per package).
extract_testsuites() {
  testsuites_file="$1"
  [ -f "$testsuites_file" ] || return 0
  sed '/<\?xml /d; /<testsuites/d; /<\/testsuites>/d' "$testsuites_file" 2>/dev/null || true
}
{
  echo '<?xml version="1.0" encoding="UTF-8"?>'
  echo '<testsuites>'
  extract_testsuites junit-unit.xml
  extract_testsuites junit-integration.xml
  echo '</testsuites>'
} > junit.xml

go tool cover -func coverage.txt
if [ "$GO_TEST_SELECTION_EFFECTIVE" = "affected" ]; then
  echo "Test selection: this run tested the affected packages only, so the coverage above is"
  echo "partial and no coverage threshold is enforced on it."
fi

# GO_COVERAGE_IGNORE_GENERATED=true leaves generated files -- those carrying Go's
# `// Code generated ... DO NOT EDIT.` header -- out of cobertura.xml, the report a
# platform renders. A generated parser is why it exists: Azure's report repeats a
# file's whole source on the page of every class in that file, so a large parser
# with hundreds of classes writes gigabytes of HTML, can fill the agent's disk and
# end the job at its time limit with every test passed.
#
# It is off by default because it moves the percentage the report shows. Only the
# report changes: coverage.txt stays whole, so the summary above, the coverage gate
# and SonarQube, which all read it, see what they always saw.
#
# It is read from the environment like the GO_TEST_INTEGRATION_* variables, and the
# GitHub path threads a `coverage_ignore_generated` input into it. The comparison
# folds case because Azure DevOps stringifies a `boolean` template parameter as
# `True`, which a strict `= "true"` would silently read as off.
case "$(printf '%s' "${GO_COVERAGE_IGNORE_GENERATED:-false}" | tr '[:upper:]' '[:lower:]')" in
  true | 1 | yes)
    echo "Leaving generated files out of cobertura.xml (GO_COVERAGE_IGNORE_GENERATED)."
    "$GOBIN_DIR"/gocover-cobertura -ignore-gen-files < coverage.txt > cobertura.xml
    ;;
  *)
    "$GOBIN_DIR"/gocover-cobertura < coverage.txt > cobertura.xml
    ;;
esac

reports_end_time=$(date +%s)
reports_duration=$((reports_end_time - reports_start_time))
echo "✓ Coverage reports generated successfully at $(date '+%Y-%m-%d %H:%M:%S') (took ${reports_duration}s)"
echo "=========================================="

exit $FINAL_EXIT_CODE
