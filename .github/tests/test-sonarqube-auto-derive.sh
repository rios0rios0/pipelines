#!/usr/bin/env bash
# Validation script for SonarQube auto-derivation of projectKey and projectName
# Tests the normalize_sonar_key function and auto-derivation logic in
# global/scripts/tools/sonarqube/run.sh, plus the test-classification defaults,
# the first-party acceptance of `githubactions:S7637` findings, and the retry of
# a scanner run that failed because the server was briefly away
# (global/scripts/tools/sonarqube/retry.sh), for sonar-scanner and for the npm
# scanner, together with the templates that run the latter.

set -euo pipefail

IGNORED_ISSUES_KEY='multicriteria'

echo "=== Testing SonarQube Auto-Derivation Logic ==="
echo ""

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SONAR_SCRIPT="$SCRIPT_DIR/../../global/scripts/tools/sonarqube/run.sh"
RETRY_SCRIPT="$REPO_ROOT/global/scripts/tools/sonarqube/retry.sh"

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

# What a failure message prints where a `grep` found nothing. Named because the
# word carries meaning in those messages -- it says the key is absent rather
# than present and wrong, which is a different bug -- and it is repeated once
# per assertion.
MISSING='missing'

TESTS_PASSED=0
TESTS_FAILED=0

print_result() {
  local result=$1
  local message=$2
  if [[ "$result" == 0 ]]; then
    echo -e "${GREEN}  PASS: $message${NC}"
    ((TESTS_PASSED++)) || true
  else
    echo -e "${RED}  FAIL: $message${NC}"
    ((TESTS_FAILED++)) || true
  fi
}

TEST_DIR="$(mktemp -d)" || exit 1
cleanup() { rm -rf "$TEST_DIR"; }
trap cleanup EXIT

# Extract the normalize_sonar_key function from run.sh for isolated testing
eval "$(sed -n '/^normalize_sonar_key()/,/^}/p' "$SONAR_SCRIPT")"

# CI platform variables that must be scrubbed between tests to prevent the
# runner's own environment (e.g. GITHUB_REPOSITORY on GitHub Actions) from
# leaking into the derivation logic.
CI_VARS="GITHUB_REPOSITORY SYSTEM_TEAMPROJECT BUILD_REPOSITORY_NAME CI_PROJECT_PATH CI_PROJECT_NAME SONAR_PROJECT_KEY SONAR_PROJECT_NAME SONAR_FIRST_PARTY_OWNERS SONARQUBE_ATTEMPTS SONARQUBE_RETRY_DELAY"

# Optional directory whose contents are copied into the work directory before
# the script runs: the `.github/workflows` fixtures of the S7637 tests. Set it
# through run_with_fixtures rather than by hand.
FIXTURES_DIR=""

# Put two stubs first on PATH, in bin/ under the current directory: the scanner
# command named $1, which replays what plan_scanner_call queued for each call,
# succeeds silently otherwise and notes its arguments, and a `sleep` that records
# the wait instead of waiting.
stub_scanner() {
  local name=$1
  export PATH="$PWD/bin:$PATH"
  mkdir -p bin
  cat > "bin/$name" <<'STUB'
#!/usr/bin/env sh
calls=$(($(cat .scanner-calls 2>/dev/null || echo 0) + 1))
echo "$calls" > .scanner-calls
echo "$*" > .scanner-arguments
if [ -f ".scanner-plan/$calls.out" ]; then cat ".scanner-plan/$calls.out"; fi
if [ -f ".scanner-plan/$calls.rc" ]; then exit "$(cat ".scanner-plan/$calls.rc")"; fi
exit 0
STUB
  cat > bin/sleep <<'STUB'
#!/usr/bin/env sh
printf '%s\n' "$1" >> .scanner-sleeps
STUB
  chmod +x "bin/$name" bin/sleep
}

# Run the auto-derivation logic in an isolated subshell with a clean environment.
# Usage: props=$(run_derivation [starter-properties-file] [-- VAR1=val1 VAR2=val2 ...])
# All CI_VARS are unset, then only the explicitly passed VAR=val pairs are exported.
# The script's output lands in run.log next to the returned properties file, and
# its exit code in exit-code.
run_derivation() {
  local workdir
  local rc=0
  workdir="$(mktemp -d "$TEST_DIR/workdir-XXXXXX")" || exit 1

  # Parse arguments: optional properties file, then optional -- VAR=val pairs
  local props_file=""
  local -a env_pairs=()
  local past_separator=false
  for arg in "$@"; do
    if [[ "$arg" = "--" ]]; then
      past_separator=true
      continue
    fi
    if $past_separator; then
      env_pairs+=("$arg")
    else
      props_file="$arg"
    fi
  done

  # Copy a starter properties file if provided, otherwise create empty
  if [[ -n "$props_file" ]] && [[ -f "$props_file" ]]; then
    cp "$props_file" "$workdir/sonar-project.properties"
  else
    touch "$workdir/sonar-project.properties"
  fi

  # Copy the workflow fixtures, when a test provides them
  if [[ -n "$FIXTURES_DIR" ]]; then
    cp -R "$FIXTURES_DIR/." "$workdir/"
  fi

  # Write env pairs to a sidecar file for the subshell to source after scrubbing
  local envfile="$workdir/.test-env"
  : > "$envfile"
  for pair in "${env_pairs[@]+"${env_pairs[@]}"}"; do
    local var="${pair%%=*}"
    local val="${pair#*=}"
    printf 'export %s='\''%s'\''\n' "$var" "$val" >> "$envfile"
  done

  # Initialize a git repo so `git describe` doesn't fail fatally
  (
    cd "$workdir" || exit 1
    git init -q
    git config user.email 'test@test.com'
    git config user.name 'test'
    git commit --allow-empty -m 'init' -q
  )

  # Run the script in a subshell with a scrubbed environment
  (
    cd "$workdir" || exit 1

    # Scrub all CI platform variables
    for v in $CI_VARS; do
      unset "$v" 2>/dev/null || true
    done

    # Apply only the caller-specified variables
    # shellcheck disable=SC1091
    . "$workdir/.test-env"

    stub_scanner sonar-scanner

    # run.sh is sourced below, so its `$0` is this suite and cannot tell it where
    # the scripts are, which it needs to find retry.sh.
    export SCRIPTS_DIR="$REPO_ROOT"

    # `SONAR_SCRIPT` is built from `SCRIPT_DIR` at the top of this file, so the target IS
    # knowable -- it is just not a literal. `source-path=SCRIPTDIR` makes the directive
    # resolve the same way the assignment does, from this script's own directory, so it
    # holds whatever working directory ShellCheck is invoked from.
    # shellcheck source-path=SCRIPTDIR
    # shellcheck source=../../global/scripts/tools/sonarqube/run.sh
    . "$SONAR_SCRIPT"
  ) > "$workdir/run.log" 2>&1 || rc=$?
  echo "$rc" > "$workdir/exit-code"

  echo "$workdir/sonar-project.properties"
}

# Same as run_derivation, with the first argument naming a fixture directory
# copied into the work directory before the script runs.
# Usage: props=$(run_with_fixtures fixture-dir [starter-properties-file] [-- VAR=val ...])
run_with_fixtures() {
  local fixtures=$1
  shift
  FIXTURES_DIR="$fixtures" run_derivation "$@"
}

# Print the path of the log written by the run that produced a properties file.
run_log() {
  local properties_file="$1"
  echo "$(dirname "$properties_file")/run.log"
}

# Print the exit code of the run that produced a properties file.
run_exit_code() {
  local props=$1
  cat "$(dirname "$props")/exit-code"
}

# Print how many times that run called sonar-scanner.
scanner_calls() {
  local props=$1
  cat "$(dirname "$props")/.scanner-calls" 2>/dev/null || echo 0
}

# Print the waits that run asked `sleep` for, space separated, oldest first.
scanner_sleeps() {
  local props=$1
  local sleeps
  sleeps="$(dirname "$props")/.scanner-sleeps"
  [[ -f "$sleeps" ]] || return 0
  tr '\n' ' ' < "$sleeps" | sed 's/ $//'
}

# Queue what the stub scanner does on the given call of a run: print the output,
# then exit with the code. A call with nothing queued succeeds silently, which
# is all the derivation tests need. The plan lives in a fixture directory, which
# run_with_fixtures copies into the work directory.
# Usage: plan_scanner_call fixture-dir call-number exit-code output
plan_scanner_call() {
  local fixtures=$1
  local call=$2
  local exit_code=$3
  local output=$4
  mkdir -p "$fixtures/.scanner-plan"
  printf '%s\n' "$output" > "$fixtures/.scanner-plan/$call.out"
  printf '%s\n' "$exit_code" > "$fixtures/.scanner-plan/$call.rc"
}

# Run `retry.sh yarn sonar`, as the JavaScript templates do, with the plan of a
# fixture directory queued for `yarn`. Prints a path beside the run's records,
# which is what run_log, run_exit_code, scanner_calls and scanner_sleeps take.
# Usage: run=$(run_yarn_sonar fixture-dir [VAR=val ...])
run_yarn_sonar() {
  local fixtures=$1
  shift
  local workdir
  local rc=0
  workdir="$(mktemp -d "$TEST_DIR/yarn-XXXXXX")" || exit 1
  cp -R "$fixtures/." "$workdir/"
  (
    cd "$workdir" || exit 1
    unset SONARQUBE_ATTEMPTS SONARQUBE_RETRY_DELAY
    stub_scanner yarn
    env "$@" "$RETRY_SCRIPT" yarn sonar
  ) > "$workdir/run.log" 2>&1 || rc=$?
  echo "$rc" > "$workdir/exit-code"
  echo "$workdir/run.log"
}

# Create an empty fixture tree with a `.github/workflows` directory and print its path.
make_fixtures() {
  local dir
  dir="$(mktemp -d "$TEST_DIR/fixtures-XXXXXX")" || exit 1
  mkdir -p "$dir/.github/workflows"
  echo "$dir"
}

