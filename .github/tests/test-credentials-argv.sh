#!/usr/bin/env bash
#
# No pipeline file hands a credential to a command as an argument.
#
# Argv is world-readable: any user of the machine can read it in `ps` and in `/proc/<pid>/cmdline`
# for as long as the command runs, and a runner is often shared. So a token goes in on stdin
# (`curl --header @-`, `curl --config -`, `docker login --password-stdin`) or through the
# environment. `printf` is a builtin of every shell the jobs use, so what it is given starts no
# process and shows in neither.
#
# Asserts:
#   1. no line of the templates, workflows and scripts gives a variable named like a credential to an
#      option that would carry it on argv, but the lines listed below; a listed line that is gone
#      fails too, so the list cannot outlive what it excuses;
#   2. the check fires: on every form this repository once had, and on none that replaced them;
#   3. the two GitLab commands no other suite runs still work, taken from their files and run
#      against stand-ins that record argv and stdin. `release-bump-formats` and
#      `release-batched-bumps` do the same for the two release jobs.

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

# SonarScanner for .NET takes the token as a property on both of its commands. Its current
# documentation names no other way, and none for `end`
# (https://docs.sonarsource.com/sonarqube-server/analyzing-source-code/scanners/dotnet/using, read
# 2026-12-25), so these stay until it does.
# shellcheck disable=SC2016  # the lines as they stand in the files, which nothing here expands
LISTED='azure-devops/dotnet/stages/35-management/core.yaml: /d:sonar.host.url="$SONAR_HOST_URL" /d:sonar.token="$SONAR_TOKEN" \
azure-devops/dotnet/stages/35-management/core.yaml: dotnet sonarscanner end /d:sonar.token="$SONAR_TOKEN"
gitlab/dotnet/stages/35-management/sdk.yaml: /d:sonar.host.url="$SONAR_HOST_URL" /d:sonar.token="$SONAR_TOKEN"
gitlab/dotnet/stages/35-management/sdk.yaml: - dotnet sonarscanner end /d:sonar.token="$SONAR_TOKEN"'

# argued <root> <file>... -- `file: line` for every line that puts a credential on a command line, a
# comment aside. An option's value may be quoted, and may hold text before the variable
# (`"Authorization: Bearer $TOKEN"`). `-u` and `-p` mean a user and a password to a login and to
# curl alone: to `mkdir` and `cp` they mean something else.
argued() {
  local root="$1" credential value option short url
  shift
  # shellcheck disable=SC2016  # a pattern, not an expansion
  credential='\$[({]*[[:space:]]*[A-Za-z_.]*(token|password|passwd|secret|api_?key|credential)'
  value="(\"[^\"]*|'[^']*|[^[:space:]\"']*)"
  option="(^|[[:space:]])(-H|--header|--user|--username|--password|--token|--auth|--api-key|--build-arg|/d:sonar\.token|-Dsonar\.token)[=[:space:]]*$value$credential"
  short="(login|curl)[[:space:]]([^|]*[[:space:]])?-[up][[:space:]]*$value$credential"
  url="://[^[:space:]\"'@]*${credential}[^[:space:]\"'@/]*@"
  (cd "$root" && grep -HiE -e "$option" -e "$short" -e "$url" -- "$@" < /dev/null) \
    | sed -E 's/^([^:]+):[[:space:]]*/\1: /' | grep -vE '^[^:]+: #'
}

echo "=== No pipeline file puts a credential on a command line ==="
mapfile -t FILES < <(cd "$SCRIPTS_DIR" && git ls-files -- azure-devops gitlab github global makefiles .github/workflows .github/scripts \
  | grep -E '\.(ya?ml|sh|mk)$')
if [[ "${#FILES[@]}" -gt 100 ]]; then
  pass "there are files to read (${#FILES[@]})"
else
  fail "there are files to read" "only ${#FILES[@]}"
fi
FOUND="$(argued "$SCRIPTS_DIR" "${FILES[@]}")"
assert_eq "no line does, but those listed with their reason" "" "$(grep -vxF -- "$LISTED" <<< "$FOUND")"
assert_eq "every listed line is still there" "" "$(grep -vxF -- "$FOUND" <<< "$LISTED")"

