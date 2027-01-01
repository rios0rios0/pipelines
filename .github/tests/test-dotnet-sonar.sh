#!/usr/bin/env bash
#
# The Azure DevOps .NET `report:sonarqube` step starts its scan with one whole command.
#
# The step is a literal YAML block, where a line is a command of its own unless the one before it
# ends in a backslash. `dotnet sonarscanner begin` once stood over three lines without one: it ran
# without the server's address and failed, `set -e` ended the step there, and `continueOnError` kept
# the job green, so no analysis was ever sent and nothing said so.
#
# The step's script is taken from its file and run against stand-ins that record what they are given.
#
# Asserts:
#   1. the scan starts with the project, the server, the token and the gate, the solution is built,
#      and the scan ends, in that order;
#   2. the project's key and name come from the pipeline's own when neither is set;
#   3. a scan that does not start fails the step before anything is built.

set -u

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)" || exit 1

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'
TESTS_PASSED=0
TESTS_FAILED=0

pass() { printf '%b  PASS: %s%b\n' "$GREEN" "$1" "$NC"; TESTS_PASSED=$((TESTS_PASSED + 1)); }
fail() { local description="$1" detail="${2:-}"; printf '%b  FAIL: %s%b\n' "$RED" "$description" "$NC"; [[ -n "$detail" ]] && printf '%s\n' "$detail" | sed 's/^/        /'; TESTS_FAILED=$((TESTS_FAILED + 1)); }
assert_eq() { # assert_eq <description> <expected> <actual>
  local description="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then pass "$description"; else fail "$description" "expected: $expected"$'\n'"actual:   $actual"; fi
}

WORK="$(mktemp -d)" || exit 1
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" || exit 1

# The step as the agent's shell gets it: the pipeline's one macro is expanded before the script runs.
# shellcheck disable=SC2016  # the macro as it stands in the file, which nothing here expands
awk '/^          - script: \|$/ { on = 1; next } on && /^            [^ ]/ { exit } on' \
  "$SCRIPTS_DIR/azure-devops/dotnet/stages/35-management/core.yaml" \
  | sed 's/\$(Restore\.SlnFile)/app.sln/' > "$WORK/step.sh"

cat > "$WORK/bin/dotnet" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "$RECORD"
[ "$1 $2" != "sonarscanner ${FAILING:-none}" ]
STUB
printf '#!/bin/sh\n' > "$WORK/bin/apt-get"
chmod +x "$WORK/bin/dotnet" "$WORK/bin/apt-get" || exit 1

# run_step <name> [VARIABLE=value]... -- runs the step with nothing else of this machine's
# environment. The commands `dotnet` was given are in `<name>.log`, the exit code in $CODE.
run_step() {
  local name="$1"
  shift
  : > "$WORK/$name.log"
  CODE=0
  (cd "$WORK" && env -i PATH="$WORK/bin:$PATH" RECORD="$WORK/$name.log" SYSTEM_TEAMPROJECT='My Team' \
    BUILD_REPOSITORY_NAME='app' SONAR_HOST_URL='https://sonar.example.invalid' \
    SONAR_TOKEN='fixture-token-placeholder' "$@" bash step.sh > "$WORK/$name.out" 2>&1) || CODE=$?
}

echo "=== The step's commands ==="
# given: a pipeline that names its project
# when: the step runs
run_step named SONAR_PROJECT_KEY='app-key' SONAR_PROJECT_NAME='The App'
# then: each command is whole, and in its place
assert_eq "it succeeds" "0" "$CODE"
assert_eq "it installs the scanner, starts the scan, builds the solution and ends the scan" \
  "tool install --global dotnet-sonarscanner
sonarscanner begin /name:The App /key:app-key /d:sonar.host.url=https://sonar.example.invalid /d:sonar.token=fixture-token-placeholder /d:sonar.qualitygate.wait=true /d:sonar.coverage.exclusions=Tests/**
build app.sln
sonarscanner end /d:sonar.token=fixture-token-placeholder" "$(cat "$WORK/named.log")"

# given: a pipeline that names neither the project's key nor its name
# when: the step runs
run_step derived
# then: both come from the team project and the repository
assert_eq "without a key or a name, both come from the team project and the repository" \
  "/name:My Team/app /key:My_Team_app" "$(sed -n 's/^sonarscanner begin \(.*\) \/d:sonar\.host\.url=.*/\1/p' "$WORK/derived.log")"

# given: a server that refuses the scan
# when: the step runs
run_step refused FAILING='begin'
# then: the step fails there
assert_eq "a scan that does not start fails the step" "1" "$CODE"
assert_eq "...and builds nothing" "0" "$(grep -c '^build ' "$WORK/refused.log")"

echo ""
echo "Tests passed: $TESTS_PASSED"
if [[ "$TESTS_FAILED" -gt 0 ]]; then
  echo -e "${RED}Tests failed: $TESTS_FAILED${NC}"
  exit 1
fi