# Number of lines defining exactly the given key (`key=`), as the scanner reads them.
count_key() {
  local property_key="$1" properties_file="$2"
  grep -c "^$(printf '%s' "$property_key" | sed 's/\./\\./g')=" "$properties_file" || true
}

# The values run.sh derives when sonar-project.properties classifies nothing.
TEST_PATTERNS='**/*_test.go,**/test/**,**/tests/**,**/test_*.py,**/*_test.py,**/conftest.py,**/*.test.ts,**/*.test.tsx,**/*.spec.ts,**/*.spec.tsx,**/*.test.js,**/*.spec.js,**/__tests__/**,**/src/test/**,**/*Tests/**,**/*.Tests/**,**/spec/**'
GENERATED_PATTERNS='**/vendor/**,**/node_modules/**,**/build/**,**/dist/**,**/coverage/**,**/.pipelines/**'

# A consumer workflow as the 17 rios0rios0 repositories ship it: a job-level
# reusable workflow and a step-level composite action, both floating on `main`,
# in the two quoting styles the repositories use.
FIRST_PARTY_WORKFLOW=$(cat <<'EOF'
name: 'default'
on:
  push:
    branches: [ 'main' ]
jobs:
  default:
    uses: 'rios0rios0/pipelines/.github/workflows/go-binary.yaml@main'
    secrets: inherit
  scripts:
    runs-on: 'ubuntu-latest'
    steps:
      - uses: rios0rios0/pipelines/github/global/abstracts/scripts-repo@main
EOF
)

# =============================================================================
# Test 1: normalize_sonar_key replaces '/' with '_'
# =============================================================================
echo "TEST 1: normalize_sonar_key — slashes replaced"
result=$(normalize_sonar_key "owner/repo")
print_result "$([[ "$result" = "owner_repo" ]] && echo 0 || echo 1)" \
  "owner/repo -> '$result' (expected 'owner_repo')"

# =============================================================================
# Test 2: normalize_sonar_key replaces spaces with '_'
# =============================================================================
echo "TEST 2: normalize_sonar_key — spaces replaced"
result=$(normalize_sonar_key "my project name")
print_result "$([[ "$result" = "my_project_name" ]] && echo 0 || echo 1)" \
  "my project name -> '$result' (expected 'my_project_name')"

# =============================================================================
# Test 3: normalize_sonar_key replaces unsupported characters
# =============================================================================
echo "TEST 3: normalize_sonar_key — unsupported chars replaced"
result=$(normalize_sonar_key "org/repo@feature#1")
print_result "$([[ "$result" = "org_repo_feature_1" ]] && echo 0 || echo 1)" \
  "org/repo@feature#1 -> '$result' (expected 'org_repo_feature_1')"

# =============================================================================
# Test 4: normalize_sonar_key preserves allowed characters
# =============================================================================
echo "TEST 4: normalize_sonar_key — allowed chars preserved"
result=$(normalize_sonar_key "my-project_v1.0:key")
print_result "$([[ "$result" = "my-project_v1.0:key" ]] && echo 0 || echo 1)" \
  "my-project_v1.0:key -> '$result' (expected 'my-project_v1.0:key')"

# =============================================================================
# Test 5: Existing sonar.projectKey is NOT overwritten
# =============================================================================
echo "TEST 5: Existing projectKey preserved"
cat > "$TEST_DIR/existing-key.properties" << 'EOF'
sonar.projectKey=my-existing-key
EOF
props=$(run_derivation "$TEST_DIR/existing-key.properties" -- GITHUB_REPOSITORY=owner/repo)
if grep -q 'sonar.projectKey=my-existing-key' "$props" && \
   [[ "$(grep -c 'sonar.projectKey=' "$props")" -eq 1 ]]; then
  print_result 0 "existing projectKey not overwritten"
else
  print_result 1 "existing projectKey was overwritten or duplicated"
fi

# =============================================================================
# Test 6: Existing sonar.projectName is NOT overwritten
# =============================================================================
echo "TEST 6: Existing projectName preserved"
cat > "$TEST_DIR/existing-name.properties" << 'EOF'
sonar.projectName=My Existing Name
EOF
props=$(run_derivation "$TEST_DIR/existing-name.properties" -- GITHUB_REPOSITORY=owner/repo)
if grep -q 'sonar.projectName=My Existing Name' "$props" && \
   [[ "$(grep -c 'sonar.projectName=' "$props")" -eq 1 ]]; then
  print_result 0 "existing projectName not overwritten"
else
  print_result 1 "existing projectName was overwritten or duplicated"
fi

# =============================================================================
# Test 7: SONAR_PROJECT_KEY env var override
# =============================================================================
echo "TEST 7: SONAR_PROJECT_KEY env var override"
props=$(run_derivation -- SONAR_PROJECT_KEY=custom-key GITHUB_REPOSITORY=owner/repo)
if grep -q 'sonar.projectKey=custom-key' "$props"; then
  print_result 0 "SONAR_PROJECT_KEY override used"
else
  print_result 1 "SONAR_PROJECT_KEY override not used"
fi

# =============================================================================
# Test 8: SONAR_PROJECT_NAME env var override
# =============================================================================
echo "TEST 8: SONAR_PROJECT_NAME env var override"
props=$(run_derivation -- "SONAR_PROJECT_NAME=Custom Name" GITHUB_REPOSITORY=owner/repo)
if grep -q 'sonar.projectName=Custom Name' "$props"; then
  print_result 0 "SONAR_PROJECT_NAME override used"
else
  print_result 1 "SONAR_PROJECT_NAME override not used"
fi

# =============================================================================
# Test 9: GitHub — derives key from GITHUB_REPOSITORY
# =============================================================================
echo "TEST 9: GitHub — projectKey from GITHUB_REPOSITORY"
props=$(run_derivation -- GITHUB_REPOSITORY=myorg/my-repo)
if grep -q 'sonar.projectKey=myorg_my-repo' "$props"; then
  print_result 0 "GitHub projectKey derived correctly"
else
  print_result 1 "GitHub projectKey derivation failed (contents: $(grep 'sonar.projectKey' "$props" 2>/dev/null || echo "$MISSING"))"
fi

# =============================================================================
# Test 10: GitHub — derives name from GITHUB_REPOSITORY
# =============================================================================
echo "TEST 10: GitHub — projectName from GITHUB_REPOSITORY"
props=$(run_derivation -- GITHUB_REPOSITORY=myorg/my-repo)
if grep -q 'sonar.projectName=my-repo' "$props"; then
  print_result 0 "GitHub projectName derived correctly"
else
  print_result 1 "GitHub projectName derivation failed (contents: $(grep 'sonar.projectName' "$props" 2>/dev/null || echo "$MISSING"))"
fi

# =============================================================================
# Test 11: Azure DevOps — derives key from SYSTEM_TEAMPROJECT + BUILD_REPOSITORY_NAME
# =============================================================================
echo "TEST 11: Azure DevOps — projectKey from SYSTEM_TEAMPROJECT + BUILD_REPOSITORY_NAME"
props=$(run_derivation -- SYSTEM_TEAMPROJECT=MyProject BUILD_REPOSITORY_NAME=my-repo)
if grep -q 'sonar.projectKey=MyProject_my-repo' "$props"; then
  print_result 0 "Azure DevOps projectKey derived correctly"
else
  print_result 1 "Azure DevOps projectKey derivation failed (contents: $(grep 'sonar.projectKey' "$props" 2>/dev/null || echo "$MISSING"))"
fi

# =============================================================================
# Test 12: Azure DevOps — derives name from SYSTEM_TEAMPROJECT/BUILD_REPOSITORY_NAME
# =============================================================================
echo "TEST 12: Azure DevOps — projectName from SYSTEM_TEAMPROJECT/BUILD_REPOSITORY_NAME"
props=$(run_derivation -- SYSTEM_TEAMPROJECT=MyProject BUILD_REPOSITORY_NAME=my-repo)
if grep -q 'sonar.projectName=MyProject/my-repo' "$props"; then
  print_result 0 "Azure DevOps projectName derived correctly"
else
  print_result 1 "Azure DevOps projectName derivation failed (contents: $(grep 'sonar.projectName' "$props" 2>/dev/null || echo "$MISSING"))"
fi

# =============================================================================
# Test 13: GitLab — derives key from CI_PROJECT_PATH
# =============================================================================
echo "TEST 13: GitLab — projectKey from CI_PROJECT_PATH"
props=$(run_derivation -- CI_PROJECT_PATH=group/subgroup/my-repo CI_PROJECT_NAME=my-repo)
if grep -q 'sonar.projectKey=group_subgroup_my-repo' "$props"; then
  print_result 0 "GitLab projectKey derived correctly"
else
  print_result 1 "GitLab projectKey derivation failed (contents: $(grep 'sonar.projectKey' "$props" 2>/dev/null || echo "$MISSING"))"
fi

# =============================================================================
# Test 14: GitLab — derives name from CI_PROJECT_NAME
# =============================================================================
echo "TEST 14: GitLab — projectName from CI_PROJECT_NAME"
props=$(run_derivation -- CI_PROJECT_PATH=group/subgroup/my-repo CI_PROJECT_NAME=my-repo)
if grep -q 'sonar.projectName=my-repo' "$props"; then
  print_result 0 "GitLab projectName derived correctly"
else
  print_result 1 "GitLab projectName derivation failed (contents: $(grep 'sonar.projectName' "$props" 2>/dev/null || echo "$MISSING"))"
fi

# =============================================================================
# Test 15: No CI variables — no derivation
# =============================================================================
echo "TEST 15: No CI variables — no derivation"
props=$(run_derivation)
if ! grep -q 'sonar.projectKey=' "$props" && ! grep -q 'sonar.projectName=' "$props"; then
  print_result 0 "no derivation when no CI variables set"
else
  print_result 1 "unexpected derivation occurred without CI variables"