echo ""
echo "=== The check fires ==="
while IFS= read -r line; do
  printf '%s\n' "$line" > "$WORK/fixture.yaml"
  if [[ -n "$(argued "$WORK" fixture.yaml)" ]]; then pass "reported: $line"; else fail "reported: $line"; fi
done <<'CASES'
    - docker login -u $CI_REGISTRY_USER -p $CI_REGISTRY_PASSWORD $CI_REGISTRY
               --header "JOB-TOKEN: $CI_JOB_TOKEN" \
      curl --header "JOB-TOKEN: ${CI_JOB_TOKEN}" --upload-file build/dist/*.deb ${PACKAGE_REGISTRY_URL}
                                     --header "Authorization: Bearer $(System.AccessToken)" \
      curl -H 'Authorization: Bearer ${{ secrets.api_token }}' https://api.example.invalid
      curl -sS -u "user:$API_KEY" https://api.example.invalid
      docker build --build-arg NPM_TOKEN=$NPM_TOKEN .
      some-cli --token="$SERVICE_TOKEN" deploy
      git clone "https://oauth2:${GIT_TOKEN}@git.example.invalid/group/project.git"
CASES
while IFS= read -r line; do
  printf '%s\n' "$line" > "$WORK/fixture.yaml"
  assert_eq "not reported: $line" "" "$(argued "$WORK" fixture.yaml)"
done <<'CASES'
    - printf '%s' "$CI_REGISTRY_PASSWORD" | docker login --username "$CI_REGISTRY_USER" --password-stdin "$CI_REGISTRY"
      printf 'JOB-TOKEN: %s\n' "$CI_JOB_TOKEN" | curl --header @- https://api.example.invalid
      # curl --header "JOB-TOKEN: $CI_JOB_TOKEN" is what this replaced
      mkdir -p "$SECRETS_DIR"
      dart pub token add https://pub.example.invalid --env-var PUB_TOKEN
          SONAR_TOKEN: $(SONAR_TOKEN)
CASES

echo ""
echo "=== The two GitLab commands, run as the jobs run them ==="
cat > "$WORK/bin/docker" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" > "$RECORD.argv"
cat > "$RECORD.stdin"
STUB
chmod +x "$WORK/bin/docker" && cp "$WORK/bin/docker" "$WORK/bin/curl" || exit 1

LOGIN="$(sed -n 's/^    - \(.*docker login .*\)$/\1/p' "$SCRIPTS_DIR/gitlab/global/abstracts/docker-login-push.yaml")"
PATH="$WORK/bin:$PATH" RECORD="$WORK/login" CI_REGISTRY='registry.example.invalid' CI_REGISTRY_USER='fixture-user' \
  CI_REGISTRY_PASSWORD='fixture password' sh -ec "$LOGIN"
assert_eq "the registry login names the user and the registry, and reads the password from stdin" \
  "login --username fixture-user --password-stdin registry.example.invalid" "$(cat "$WORK/login.argv")"
assert_eq "...the password as it is, with no newline added" "fixture password." "$(cat "$WORK/login.stdin"; printf '.')"

awk '/JOB-TOKEN/ { on = 1 } /^  artifacts:/ { on = 0 } on' "$SCRIPTS_DIR/gitlab/golang/stages/40-delivery/binary.yaml" > "$WORK/upload.sh"
mkdir -p "$WORK/project/build/dist" && : > "$WORK/project/build/dist/app.deb" || exit 1
(cd "$WORK/project" && PATH="$WORK/bin:$PATH" RECORD="$WORK/upload" CI_JOB_TOKEN='fixture-token-placeholder' \
  PACKAGE_REGISTRY_URL='https://gitlab.example.invalid/packages' BUILD_ARTIFACT='app.deb' sh -eu "$WORK/upload.sh")
assert_eq "the package upload sends the file to the registry, and reads its header from stdin" \
  "--header @- --upload-file build/dist/app.deb https://gitlab.example.invalid/packages/app.deb" "$(cat "$WORK/upload.argv")"
assert_eq "...where the job token is" "JOB-TOKEN: fixture-token-placeholder" "$(cat "$WORK/upload.stdin")"

echo ""
echo "Tests passed: $TESTS_PASSED"
if [[ "$TESTS_FAILED" -gt 0 ]]; then
  echo -e "${RED}Tests failed: $TESTS_FAILED${NC}"
  exit 1
fi