fi

# =============================================================================
# Test 16: Test classification — defaults derived when the file has none
# =============================================================================
echo "TEST 16: Test classification — defaults derived when absent"
props=$(run_derivation -- GITHUB_REPOSITORY=owner/repo)
if grep -Fxq 'sonar.sources=.' "$props" && \
   grep -Fxq 'sonar.tests=.' "$props" && \
   grep -Fxq "sonar.test.inclusions=$TEST_PATTERNS" "$props" && \
   grep -Fxq "sonar.exclusions=$TEST_PATTERNS,$GENERATED_PATTERNS" "$props" && \
   grep -Fxq 'sonar.test.exclusions=**/vendor/**,**/node_modules/**' "$props"; then
  print_result 0 "sources, tests, test.inclusions, exclusions and test.exclusions derived"
else
  print_result 1 "test classification defaults missing or wrong (contents: $(grep -E 'sonar\.(sources|tests|test\.inclusions|exclusions|test\.exclusions)=' "$props" 2>/dev/null || echo "$MISSING"))"
fi

# =============================================================================
# Test 17: Test classification — repository values are NOT overridden
# =============================================================================
echo "TEST 17: Test classification — existing keys preserved"
cat > "$TEST_DIR/existing-scope.properties" << 'EOF'
sonar.sources=src
sonar.tests=qa
sonar.test.inclusions=qa/**/*_spec.rb
sonar.exclusions=src/generated/**
sonar.test.exclusions=qa/fixtures/**
EOF
props=$(run_derivation "$TEST_DIR/existing-scope.properties" -- GITHUB_REPOSITORY=owner/repo)
if grep -Fxq 'sonar.sources=src' "$props" && [[ "$(count_key sonar.sources "$props")" == 1 ]] && \
   grep -Fxq 'sonar.tests=qa' "$props" && [[ "$(count_key sonar.tests "$props")" == 1 ]] && \
   grep -Fxq 'sonar.test.inclusions=qa/**/*_spec.rb' "$props" && [[ "$(count_key sonar.test.inclusions "$props")" == 1 ]] && \
   grep -Fxq 'sonar.exclusions=src/generated/**' "$props" && [[ "$(count_key sonar.exclusions "$props")" == 1 ]] && \
   grep -Fxq 'sonar.test.exclusions=qa/fixtures/**' "$props" && [[ "$(count_key sonar.test.exclusions "$props")" == 1 ]]; then
  print_result 0 "repository-defined classification kept, nothing duplicated"
else
  print_result 1 "repository-defined classification overwritten or duplicated (contents: $(grep -E 'sonar\.(sources|tests|test\.inclusions|exclusions|test\.exclusions)=' "$props" 2>/dev/null || echo "$MISSING"))"
fi

# =============================================================================
# Test 18: Test classification — a repository-defined sonar.tests derives no
# other classification key. `sonar.sources=.` plus a `sonar.exclusions` that
# does not cover `qa/**` would make every file under `qa/` main AND test, and
# sonar-scanner aborts on that with "can't be indexed twice".
# =============================================================================
echo "TEST 18: Test classification — sonar.tests alone owns the whole partition"
cat > "$TEST_DIR/existing-tests.properties" << 'EOF'
sonar.tests=qa
EOF
props=$(run_derivation "$TEST_DIR/existing-tests.properties" -- GITHUB_REPOSITORY=owner/repo)
if grep -Fxq 'sonar.tests=qa' "$props" && [[ "$(count_key sonar.tests "$props")" == 1 ]] && \
   [[ "$(count_key sonar.test.inclusions "$props")" == 0 ]] && \
   [[ "$(count_key sonar.sources "$props")" == 0 ]] && \
   [[ "$(count_key sonar.exclusions "$props")" == 0 ]]; then
  print_result 0 "nothing derived against a repository-defined sonar.tests, so the main and test sets cannot overlap"
else
  print_result 1 "classification keys derived against a repository-defined sonar.tests (contents: $(grep -E 'sonar\.(sources|tests|test\.inclusions|exclusions)=' "$props" 2>/dev/null || echo "$MISSING"))"
fi

# =============================================================================
# Test 19: S7637 — a file with only first-party references is accepted
# =============================================================================
echo "TEST 19: S7637 — first-party workflow accepted"
fx=$(make_fixtures)
printf '%s\n' "$FIRST_PARTY_WORKFLOW" > "$fx/.github/workflows/default.yaml"
props=$(run_with_fixtures "$fx" -- GITHUB_REPOSITORY=rios0rios0/my-repo)
if grep -Fxq 'sonar.issue.ignore.multicriteria.fp1.ruleKey=githubactions:S7637' "$props" && \
   grep -Fxq 'sonar.issue.ignore.multicriteria.fp1.resourceKey=.github/workflows/default.yaml' "$props" && \
   grep -Fxq 'sonar.issue.ignore.multicriteria=fp1' "$props" && \
   grep -q 'Accepting .github/workflows/default.yaml for githubactions:S7637: all 2 uses: references' "$(run_log "$props")"; then
  print_result 0 "fp1 ignore rule written for .github/workflows/default.yaml and logged with its reason"
else
  print_result 1 "first-party workflow not accepted (contents: $(grep "$IGNORED_ISSUES_KEY" "$props" 2>/dev/null || echo "$MISSING"); log: $(grep 'S7637' "$(run_log "$props")" 2>/dev/null || echo 'none'))"
fi

# =============================================================================
# Test 20: S7637 — one unpinned third-party action rejects the whole file
# =============================================================================
echo "TEST 20: S7637 — unpinned third-party action rejected"
fx=$(make_fixtures)
{
  printf '%s\n' "$FIRST_PARTY_WORKFLOW"
  printf '      - uses: actions/checkout@v4\n'
} > "$fx/.github/workflows/default.yaml"
props=$(run_with_fixtures "$fx" -- GITHUB_REPOSITORY=rios0rios0/my-repo)
if ! grep -q 'sonar.issue.ignore.multicriteria' "$props" && \
   grep -q "Keeping githubactions:S7637 findings in .github/workflows/default.yaml: 'actions/checkout@v4' is neither first-party, local nor pinned to a commit SHA" "$(run_log "$props")"; then
  print_result 0 "no ignore rule written; the log names actions/checkout@v4 as the blocker"
else
  print_result 1 "file with an unpinned third-party action was accepted (contents: $(grep "$IGNORED_ISSUES_KEY" "$props" 2>/dev/null || echo 'none'); log: $(grep 'S7637' "$(run_log "$props")" 2>/dev/null || echo 'none'))"
fi

# =============================================================================
# Test 21: S7637 — SHA-pinned third-party and local references are accepted
# =============================================================================
echo "TEST 21: S7637 — SHA-pinned third-party action accepted"
fx=$(make_fixtures)
{
  printf '%s\n' "$FIRST_PARTY_WORKFLOW"
  printf '      - name: %s\n' "'Checkout'"
  printf '        uses: "actions/checkout@d23441a48e516b6c34aea4fa41551a30e30af803" # v6.1.0\n'
  printf '      - uses: ./.github/actions/local-thing\n'
} > "$fx/.github/workflows/default.yaml"
props=$(run_with_fixtures "$fx" -- GITHUB_REPOSITORY=rios0rios0/my-repo)
if grep -Fxq 'sonar.issue.ignore.multicriteria.fp1.resourceKey=.github/workflows/default.yaml' "$props" && \
   grep -Fxq 'sonar.issue.ignore.multicriteria=fp1' "$props" && \
   grep -q 'Accepting .github/workflows/default.yaml for githubactions:S7637: all 4 uses: references' "$(run_log "$props")"; then
  print_result 0 "quoted, commented SHA pin and local action accepted alongside first-party references"
else
  print_result 1 "SHA-pinned third-party action rejected (contents: $(grep "$IGNORED_ISSUES_KEY" "$props" 2>/dev/null || echo 'none'); log: $(grep 'S7637' "$(run_log "$props")" 2>/dev/null || echo 'none'))"
fi

# =============================================================================
# Test 22: S7637 — merged with the multicriteria list the repository defines
# =============================================================================
echo "TEST 22: S7637 — existing multicriteria list merged"
cat > "$TEST_DIR/existing-ignores.properties" << 'EOF'
sonar.issue.ignore.multicriteria=e1
sonar.issue.ignore.multicriteria.e1.ruleKey=go:S1192
sonar.issue.ignore.multicriteria.e1.resourceKey=**/*.go
EOF
fx=$(make_fixtures)
printf '%s\n' "$FIRST_PARTY_WORKFLOW" > "$fx/.github/workflows/default.yaml"
props=$(run_with_fixtures "$fx" "$TEST_DIR/existing-ignores.properties" -- GITHUB_REPOSITORY=rios0rios0/my-repo)
if [[ "$(count_key sonar.issue.ignore.multicriteria "$props")" == 1 ]] && \
   grep -Fxq 'sonar.issue.ignore.multicriteria=e1,fp1' "$props" && \
   grep -Fxq 'sonar.issue.ignore.multicriteria.e1.ruleKey=go:S1192' "$props" && \
   grep -Fxq 'sonar.issue.ignore.multicriteria.e1.resourceKey=**/*.go' "$props" && \
   grep -Fxq 'sonar.issue.ignore.multicriteria.fp1.ruleKey=githubactions:S7637' "$props"; then
  print_result 0 "single list line reads e1,fp1 and the e1 entries survive"
else
  print_result 1 "multicriteria list not merged (contents: $(grep "$IGNORED_ISSUES_KEY" "$props" 2>/dev/null || echo 'none'))"
fi

# =============================================================================
# Test 23: S7637 — no owner known, nothing ignored
# =============================================================================
echo "TEST 23: S7637 — no-op without an owner"
fx=$(make_fixtures)
printf '%s\n' "$FIRST_PARTY_WORKFLOW" > "$fx/.github/workflows/default.yaml"
props=$(run_with_fixtures "$fx")
if ! grep -q 'sonar.issue.ignore.multicriteria' "$props" && \
   grep -q 'No first-party owner known' "$(run_log "$props")"; then
  print_result 0 "no ignore rule without SONAR_FIRST_PARTY_OWNERS or GITHUB_REPOSITORY"
else
  print_result 1 "ignore rule written without a known owner (contents: $(grep "$IGNORED_ISSUES_KEY" "$props" 2>/dev/null || echo 'none'))"
fi

# =============================================================================
# Test 24: S7637 — SONAR_FIRST_PARTY_OWNERS overrides the GITHUB_REPOSITORY owner
# =============================================================================
echo "TEST 24: S7637 — SONAR_FIRST_PARTY_OWNERS override"
fx=$(make_fixtures)
cat > "$fx/.github/workflows/default.yaml" << 'EOF'
jobs:
  default:
    uses: acme/pipelines/.github/workflows/go.yaml@main
EOF
props=$(run_with_fixtures "$fx" -- GITHUB_REPOSITORY=other/repo)
control_rejected=$(! grep -q 'sonar.issue.ignore.multicriteria' "$props" && echo yes || echo no)
props=$(run_with_fixtures "$fx" -- GITHUB_REPOSITORY=other/repo "SONAR_FIRST_PARTY_OWNERS=Acme, rios0rios0")
if [[ "$control_rejected" = "yes" ]] && \
   grep -Fxq 'sonar.issue.ignore.multicriteria.fp1.resourceKey=.github/workflows/default.yaml' "$props" && \
   grep -q 'Trusting first-party owners for githubactions:S7637: Acme, rios0rios0' "$(run_log "$props")"; then
  print_result 0 "acme/... rejected under owner 'other', accepted once SONAR_FIRST_PARTY_OWNERS lists Acme (case-insensitively)"
else
  print_result 1 "SONAR_FIRST_PARTY_OWNERS not honoured (control rejected: $control_rejected; contents: $(grep "$IGNORED_ISSUES_KEY" "$props" 2>/dev/null || echo 'none'))"
fi

# =============================================================================
# Test 25: S7637 — per-file decisions across workflows and composite actions
# =============================================================================
echo "TEST 25: S7637 — mixed files judged one by one"
fx=$(make_fixtures)
mkdir -p "$fx/.github/actions/setup"
printf '%s\n' "$FIRST_PARTY_WORKFLOW" > "$fx/.github/workflows/default.yaml"
cat > "$fx/.github/workflows/release.yml" << 'EOF'
jobs:
  release:
    uses: rios0rios0/pipelines/.github/workflows/release.yaml@main
  publish:
    steps:
      - uses: actions/setup-go@v5
EOF
cat > "$fx/.github/actions/setup/action.yaml" << 'EOF'
runs:
  using: composite
  steps:
    - uses: rios0rios0/pipelines/github/global/abstracts/scripts-repo@main
EOF
printf 'name: no-uses\non: push\n' > "$fx/.github/workflows/empty.yaml"
props=$(run_with_fixtures "$fx" -- GITHUB_REPOSITORY=rios0rios0/my-repo)
if grep -Fxq 'sonar.issue.ignore.multicriteria.fp1.resourceKey=.github/actions/setup/action.yaml' "$props" && \
   grep -Fxq 'sonar.issue.ignore.multicriteria.fp2.resourceKey=.github/workflows/default.yaml' "$props" && \
   ! grep -q 'resourceKey=.github/workflows/release.yml' "$props" && \
   ! grep -q 'resourceKey=.github/workflows/empty.yaml' "$props" && \
   grep -Fxq 'sonar.issue.ignore.multicriteria=fp1,fp2' "$props" && \
   grep -q "Keeping githubactions:S7637 findings in .github/workflows/release.yml: 'actions/setup-go@v5'" "$(run_log "$props")"; then
  print_result 0 "composite action and clean workflow accepted; the workflow with actions/setup-go@v5 kept its findings"
else
  print_result 1 "per-file decision wrong (contents: $(grep "$IGNORED_ISSUES_KEY" "$props" 2>/dev/null || echo 'none'); log: $(grep 'S7637' "$(run_log "$props")" 2>/dev/null || echo 'none'))"
fi

# =============================================================================
# Test 26: S7637 — ids never collide with the repository's own
# =============================================================================
echo "TEST 26: S7637 — id collision avoided"
cat > "$TEST_DIR/existing-fp1.properties" << 'EOF'
sonar.issue.ignore.multicriteria = fp1
sonar.issue.ignore.multicriteria.fp1.ruleKey=go:S1192
sonar.issue.ignore.multicriteria.fp1.resourceKey=**/*.go
EOF
fx=$(make_fixtures)
printf '%s\n' "$FIRST_PARTY_WORKFLOW" > "$fx/.github/workflows/default.yaml"
props=$(run_with_fixtures "$fx" "$TEST_DIR/existing-fp1.properties" -- GITHUB_REPOSITORY=rios0rios0/my-repo)
if grep -Fxq 'sonar.issue.ignore.multicriteria.fp1.ruleKey=go:S1192' "$props" && \
   grep -Fxq 'sonar.issue.ignore.multicriteria.fp2.ruleKey=githubactions:S7637' "$props" && \
   grep -Fxq 'sonar.issue.ignore.multicriteria=fp1,fp2' "$props" && \
   [[ "$(count_key sonar.issue.ignore.multicriteria "$props")" == 1 ]]; then
  print_result 0 "repository's fp1 kept, the derived rule became fp2, list normalized to fp1,fp2"
else
  print_result 1 "id collision or list not normalized (contents: $(grep "$IGNORED_ISSUES_KEY" "$props" 2>/dev/null || echo 'none'))"
fi

# =============================================================================
# Test 27: Test classification — a lone sonar.exclusions derives no test set
# Deriving `sonar.tests=.` next to a repository `sonar.exclusions` that excludes
# no test pattern makes every `*_test.go` main AND test, and sonar-scanner
# aborts on that with "can't be indexed twice" — the same failure TEST 18
# guards from the other half of the partition.
# =============================================================================
echo "TEST 27: Test classification — sonar.exclusions alone derives no test set"
cat > "$TEST_DIR/existing-exclusions.properties" << 'EOF'
sonar.exclusions=src/generated/**
EOF
props=$(run_derivation "$TEST_DIR/existing-exclusions.properties" -- GITHUB_REPOSITORY=owner/repo)
if grep -Fxq 'sonar.exclusions=src/generated/**' "$props" && [[ "$(count_key sonar.exclusions "$props")" == 1 ]] && \
   [[ "$(count_key sonar.tests "$props")" == 0 ]] && \
   [[ "$(count_key sonar.sources "$props")" == 0 ]] && \
   [[ "$(count_key sonar.test.inclusions "$props")" == 0 ]] && \
   grep -q 'Keeping the test classification from sonar-project.properties' "$(run_log "$props")"; then
  print_result 0 "repository sonar.exclusions kept and no test set derived against it"
else
  print_result 1 "test set derived against a lone repository sonar.exclusions (contents: $(grep -E 'sonar\.(sources|tests|test\.inclusions|exclusions)=' "$props" 2>/dev/null || echo "$MISSING"))"
fi

# =============================================================================
# Test 28: Test classification — sonar.test.exclusions alone still derives the set
# It can only shrink the test set, so it cannot produce the overlap TEST 18 and
# TEST 27 guard, and must not cost the repository the derivation.
# =============================================================================
echo "TEST 28: Test classification — sonar.test.exclusions alone still derives the set"
cat > "$TEST_DIR/existing-test-exclusions.properties" << 'EOF'
sonar.test.exclusions=qa/fixtures/**
EOF
props=$(run_derivation "$TEST_DIR/existing-test-exclusions.properties" -- GITHUB_REPOSITORY=owner/repo)
if grep -Fxq 'sonar.test.exclusions=qa/fixtures/**' "$props" && [[ "$(count_key sonar.test.exclusions "$props")" == 1 ]] && \
   grep -Fxq 'sonar.sources=.' "$props" && \
   grep -Fxq 'sonar.tests=.' "$props" && \
   grep -Fxq "sonar.test.inclusions=$TEST_PATTERNS" "$props" && \
   grep -Fxq "sonar.exclusions=$TEST_PATTERNS,$GENERATED_PATTERNS" "$props"; then
  print_result 0 "the four classification keys derived; the repository's sonar.test.exclusions kept"
else
  print_result 1 "derivation skipped for a lone sonar.test.exclusions (contents: $(grep -E 'sonar\.(sources|tests|test\.inclusions|exclusions|test\.exclusions)=' "$props" 2>/dev/null || echo "$MISSING"))"
fi

# =============================================================================
# Coverage detection
#
# Everything above leaves the work directory without a single coverage file, so
# `COVERAGE_FOUND` is false in every one of those scenarios and the `else` branch
# holding the Go and JaCoCo derivations never runs. That gap is how two defects
# reached `main` in consecutive commits: first the detection globbed the
# workspace root only, so a project in a subfolder was read as having no coverage
# at all; then the fix for it joined the root and the project directory into one
# space-separated string and iterated it unquoted, so a `working_directory` of
# `my app` word-split back into two paths that do not exist.
#
# Both failures land in the SAME branch, and that branch does not skip -- it
# appends an EMPTY `sonar.javascript.lcov.reportPaths=` over whatever the
# repository declared, which a Java properties file resolves as the last
# definition winning. SonarQube then reports 0% coverage on new code and fails a
# default quality gate, from a job that is `continue-on-error` and stays green
# with one line of log. Nothing about that is visible without an assertion, which
# is why these four exist.
# =============================================================================

# An empty fixture tree to seed coverage files into, copied into the work
# directory before the script runs. `make_fixtures` is not reused because these
# tests must NOT create `.github/workflows`.
make_coverage_fixtures() {
  mktemp -d "$TEST_DIR/coverage-XXXXXX"
}

# The seven properties the "no coverage" branch clears unconditionally, as it
# writes them; `sonar.coverageReportPaths` is the eighth and is guarded, so
# TEST 32 counts eight only because its fixture does not declare that key.
CLEARED_COVERAGE_KEY='^sonar\.javascript\.lcov\.reportPaths=$'

echo "TEST 29: Coverage detection — a project directory containing a space"
fx=$(make_coverage_fixtures)
mkdir -p "$fx/my app/coverage"
: > "$fx/my app/coverage/lcov.info"
: > "$fx/my app/coverage.out"
printf 'sonar.javascript.lcov.reportPaths=my app/coverage/lcov.info\n' \
  > "$TEST_DIR/spaced-coverage.properties"
props=$(run_with_fixtures "$fx" "$TEST_DIR/spaced-coverage.properties" -- \
  GITHUB_REPOSITORY=owner/repo "SONAR_PROJECT_DIR=my app")
if ! grep -Eq "$CLEARED_COVERAGE_KEY" "$props" \
  && [[ "$(count_key sonar.javascript.lcov.reportPaths "$props")" == 1 ]] \
  && grep -Fxq 'sonar.go.coverage.reportPaths=my app/coverage.out' "$props"; then
  print_result 0 "a spaced SONAR_PROJECT_DIR keeps the repository's report path and derives the Go profile"
else
  print_result 1 "a spaced SONAR_PROJECT_DIR word-split back into the clearing branch (contents: $(grep -E 'sonar\.(javascript\.lcov|go\.coverage)' "$props" 2>/dev/null || echo "$MISSING"))"
fi

echo "TEST 30: Coverage detection — a project in a plain subfolder"
fx=$(make_coverage_fixtures)
mkdir -p "$fx/app/coverage"
: > "$fx/app/coverage/lcov.info"
printf 'sonar.javascript.lcov.reportPaths=app/coverage/lcov.info\n' \
  > "$TEST_DIR/subfolder-coverage.properties"
props=$(run_with_fixtures "$fx" "$TEST_DIR/subfolder-coverage.properties" -- \
  GITHUB_REPOSITORY=owner/repo SONAR_PROJECT_DIR=app)
if ! grep -Eq "$CLEARED_COVERAGE_KEY" "$props" \
  && [[ "$(count_key sonar.javascript.lcov.reportPaths "$props")" == 1 ]] \
  && ! grep -q 'No coverage files found' "$(run_log "$props")"; then
  print_result 0 "a subfolder project keeps the report path it declared"
else
  print_result 1 "a subfolder project had its report path cleared (contents: $(grep -E 'sonar\.javascript\.lcov' "$props" 2>/dev/null || echo "$MISSING"))"
fi

echo "TEST 31: Coverage detection — a root-only repository derives the same value three ways"
fx=$(make_coverage_fixtures)
: > "$fx/coverage.out"
root_unset=$(run_with_fixtures "$fx" -- GITHUB_REPOSITORY=owner/repo)
root_dot=$(run_with_fixtures "$fx" -- GITHUB_REPOSITORY=owner/repo SONAR_PROJECT_DIR=.)
root_missing=$(run_with_fixtures "$fx" -- GITHUB_REPOSITORY=owner/repo SONAR_PROJECT_DIR=nope)
if grep -Fxq 'sonar.go.coverage.reportPaths=coverage.out' "$root_unset" \
  && grep -Fxq 'sonar.go.coverage.reportPaths=coverage.out' "$root_dot" \
  && grep -Fxq 'sonar.go.coverage.reportPaths=coverage.out' "$root_missing"; then
  print_result 0 "SONAR_PROJECT_DIR unset, '.' and a missing directory all derive the root value unchanged"
else
  print_result 1 "the root derivation moved (unset: $(grep -E 'sonar\.go\.coverage' "$root_unset" 2>/dev/null || echo "$MISSING"), '.': $(grep -E 'sonar\.go\.coverage' "$root_dot" 2>/dev/null || echo "$MISSING"), missing: $(grep -E 'sonar\.go\.coverage' "$root_missing" 2>/dev/null || echo "$MISSING"))"
fi

echo "TEST 32: Coverage detection — an empty tree still clears the report paths"
fx=$(make_coverage_fixtures)
printf 'sonar.javascript.lcov.reportPaths=coverage/lcov.info\n' \
  > "$TEST_DIR/no-coverage.properties"
props=$(run_with_fixtures "$fx" "$TEST_DIR/no-coverage.properties" -- \
  GITHUB_REPOSITORY=owner/repo SONAR_PROJECT_DIR=app)
cleared_count=$(grep -cE '^sonar\.[A-Za-z.]+[Rr]eportsPaths=$|^sonar\.[A-Za-z.]+[Rr]eportPaths=$' "$props" || true)
if grep -Eq "$CLEARED_COVERAGE_KEY" "$props" \
  && grep -Fxq 'sonar.coverageReportPaths=' "$props" \
  && [[ "$cleared_count" -eq 8 ]] \
  && grep -q 'No coverage files found' "$(run_log "$props")"; then
  print_result 0 "a tree with no coverage anywhere still clears the eight report-path properties"
else
  print_result 1 "the no-coverage branch stopped clearing ($cleared_count of 8 empty entries)"
fi

echo "TEST 33: Coverage detection — a project-declared sonar.coverageReportPaths survives both branches"
# `sonar.coverageReportPaths` is SonarQube's language-agnostic generic coverage
# key, shared with every other language, and `coverage_present_in` does not glob
# for whatever a project may have pointed it at. Blanking it in the no-coverage
# branch, or appending the Terraform value over it in the found branch, silently
# costs that project its coverage on a shared quality gate.
printf 'sonar.coverageReportPaths=qa/generic-coverage.xml\n' \
  > "$TEST_DIR/declared-generic-coverage.properties"

# once against an empty tree (the clearing branch)...
empty_fx=$(make_coverage_fixtures)
declared_empty=$(run_with_fixtures "$empty_fx" "$TEST_DIR/declared-generic-coverage.properties" -- \
  GITHUB_REPOSITORY=owner/repo)
# ...and once against a tree that holds a Terraform generic report (the found branch)
terra_fx=$(make_coverage_fixtures)
mkdir -p "$terra_fx/build/reports"
: > "$terra_fx/build/reports/terra-coverage-generic.xml"
declared_found=$(run_with_fixtures "$terra_fx" "$TEST_DIR/declared-generic-coverage.properties" -- \
  GITHUB_REPOSITORY=owner/repo)

if grep -Fxq 'sonar.coverageReportPaths=qa/generic-coverage.xml' "$declared_empty" \
  && [[ "$(count_key sonar.coverageReportPaths "$declared_empty")" -eq 1 ]] \
  && grep -q 'No coverage files found' "$(run_log "$declared_empty")" \
  && grep -Fxq 'sonar.coverageReportPaths=qa/generic-coverage.xml' "$declared_found" \
  && [[ "$(count_key sonar.coverageReportPaths "$declared_found")" -eq 1 ]]; then
  print_result 0 "a repository-declared sonar.coverageReportPaths is neither cleared nor overridden"
else
  print_result 1 "the repository lost its generic coverage path (no-coverage: $(grep -E '^sonar\.coverageReportPaths=' "$declared_empty" 2>/dev/null || echo "$MISSING"), found: $(grep -E '^sonar\.coverageReportPaths=' "$declared_found" 2>/dev/null || echo "$MISSING"))"
fi

# =============================================================================
# Terraform coverage scope
# =============================================================================
echo "TEST 34: sonar.coverage.exclusions derived for a Terraform module tree"
tf_fx=$(make_fixtures)
mkdir -p "$tf_fx/modules/alpha" "$tf_fx/stacks/prod"
: > "$tf_fx/modules/alpha/main.tf"
: > "$tf_fx/stacks/prod/main.tf"
tf_props=$(run_with_fixtures "$tf_fx" -- GITHUB_REPOSITORY=owner/repo)
tf_line=$(grep -E '^sonar\.coverage\.exclusions=' "$tf_props" || true)
# The invariant is the negative one: `modules/**/*.tf` must NOT be excluded,
# compared as a whole list entry because it is a prefix of `modules/**/*.tftpl`
# and a substring test matches that instead.
if [[ -n "$tf_line" ]] \
  && [[ "$tf_line" == *'stacks/**/*.tf'* ]] \
  && [[ "$tf_line" == *'environments/**/*.hcl'* ]] \
  && [[ ",${tf_line#*=}," != *',modules/**/*.tf,'* ]] \
  && [[ "$tf_line" == *'modules/**/*.hcl'* ]] \
  && [[ "$tf_line" == *'modules/**/*.tftpl'* ]] \
  && [[ "$tf_line" != *',stacks/**,'* ]] \
  && [[ "$tf_line" != *',**/*.sh'* ]] \
  && [[ "$(count_key sonar.coverage.exclusions "$tf_props")" -eq 1 ]]; then
  print_result 0 "a module tree excludes what the generator cannot measure, scoped to modules/, and keeps its .tf coverable"
else
  print_result 1 "the Terraform coverage scope was not derived (line: ${tf_line:-$MISSING})"
fi

echo "TEST 35: a repository-declared sonar.coverage.exclusions is kept"
# The override channel matters for a tree holding another language inside
# `modules/` -- a Python Lambda beside the Terraform that deploys it, which a
# blanket directory exclusion written here would silence.
own_fx=$(make_fixtures)
mkdir -p "$own_fx/modules/alpha"
: > "$own_fx/modules/alpha/main.tf"
own_starter="$TEST_DIR/own-exclusions.properties"
printf 'sonar.coverage.exclusions=stacks/**/*.tf\n' > "$own_starter"
own_props=$(run_with_fixtures "$own_fx" "$own_starter" -- GITHUB_REPOSITORY=owner/repo)
if grep -Fxq 'sonar.coverage.exclusions=stacks/**/*.tf' "$own_props" \
  && [[ "$(count_key sonar.coverage.exclusions "$own_props")" -eq 1 ]]; then
  print_result 0 "a repository-declared coverage scope is neither overridden nor duplicated"
else
  print_result 1 "the declared coverage scope was lost (contents: $(grep -E '^sonar\.coverage\.exclusions=' "$own_props" 2>/dev/null || echo "$MISSING"))"
fi

echo "TEST 36: a non-Terraform repository is left alone"
go_fx=$(make_fixtures)
mkdir -p "$go_fx/internal"
: > "$go_fx/internal/app.go"
go_props=$(run_with_fixtures "$go_fx" -- GITHUB_REPOSITORY=owner/repo)
if ! grep -Eq '^sonar\.coverage\.exclusions=' "$go_props"; then
  print_result 0 "no coverage scope is invented for a tree with no modules/*.tf"
else
  print_result 1 "a non-Terraform repository got Terraform exclusions (contents: $(grep -E '^sonar\.coverage\.exclusions=' "$go_props"))"
fi

# =============================================================================
# A server that is briefly away is retried
# =============================================================================
# The first three failures are the ones a consuming organisation's analyses hit
# on 2026-10-21 while its SonarQube was away for about two minutes, verbatim
# apart from the host and a trimmed stack trace. The next run of each one
# reached the server without trouble.
JRE_RESET='17:35:26.684 ERROR Failed to query JRE metadata: Call to URL [https://sonarqube.example.com/api/v2/analysis/jres?os=linux&arch=x86_64] failed: Connection reset
17:35:26.684 INFO  EXECUTION FAILURE'
VERSION_500='17:36:16.332 ERROR Failed to query server version: GET https://sonarqube.example.com/api/v2/analysis/version failed with HTTP 500 Internal Server Error
17:36:16.333 INFO  EXECUTION FAILURE'
METRICS_521='17:35:05.571 ERROR Error during SonarScanner Engine execution
java.lang.IllegalStateException: Unable to load component class org.sonar.scanner.sensor.ModuleSensorsExecutor
	at org.sonar.scanner.spring.SpringComponentContainer.getComponentByType(SpringComponentContainer.java:143)
Caused by: java.lang.IllegalStateException: Unable to load metrics
Caused by: org.sonarqube.ws.client.HttpException: Error 521 on https://sonarqube.example.com/api/metrics/search?ps=500&p=1 : {"title":"Error 521: Web server is down","status":521}
17:35:05.892 INFO  EXECUTION FAILURE'
# A gate verdict, reached after an earlier call logged a timeout: the verdict
# is what decides, because the analysis itself completed.
GATE_FAILED='17:59:41.120 ERROR Failed to send telemetry: Read timed out
18:00:17.345 ERROR QUALITY GATE STATUS: FAILED - View details on https://sonarqube.example.com/dashboard?id=owner_repo
18:00:17.682 INFO  EXECUTION FAILURE'
INDEXED_TWICE="17:52:09.900 ERROR File src/app.go can't be indexed twice. Please check that inclusion/exclusion patterns produce disjoint sets for main and test files
17:52:09.901 INFO  EXECUTION FAILURE"

echo "TEST 37: a scanner run the server broke is retried until it passes"
retry_fx=$(make_fixtures)
plan_scanner_call "$retry_fx" 1 1 "$JRE_RESET"
plan_scanner_call "$retry_fx" 2 1 "$VERSION_500"
plan_scanner_call "$retry_fx" 3 1 "$METRICS_521"
retry_props=$(run_with_fixtures "$retry_fx" -- GITHUB_REPOSITORY=owner/repo)
retry_log=$(run_log "$retry_props")
if [[ "$(run_exit_code "$retry_props")" -eq 0 ]] \
  && [[ "$(scanner_calls "$retry_props")" -eq 4 ]] \
  && [[ "$(scanner_sleeps "$retry_props")" == '30 60 90' ]] \
  && grep -q 'attempt 3 of 5' "$retry_log"; then
  print_result 0 "a reset connection, an HTTP 500 and a Cloudflare 521 are each retried, after 30s, 60s and 90s"
else
  print_result 1 "the transient failures were not retried to a pass (exit $(run_exit_code "$retry_props"), calls $(scanner_calls "$retry_props"), waits '$(scanner_sleeps "$retry_props")')"
fi

echo "TEST 38: every attempt's output still reaches the job log"
if grep -q 'Failed to query JRE metadata' "$retry_log" \
  && grep -q 'failed with HTTP 500' "$retry_log" \
  && grep -q 'Error 521 on' "$retry_log"; then
  print_result 0 "the scanner output streams to the log; tee only keeps a copy to read"
else
  print_result 1 "the scanner output did not reach the log (log: $(head -c 400 "$retry_log"))"
fi

echo "TEST 39: a failed quality gate is not retried"
gate_fx=$(make_fixtures)
plan_scanner_call "$gate_fx" 1 1 "$GATE_FAILED"
gate_props=$(run_with_fixtures "$gate_fx" -- GITHUB_REPOSITORY=owner/repo)
if [[ "$(run_exit_code "$gate_props")" -eq 1 ]] \
  && [[ "$(scanner_calls "$gate_props")" -eq 1 ]] \
  && [[ -z "$(scanner_sleeps "$gate_props")" ]]; then
  print_result 0 "a gate verdict fails the job at once, even after an earlier call timed out"
else
  print_result 1 "a failed gate was retried (exit $(run_exit_code "$gate_props"), calls $(scanner_calls "$gate_props"))"
fi

echo "TEST 40: an analysis that fails on its own terms is not retried"
own_fail_fx=$(make_fixtures)
plan_scanner_call "$own_fail_fx" 1 2 "$INDEXED_TWICE"
own_fail_props=$(run_with_fixtures "$own_fail_fx" -- GITHUB_REPOSITORY=owner/repo)
if [[ "$(run_exit_code "$own_fail_props")" -eq 2 ]] \
  && [[ "$(scanner_calls "$own_fail_props")" -eq 1 ]] \
  && [[ -z "$(scanner_sleeps "$own_fail_props")" ]]; then
  print_result 0 "a deterministic failure fails at once, with the scanner's own exit code"
else
  print_result 1 "a deterministic failure was retried or lost its exit code (exit $(run_exit_code "$own_fail_props"), calls $(scanner_calls "$own_fail_props"))"
fi

echo "TEST 41: a server still away after the last attempt fails the job"
away_fx=$(make_fixtures)
for n in 1 2 3; do
  plan_scanner_call "$away_fx" "$n" 3 "$METRICS_521"
done
away_props=$(run_with_fixtures "$away_fx" -- GITHUB_REPOSITORY=owner/repo SONARQUBE_ATTEMPTS=3 SONARQUBE_RETRY_DELAY=7)
if [[ "$(run_exit_code "$away_props")" -eq 3 ]] \
  && [[ "$(scanner_calls "$away_props")" -eq 3 ]] \
  && [[ "$(scanner_sleeps "$away_props")" == '7 14' ]] \
  && grep -q 'on all 3 attempts' "$(run_log "$away_props")"; then
  print_result 0 "SONARQUBE_ATTEMPTS bounds the runs, SONARQUBE_RETRY_DELAY sets the wait, and the last exit code is kept"
else
  print_result 1 "the retry budget was not honoured (exit $(run_exit_code "$away_props"), calls $(scanner_calls "$away_props"), waits '$(scanner_sleeps "$away_props")')"
fi

echo "TEST 42: a non-integer retry knob falls back to its default"
knob_fx=$(make_fixtures)
plan_scanner_call "$knob_fx" 1 1 "$JRE_RESET"
knob_props=$(run_with_fixtures "$knob_fx" -- GITHUB_REPOSITORY=owner/repo SONARQUBE_ATTEMPTS=many SONARQUBE_RETRY_DELAY=soon)
knob_log=$(run_log "$knob_props")
if [[ "$(run_exit_code "$knob_props")" -eq 0 ]] \
  && [[ "$(scanner_calls "$knob_props")" -eq 2 ]] \
  && [[ "$(scanner_sleeps "$knob_props")" == '30' ]] \
  && grep -q "SONARQUBE_ATTEMPTS='many' is not an integer" "$knob_log" \
  && grep -q "SONARQUBE_RETRY_DELAY='soon' is not an integer" "$knob_log"; then
  print_result 0 "a typo warns and keeps the default instead of ending the retry or hanging it"
else
  print_result 1 "a bad knob was not handled (exit $(run_exit_code "$knob_props"), calls $(scanner_calls "$knob_props"), waits '$(scanner_sleeps "$knob_props")')"
fi

echo "TEST 43: a scanner run that passes is run once"
once_props=$(run_derivation -- GITHUB_REPOSITORY=owner/repo)
if [[ "$(run_exit_code "$once_props")" -eq 0 ]] \
  && [[ "$(scanner_calls "$once_props")" -eq 1 ]] \
  && [[ -z "$(scanner_sleeps "$once_props")" ]]; then
  print_result 0 "a passing analysis is neither repeated nor delayed"
else
  print_result 1 "a passing analysis was repeated or delayed (calls $(scanner_calls "$once_props"), waits '$(scanner_sleeps "$once_props")')"
fi

echo "TEST 44: a server with nothing listening is retried too"
# What scanner 8.0.1 prints when the connection is refused before the engine
# starts (the JDK's ConnectException has no message, hence `null`), and the
# message OkHttp, which the engine's calls go through, gives the same failure.
REFUSED_BOOTSTRAP='11:33:04.599 ERROR Failed to query server version: Call to URL [http://127.0.0.1:9/api/v2/analysis/version] failed: null
11:33:04.599 INFO  EXECUTION FAILURE'
REFUSED_ENGINE='17:35:05.571 ERROR Error during SonarScanner Engine execution
Caused by: java.lang.IllegalStateException: Fail to request url: https://sonarqube.example.com/api/rules/list
Caused by: java.net.ConnectException: Failed to connect to sonarqube.example.com/203.0.113.10:443
17:35:05.892 INFO  EXECUTION FAILURE'
refused_fx=$(make_fixtures)
plan_scanner_call "$refused_fx" 1 1 "$REFUSED_BOOTSTRAP"
plan_scanner_call "$refused_fx" 2 1 "$REFUSED_ENGINE"
refused_props=$(run_with_fixtures "$refused_fx" -- GITHUB_REPOSITORY=owner/repo)
if [[ "$(run_exit_code "$refused_props")" -eq 0 ]] && [[ "$(scanner_calls "$refused_props")" -eq 3 ]]; then
  print_result 0 "a refused connection is retried, before the engine starts and after"
else
  print_result 1 "a refused connection was not retried (exit $(run_exit_code "$refused_props"), calls $(scanner_calls "$refused_props"))"
fi

echo "TEST 45: a rejected token or a wrong URL is not retried"
# Verbatim from scanner 8.0.1 against a server answering 401 and 404: the
# answer would be the same on every attempt.
REJECTED_TOKEN='11:33:21.328 ERROR Failed to query server version: GET http://127.0.0.1:18401/api/server/version failed with HTTP 401 Unauthorized. Please check the property sonar.token or the environment variable SONAR_TOKEN.
11:33:21.328 INFO  EXECUTION FAILURE'
WRONG_URL='11:33:24.612 ERROR Failed to query server version: GET http://127.0.0.1:18404/api/server/version failed with HTTP 404 Not Found
11:33:24.613 INFO  EXECUTION FAILURE'
not_retried=0
for answer in "$REJECTED_TOKEN" "$WRONG_URL"; do
  answer_fx=$(make_fixtures)
  plan_scanner_call "$answer_fx" 1 1 "$answer"
  answer_props=$(run_with_fixtures "$answer_fx" -- GITHUB_REPOSITORY=owner/repo)
  if [[ "$(run_exit_code "$answer_props")" -eq 1 ]] && [[ "$(scanner_calls "$answer_props")" -eq 1 ]]; then
    not_retried=$((not_retried + 1))
  fi
done
if [[ "$not_retried" -eq 2 ]]; then
  print_result 0 "a 401 and a 404 fail the job at once"
else
  print_result 1 "a 4xx answer was retried ($not_retried of 2 failed at once)"
fi

echo "TEST 46: a 5xx the engine reports as an HTTP code is retried"
# Verbatim from scanner 8.5.0 and its engine 13.15 against a server answering 503
# to the report upload, to the task's status and to the gate's.
UPLOAD_503='01:14:01.834 ERROR Server failed to process report. Please check server logs: HTTP code 503
01:14:01.901 INFO  EXECUTION FAILURE'
TASK_503='01:14:10.314 ERROR Failed to get CE Task status - HTTP code 503
01:14:10.377 INFO  EXECUTION FAILURE'
GATE_503='01:14:15.361 ERROR Failed to get Quality Gate status - HTTP code 503
01:14:15.420 INFO  EXECUTION FAILURE'
engine_fx=$(make_fixtures)
plan_scanner_call "$engine_fx" 1 3 "$UPLOAD_503"
plan_scanner_call "$engine_fx" 2 3 "$TASK_503"
plan_scanner_call "$engine_fx" 3 3 "$GATE_503"
engine_props=$(run_with_fixtures "$engine_fx" -- GITHUB_REPOSITORY=owner/repo)
if [[ "$(run_exit_code "$engine_props")" -eq 0 ]] && [[ "$(scanner_calls "$engine_props")" -eq 4 ]]; then
  print_result 0 "a 503 on the report upload, the task's status or the gate's is retried"
else
  print_result 1 "a 503 the engine reported was not retried (exit $(run_exit_code "$engine_props"), calls $(scanner_calls "$engine_props"))"
fi

echo "TEST 47: a server that does not answer in time is retried"
# Verbatim, apart from the host, from the same scanner and engine against a
# server that swallows the connection, one that accepts it and never answers,
# and one that stops answering once the engine is running.
CONNECT_TIMEOUT='01:12:45.634 ERROR Failed to query server version: Call to URL [https://sonarqube.example.com/api/v2/analysis/version] failed: HTTP connect timed out
01:12:45.634 INFO  EXECUTION FAILURE'
ANSWER_TIMEOUT='01:12:45.917 ERROR Failed to query server version: Call to URL [https://sonarqube.example.com/api/v2/analysis/version] failed: request timed out
01:12:45.917 INFO  EXECUTION FAILURE'
ENGINE_TIMEOUT='01:14:16.639 ERROR Error during SonarScanner Engine execution
Caused by: java.lang.IllegalStateException: Failed to request GET https://sonarqube.example.com/api/settings/values.protobuf
Caused by: java.net.SocketTimeoutException: timeout
01:14:16.702 INFO  EXECUTION FAILURE'
timeout_fx=$(make_fixtures)
plan_scanner_call "$timeout_fx" 1 1 "$CONNECT_TIMEOUT"
plan_scanner_call "$timeout_fx" 2 1 "$ANSWER_TIMEOUT"
plan_scanner_call "$timeout_fx" 3 3 "$ENGINE_TIMEOUT"
timeout_props=$(run_with_fixtures "$timeout_fx" -- GITHUB_REPOSITORY=owner/repo)
if [[ "$(run_exit_code "$timeout_props")" -eq 0 ]] && [[ "$(scanner_calls "$timeout_props")" -eq 4 ]]; then
  print_result 0 "a timeout is retried, before the engine starts and after"
else
  print_result 1 "a timeout was not retried (exit $(run_exit_code "$timeout_props"), calls $(scanner_calls "$timeout_props"))"
fi

# =============================================================================
# The npm scanner gets the same retry
# =============================================================================
# Every message below is verbatim, apart from the host, from `sonarqube-scanner`
# 4.4.0 on Node.js 24 and 26, against a local server that failed in that way.
# Print what it says when its first call fails with the message $1.
npm_bootstrap_failure() {
  local message=$1
  printf '%s\n' \
    '[INFO]  Bootstrapper: Version: 4.4.0' \
    "[ERROR] Bootstrapper: Failed to fetch server version: $message" \
    '[ERROR] Bootstrapper: Verify that https://sonarqube.example.com is a valid SonarQube server' \
    "[ERROR] Bootstrapper: An error occurred: $message"
}

# Print what it says when the engine it started fails with the message $1.
npm_engine_failure() {
  local message=$1
  printf '%s\n' \
    "[ERROR] ScannerEngine: $message" \
    '[ERROR] Bootstrapper: An error occurred: Error: Scanner engine failed with code 1' \
    'Error: Scanner engine failed with code 1'
}

echo "TEST 48: every way the npm scanner reports a server that is away is retried"
NPM_AWAY=(
  "$(npm_bootstrap_failure 'AxiosError: Request failed with status code 503')"
  "$(npm_bootstrap_failure 'AxiosError: Request failed with status code 521')"
  "$(npm_bootstrap_failure 'Error: connect ECONNREFUSED 203.0.113.10:443')"
  "$(npm_bootstrap_failure 'AggregateError: connect ECONNREFUSED 2001:db8::10:443; connect ECONNREFUSED 203.0.113.10:443')"
  "$(npm_bootstrap_failure 'Error: read ECONNRESET')"
  "$(npm_bootstrap_failure 'Error: socket hang up')"
  "$(npm_bootstrap_failure 'Error: Client network socket disconnected before secure TLS connection was established')"
  "$(npm_bootstrap_failure 'Error: connect ETIMEDOUT 203.0.113.10:443')"
  "$(npm_bootstrap_failure 'Error: connect EHOSTUNREACH 203.0.113.10:443')"
  "$(npm_bootstrap_failure 'AxiosError: timeout of 2000ms exceeded')"
  "$(npm_bootstrap_failure 'Error: getaddrinfo ENOTFOUND sonarqube.example.com')"
  "$(npm_bootstrap_failure 'Error: getaddrinfo EAI_AGAIN sonarqube.example.com')"
  # The engine's or the JRE's download cut half way, and the run after it, which
  # finds the half file in the scanner's cache and deletes it.
  '[ERROR] Bootstrapper: An error occurred: Error: aborted'
  '[ERROR] Bootstrapper: An error occurred: Error: Checksum verification failed for /home/node/.sonar/cache/0f0f/jre.tar.gz. Expected checksum 0f0f but got f0f0'
  "$(npm_engine_failure 'Server failed to process report. Please check server logs: HTTP code 503')"
  "$(npm_engine_failure 'Failed to get CE Task status - HTTP code 503')"
  "$(npm_engine_failure 'Error during SonarScanner Engine execution
java.lang.IllegalStateException: Unable to load component class org.sonar.scanner.scan.SpringProjectScanContainer
Caused by: java.lang.IllegalStateException: Failed to request GET https://sonarqube.example.com/api/settings/values.protobuf
Caused by: java.io.IOException: unexpected end of stream on https://sonarqube.example.com/...')"
)
npm_not_retried=''
for output in "${NPM_AWAY[@]}"; do
  npm_fx=$(make_fixtures)
  plan_scanner_call "$npm_fx" 1 1 "$output"
  npm_run=$(run_yarn_sonar "$npm_fx")
  if [[ "$(run_exit_code "$npm_run")" -ne 0 ]] || [[ "$(scanner_calls "$npm_run")" -ne 2 ]] \
    || [[ "$(scanner_sleeps "$npm_run")" != '30' ]]; then
    npm_not_retried+=" [$(grep -m 1 'ERROR' <<< "$output")]"
  fi
done
if [[ -z "$npm_not_retried" ]]; then
  print_result 0 "all ${#NPM_AWAY[@]} of its messages are retried, before the engine starts and after"
else
  print_result 1 "the npm scanner was not retried on:$npm_not_retried"
fi

echo "TEST 49: the npm scanner that fails for another reason is not retried"
NPM_FAILED=(
  "$(npm_bootstrap_failure 'AxiosError: Request failed with status code 401')"
  "$(npm_bootstrap_failure 'AxiosError: Request failed with status code 403')"
  "$(npm_bootstrap_failure 'AxiosError: Request failed with status code 404')"
  "$(npm_bootstrap_failure 'AxiosError: Request failed with status code 429')"
  "$(npm_engine_failure "Not authorized. Please check the user token in the property 'sonar.token' or 'sonar.login' (deprecated).")"
  "$(npm_engine_failure 'Server failed to process report. Please check server logs: HTTP code 404')"
  "$(npm_engine_failure "File src/app.ts can't be indexed twice. Please check that inclusion/exclusion patterns produce disjoint sets for main and test files")"
  "$(npm_engine_failure 'QUALITY GATE STATUS: FAILED - View details on https://sonarqube.example.com/dashboard?id=owner_repo')"
  # The verdict decides, even after an earlier call that a retry would have been for.
  "$(npm_bootstrap_failure 'Error: read ECONNRESET')
$(npm_engine_failure 'QUALITY GATE STATUS: FAILED - View details on https://sonarqube.example.com/dashboard?id=owner_repo')"
)
npm_retried=''
for output in "${NPM_FAILED[@]}"; do
  npm_fx=$(make_fixtures)
  plan_scanner_call "$npm_fx" 1 7 "$output"
  npm_run=$(run_yarn_sonar "$npm_fx")
  if [[ "$(run_exit_code "$npm_run")" -ne 7 ]] || [[ "$(scanner_calls "$npm_run")" -ne 1 ]] \
    || [[ -n "$(scanner_sleeps "$npm_run")" ]]; then
    npm_retried+=" [$(grep -m 1 'ERROR' <<< "$output")]"
  fi
done
if [[ -z "$npm_retried" ]]; then
  print_result 0 "a 4xx, a broken analysis and a failed gate each fail at once, with the script's own exit code"
else
  print_result 1 "the npm scanner was retried, or lost its exit code, on:$npm_retried"
fi

echo "TEST 50: the npm scanner has the same budget, and the log names the command"
npm_away_fx=$(make_fixtures)
for n in 1 2 3; do
  plan_scanner_call "$npm_away_fx" "$n" 3 "$(npm_bootstrap_failure 'AxiosError: Request failed with status code 503')"
done
npm_away_run=$(run_yarn_sonar "$npm_away_fx" SONARQUBE_ATTEMPTS=3 SONARQUBE_RETRY_DELAY=7)
npm_away_log=$(run_log "$npm_away_run")
if [[ "$(run_exit_code "$npm_away_run")" -eq 3 ]] \
  && [[ "$(scanner_calls "$npm_away_run")" -eq 3 ]] \
  && [[ "$(scanner_sleeps "$npm_away_run")" == '7 14' ]] \
  && [[ "$(cat "$(dirname "$npm_away_run")/.scanner-arguments")" == 'sonar' ]] \
  && [[ "$(grep -c 'An error occurred: AxiosError' "$npm_away_log")" -eq 3 ]] \
  && grep -Fxq 'yarn sonar failed because the SonarQube server was unreachable or answered 5xx (attempt 1 of 3); retrying in 7s.' "$npm_away_log" \
  && grep -Fxq 'ERROR: yarn sonar could not reach the SonarQube server on all 3 attempts.' "$npm_away_log"; then
  print_result 0 "yarn sonar runs three times, 7s and 14s apart, streams its output and keeps its last exit code"
else
  print_result 1 "the retry of yarn sonar was not honoured (exit $(run_exit_code "$npm_away_run"), calls $(scanner_calls "$npm_away_run"), waits '$(scanner_sleeps "$npm_away_run")', log: $(head -c 600 "$npm_away_log"))"
fi

echo "TEST 51: retry.sh without a scanner to run fails"
if no_command=$("$RETRY_SCRIPT" 2>&1); then
  print_result 1 "retry.sh passed without a scanner to run (output: $no_command)"
elif [[ "$no_command" == 'Usage: retry.sh '* ]]; then
  print_result 0 "retry.sh without a command fails and prints its usage"
else
  print_result 1 "retry.sh without a command did not print its usage (output: $no_command)"
fi

echo "TEST 52: run.sh and every template that starts the npm scanner go through retry.sh"
AZURE_YARN_SONAR="$REPO_ROOT/azure-devops/javascript/stages/35-management/steps/sonarqube.yaml"
GITLAB_YARN_SONAR="$REPO_ROOT/gitlab/javascript/stages/35-management/npm-yarn.yaml"
# Print the line of the first match of $1 in $2 that is not a comment, or nothing.
line_of() {
  local pattern=$1
  local file=$2
  grep -nE "$pattern" "$file" | grep -vE '^[0-9]+:[[:space:]]*#' | head -n 1 | cut -d: -f1
}

bare=$(grep -rnE '(yarn|npm)( run)? sonar([^[:alnum:]:-]|$)' "$REPO_ROOT/azure-devops" "$REPO_ROOT/gitlab" \
  "$REPO_ROOT/github" "$REPO_ROOT/.github/workflows" --include='*.yaml' --include='*.yml' \
  | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' | grep -vF '/global/scripts/tools/sonarqube/retry.sh yarn sonar' || true)
if [[ -z "$bare" ]]; then
  print_result 0 "no template runs the project's sonar script on its own"
else
  print_result 1 "a template runs the npm scanner without the retry: ${bare//"$REPO_ROOT/"/}"
fi

azure_checkout=$(line_of 'template:.*/global/abstracts/scripts-repo\.yaml' "$AZURE_YARN_SONAR" || true)
azure_scan=$(line_of '\$\(Scripts\.Directory\)/global/scripts/tools/sonarqube/retry\.sh yarn sonar$' "$AZURE_YARN_SONAR" || true)
if [[ -n "$azure_checkout" ]] && [[ -n "$azure_scan" ]] && [[ "$azure_checkout" -lt "$azure_scan" ]]; then
  print_result 0 "the Azure DevOps step checks the scripts out, then runs yarn sonar through retry.sh"
else
  print_result 1 "the Azure DevOps step does not run yarn sonar through retry.sh (checkout: ${azure_checkout:-$MISSING}, scan: ${azure_scan:-$MISSING})"
fi

gitlab_job="$TEST_DIR/gitlab-report-sonarqube.yaml"
sed -n '/^report:sonarqube:/,/^report:dependency-track:/p' "$GITLAB_YARN_SONAR" > "$gitlab_job"
gitlab_checkout=$(line_of '!reference \[ \.scripts-repo, before_script \]' "$gitlab_job" || true)
gitlab_scan=$(line_of '[$]SCRIPTS_DIR/global/scripts/tools/sonarqube/retry\.sh yarn sonar$' "$gitlab_job" || true)
if [[ -n "$gitlab_checkout" ]] && [[ -n "$gitlab_scan" ]] && [[ "$gitlab_checkout" -lt "$gitlab_scan" ]]; then
  print_result 0 "the GitLab CI job checks the scripts out, then runs yarn sonar through retry.sh"
else
  print_result 1 "the GitLab CI job does not run yarn sonar through retry.sh (checkout: ${gitlab_checkout:-$MISSING}, scan: ${gitlab_scan:-$MISSING})"
fi

# A `!reference` to the checkout's lines does not bring the variables they read, and with those empty
# `git fetch` has no repository to fetch from. The job fills them in as it runs, with the checkout's own
# defaults: declared on the job, they would outrank the pin a project sets at the top of its file.
checkout_defaults=$(sed -n "/^\.scripts-repo:/,/^  before_script:/s/^    \([A-Z_]*\): '\(.*\)'$/\1=\2/p" \
  "$REPO_ROOT/gitlab/global/abstracts/scripts-repo.yaml")
fill_in=$(sed -n '1,/!reference \[ \.scripts-repo, before_script \]/s/^    - \(export PIPELINES_.*\)$/\1/p' "$gitlab_job")
# Print the variables the checkout reads, for a project that sets the ones given as arguments.
checkout_variables() {
  env -i "$@" "$BASH" -c "$fill_in"'
    printf "PIPELINES_REF=%s\nPIPELINES_REPO=%s\n" "$PIPELINES_REF" "$PIPELINES_REPO"'
}

unpinned=$(checkout_variables)
if [[ -n "$checkout_defaults" ]] && [[ "$unpinned" == "$checkout_defaults" ]]; then
  print_result 0 "the GitLab CI job gives the checkout its own defaults"
else
  print_result 1 "the GitLab CI job does not give the checkout its defaults (expected: ${checkout_defaults:-$MISSING}, got: $unpinned)"
fi

pinned=$(checkout_variables 'PIPELINES_REF=4.23.0' 'PIPELINES_REPO=https://example.com/pipelines.git')
if [[ "$pinned" == $'PIPELINES_REF=4.23.0\nPIPELINES_REPO=https://example.com/pipelines.git' ]] \
  && ! grep -qE '^    PIPELINES_[A-Z]+:' "$gitlab_job"; then
  print_result 0 "the GitLab CI job leaves the scripts a project pins alone"
else
  print_result 1 "the GitLab CI job overrides the scripts a project pins (got: $pinned)"
fi

if grep -qE '^"[$]SCRIPTS_DIR/global/scripts/tools/sonarqube/retry\.sh" sonar-scanner$' "$SONAR_SCRIPT" \
  && ! grep -q 'SONARQUBE_TRANSIENT_FAILURE' "$SONAR_SCRIPT"; then
  print_result 0 "run.sh runs sonar-scanner through retry.sh and holds no second copy of the retry"
else
  print_result 1 "run.sh does not leave the retry to retry.sh"
fi

# =============================================================================
# Summary
# =============================================================================
echo ""
echo "=============================="
echo "Results: $TESTS_PASSED passed, $TESTS_FAILED failed"
echo "=============================="
[[ "$TESTS_FAILED" -eq 0 ]]
