#!/usr/bin/env bash
# ARGV, CURL_STDIN, STDOUT, RC, CALLS, SLEEPS and GITLAB_ABSTRACT are read only
# from inside the single-quoted condition strings that `assert_true` evaluates,
# which ShellCheck cannot follow — so every one of them reads as unused. The
# alternative is passing seven values into each assertion, which would bury what
# each test is actually claiming.
# shellcheck disable=SC2034

set -e

# Test script for the Dependency-Track BOM uploader
# (global/scripts/tools/dependency-track/run.sh) and its cross-platform wiring.
#
# WHY THIS EXISTS. Dependency-Track identifies a project by the PAIR
# `(name, version)` — each pair is a separate entity with its own UUID and
# findings, and there is no "project that holds several versions". An uploader
# that sends the release version with `autoCreate=true` therefore mints a
# permanent new project on every bump. One consuming instance reached 2585
# projects across 77 names that way, with every upload returning HTTP 200 the
# whole time. Nothing in this failure mode is visible from a job's exit code,
# which is why each leg of it is pinned by an assertion below.
#
# The uploader is exercised FOR REAL: a stub `curl` is put on PATH, run.sh is
# invoked, and the recorded argv is asserted against. That checks what the tool
# is actually told rather than what the script looks like it says — the same
# approach as .github/tests/test-dependency-check.sh.

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export SCRIPTS_DIR
RUN_SH="$SCRIPTS_DIR/global/scripts/tools/dependency-track/run.sh"
GITLAB_ABSTRACT="$SCRIPTS_DIR/gitlab/global/stages/35-management/abstracts.yaml"

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

TESTS_PASSED=0
TESTS_FAILED=0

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

WORK_DIR="$(mktemp -d)" || exit 1
declare -A MODULE_BOMS=()
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

# Stands up a throwaway project holding $BOM as build/reports/bom.json, puts a
# stub `curl` on PATH that records its argv AND its stdin, runs the script, and
# leaves the results in $ARGV / $CURL_STDIN / $STDOUT / $RC. ARGV and CURL_STDIN
# are the LAST call's; CALLS counts the calls.
#
# The stub answers 200 unless STUB_STATUSES queues other answers, one per call
# (`STUB_STATUSES='521 200' run_against_stub ...`), and `000` exits the way curl
# does when no response came back at all. A stub `sleep` records each wait in
# SLEEPS instead of waiting, so the retry tests run the real delays in no time.
run_against_stub() {
  local bom_content="$1"
  shift

  local project_dir="$WORK_DIR/project"
  rm -rf "$project_dir"
  mkdir -p "$project_dir/bin" "$project_dir/build/reports"

  if [[ "$bom_content" != 'NO_BOM' ]]; then
    printf '%s' "$bom_content" > "$project_dir/build/reports/bom.json"
  fi
  # MODULE_BOMS lays out one BOM per module directory, the way the Go generator
  # writes a repository with no module at its root.
  local module
  for module in "${!MODULE_BOMS[@]}"; do
    mkdir -p "$project_dir/build/reports/modules/$module"
    printf '%s' "${MODULE_BOMS[$module]}" > "$project_dir/build/reports/modules/$module/bom.json"
  done

  local argv_file="$project_dir/argv.txt"
  local stdin_file="$project_dir/curl-stdin.txt"
  local status_file="$project_dir/statuses.txt"
  local calls_file="$project_dir/calls.txt"
  local sleeps_file="$project_dir/sleeps.txt"
  local argv_all_file="$project_dir/argv-all.txt"
  cat > "$project_dir/bin/curl" <<EOF
#!/usr/bin/env sh
printf '%s\n' "\$@" > '$argv_file'
printf '%s\n' "\$@" >> '$argv_all_file'
echo '=== end of call' >> '$argv_all_file'
cat > '$stdin_file'
echo call >> '$calls_file'
# Every BOM handed to the upload is kept, numbered by call, for the tests that read one.
for arg in "\$@"; do
  case "\$arg" in bom=@*) cp "\${arg#bom=@}" "$project_dir/bom-\$(wc -l < '$calls_file' | tr -d ' ').json" ;; esac
done
# run.sh reads this as the HTTP status from --write-out.
status=200
if [ -s '$status_file' ]; then
  status=\$(head -n 1 '$status_file')
  tail -n +2 '$status_file' > '$status_file.next'
  mv '$status_file.next' '$status_file'
fi
# Any answer but a 2xx carries a body, as Cloudflare's \`error code: 521\` does,
# written where run.sh told curl to put the response.
output=''
previous=''
for arg in "\$@"; do
  [ "\$previous" = '--output' ] && output="\$arg"
  previous="\$arg"
done
case "\$status" in
  2??) ;;
  *) [ -n "\$output" ] && printf '%s\n' "\${STUB_BODY:-error code: \$status}" > "\$output" ;;
esac
printf '%s' "\$status"
[ "\$status" = '000' ] && exit 7
exit 0
EOF
  chmod +x "$project_dir/bin/curl"
  cat > "$project_dir/bin/sleep" <<EOF
#!/usr/bin/env sh
printf '%s\n' "\$1" >> '$sleeps_file'
EOF
  chmod +x "$project_dir/bin/sleep"

  : > "$argv_file"
  : > "$argv_all_file"
  : > "$stdin_file"
  : > "$calls_file"
  : > "$sleeps_file"
  if [[ -n "${STUB_STATUSES:-}" ]]; then
    # One status per word, so the expansion is unquoted on purpose.
    # shellcheck disable=SC2086
    printf '%s\n' $STUB_STATUSES > "$status_file"
  else
    : > "$status_file"
  fi

  set +e
  (
    cd "$project_dir" || exit 1
    # Clear every variable under test so each case starts from a known state;
    # a leaked CI variable from the host would make these results meaningless.
    unset CI_COMMIT_TAG CI_COMMIT_BRANCH CI_DEFAULT_BRANCH CI_MERGE_REQUEST_IID
    unset BUILD_SOURCEBRANCH BUILD_REASON GITHUB_REF
    unset BUILD_REPOSITORY_NAME CI_PROJECT_NAME GITHUB_REPOSITORY
    unset DEPENDENCY_TRACK_IS_LATEST DEPENDENCY_TRACK_DEFAULT_BRANCH
    unset DEPENDENCY_TRACK_PARENT_NAME DEPENDENCY_TRACK_PARENT_VERSION
    unset DEPENDENCY_TRACK_PROJECT_NAME DEPENDENCY_TRACK_PROJECT_VERSION
    unset DEPENDENCY_TRACK_UPLOAD_ON_PULL_REQUEST
    unset DEPENDENCY_TRACK_ATTEMPTS DEPENDENCY_TRACK_RETRY_DELAY
    export PATH="$project_dir/bin:$PATH"
    export SCRIPTS_DIR
    export REPORT_PATH='build/reports'
    export DEPENDENCY_TRACK_HOST_URL='https://dt.example.com'
    export DEPENDENCY_TRACK_TOKEN='fixture-token-placeholder'
    env "$@" "$RUN_SH" > "$project_dir/stdout.txt" 2>&1
  )
  RC=$?
  set -e

  ARGV="$(cat "$argv_file")"
  ARGV_ALL="$(cat "$argv_all_file")"
  PROJECT_DIR="$project_dir"
  CURL_STDIN="$(cat "$stdin_file")"
  STDOUT="$(cat "$project_dir/stdout.txt")"
  CALLS="$(wc -l < "$calls_file" | tr -d ' ')"
  SLEEPS="$(tr '\n' ' ' < "$sleeps_file")"
  SLEEPS="${SLEEPS% }"
}

# A BOM shaped the way cyclonedx-gomod / cyclonedx-npm actually emit one.
BOM_OK='{"bomFormat":"CycloneDX","specVersion":"1.6","metadata":{"component":{"type":"application","name":"my-app","version":"7.8.0"}},"components":[]}'
BOM_SCOPED='{"bomFormat":"CycloneDX","specVersion":"1.6","metadata":{"component":{"type":"application","name":"@org/app","version":"1.0.0"}},"components":[]}'
BOM_NO_COMPONENT='{"bomFormat":"CycloneDX","specVersion":"1.6","components":[]}'
BOM_NO_VERSION='{"bomFormat":"CycloneDX","specVersion":"1.6","metadata":{"component":{"type":"application","name":"my-app"}},"components":[]}'

echo '============================================================'
echo 'Test 1: a BOM with no metadata.component fails loudly'
echo '============================================================'
# `jq -r` prints the STRING `null` for a missing key, and `null` is a perfectly
# valid project name — so this used to create a project literally called `null`
# and keep updating it forever, with a green job every time.
run_against_stub "$BOM_NO_COMPONENT"
assert_true 'exits non-zero instead of uploading' '[[ $RC -ne 0 ]]'
assert_true 'never calls curl' '[[ -z "$ARGV" ]]'
assert_true 'names the missing field' '[[ "$STDOUT" == *"metadata.component.name"* ]]'
assert_true 'never sends a project named null' '[[ "$ARGV" != *"projectName=null"* ]]'

echo '============================================================'
echo 'Test 2: the happy path sends the identity fields'
echo '============================================================'
run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main
assert_true 'exits zero' '[[ $RC -eq 0 ]]'
assert_true 'sends projectName' '[[ "$ARGV" == *"projectName=my-app"* ]]'
assert_true 'sends projectVersion' '[[ "$ARGV" == *"projectVersion=7.8.0"* ]]'
assert_true 'sends autoCreate' '[[ "$ARGV" == *"autoCreate=true"* ]]'
assert_true 'sends the BOM file' '[[ "$ARGV" == *"bom=@build/reports/bom.json"* ]]'

echo '============================================================'
echo 'Test 3: the API key never reaches argv'
echo '============================================================'
# argv is world-readable through `ps` and /proc/<pid>/cmdline, which on a shared
# or self-hosted runner means every other job on that host. Same rule the deploy
# providers and the Dependency-Check runner already follow.
assert_true 'token is absent from argv' '[[ "$ARGV" != *"fixture-token-placeholder"* ]]'
assert_true 'no X-Api-Key header on argv' '[[ "$ARGV" != *"X-Api-Key"* ]]'
assert_true 'token is passed on stdin instead' '[[ "$CURL_STDIN" == *"X-Api-Key: fixture-token-placeholder"* ]]'
assert_true 'stdin is a curl config header line' '[[ "$CURL_STDIN" == "header = "* ]]'

echo '============================================================'
echo 'Test 4: the scoped-name normalisation is applied'
echo '============================================================'
# The GitLab inline curl used to skip this, so a scoped npm package uploaded as
# `@org/app` from GitLab and `@org-app` from Azure — two projects, one app.
run_against_stub "$BOM_SCOPED" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main
assert_true 'slash becomes a dash' '[[ "$ARGV" == *"projectName=@org-app"* ]]'
assert_true 'no raw slash in the name' '[[ "$ARGV" != *"projectName=@org/app"* ]]'

# curl reads a `-F` value that starts with `@` or `<` as a FILE to attach, so `-F
# projectName=@org-app` made curl look for a file called `org-app` and exit 26 before
# sending anything. Every text field goes as `--form-string`; only the BOM is a file.
SCOPED_FLAG="$(printf '%s\n' "$ARGV" | grep -B1 -x 'projectName=@org-app' | head -n 1)"
FILE_FIELDS="$(printf '%s\n' "$ARGV" | awk 'previous == "-F" { print } { previous = $0 }')"
assert_true 'a scoped name goes as --form-string, so its @ is never read as a file' \
  '[[ "$SCOPED_FLAG" == "--form-string" ]]'
assert_true 'the BOM is the only field sent as -F' \
  '[[ "$FILE_FIELDS" == bom=@* && "$(printf "%s\n" "$FILE_FIELDS" | grep -c .)" -eq 1 ]]'

# ...and it is applied to the OVERRIDE as well, not only to the BOM-derived
# name. An override names the same project the BOM path would produce, so a
# variable that skipped normalisation would let one platform file `@org/app`
# while another filed `@org-app` — re-opening the split from the line above
# through the very knob added to control it. (Copilot, PR #612.)
run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main \
  DEPENDENCY_TRACK_PROJECT_NAME='@org/override'
assert_true 'override is normalised too' '[[ "$ARGV" == *"projectName=@org-override"* ]]'
assert_true 'override keeps no raw slash' '[[ "$ARGV" != *"projectName=@org/override"* ]]'

echo '============================================================'
echo 'Test 4b: a token containing a line break is refused'
echo '============================================================'
# curl's config format is LINE-based, so a newline ends the `header = "..."`
# directive regardless of quoting and everything after it parses as further
# directives — `output = ...` to capture the response, another `header = ...`
# to tamper with the request. Escaping backslashes and quotes does not close
# that, because those are within-line concerns. (Copilot, PR #612.)
# `$'\n'` (ANSI-C quoting), NOT `$(printf '\n')` — command substitution strips
# trailing newlines, so the `$(...)` form yields an empty string and the fixture
# silently carries no line break at all. It then "passes" against a script with
# no guard whatsoever, which is the worst way for a security test to be wrong.
run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main \
  "DEPENDENCY_TRACK_TOKEN=good"$'\n'"output = /tmp/pwned"
assert_true 'exits non-zero' '[[ $RC -ne 0 ]]'
assert_true 'never calls curl' '[[ -z "$ARGV" ]]'
assert_true 'no injected directive reaches curl stdin' '[[ "$CURL_STDIN" != *"output = /tmp/pwned"* ]]'
assert_true 'names the cause' '[[ "$STDOUT" == *"line break"* ]]'

echo '============================================================'
echo 'Test 5: isLatest is gated on the ref'
echo '============================================================'
# At most one version per name carries isLatest, and a collection project with
# AGGREGATE_LATEST_VERSION_CHILDREN reads its metrics from that child. Asserting
# it from every run moved the flag backwards onto older versions.
run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main
assert_true 'GitLab default branch  -> isLatest=true' '[[ "$ARGV" == *"isLatest=true"* ]]'

run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=feature/x CI_DEFAULT_BRANCH=main
assert_true 'GitLab feature branch  -> isLatest=false' '[[ "$ARGV" == *"isLatest=false"* ]]'

run_against_stub "$BOM_OK" CI_COMMIT_TAG=v1.2.3
assert_true 'GitLab tag             -> isLatest=true' '[[ "$ARGV" == *"isLatest=true"* ]]'

run_against_stub "$BOM_OK" BUILD_SOURCEBRANCH=refs/tags/v1.2.3
assert_true 'Azure tag              -> isLatest=true' '[[ "$ARGV" == *"isLatest=true"* ]]'

run_against_stub "$BOM_OK" GITHUB_REF=refs/tags/v1.2.3
assert_true 'GitHub tag             -> isLatest=true' '[[ "$ARGV" == *"isLatest=true"* ]]'

# Azure publishes no default-branch variable, so an unaided branch build cannot
# be classified. It must still UPLOAD (silence is worse than an extra project)
# but must not claim the latest flag.
run_against_stub "$BOM_OK" BUILD_SOURCEBRANCH=refs/heads/main
assert_true 'Azure branch, unaided  -> uploads' '[[ "$ARGV" == *"projectName=my-app"* ]]'
assert_true 'Azure branch, unaided  -> isLatest=false' '[[ "$ARGV" == *"isLatest=false"* ]]'

run_against_stub "$BOM_OK" BUILD_SOURCEBRANCH=refs/heads/main DEPENDENCY_TRACK_DEFAULT_BRANCH=refs/heads/main
assert_true 'Azure branch + hint    -> isLatest=true' '[[ "$ARGV" == *"isLatest=true"* ]]'

run_against_stub "$BOM_OK" BUILD_SOURCEBRANCH=refs/heads/main DEPENDENCY_TRACK_DEFAULT_BRANCH=main
assert_true 'the hint accepts a bare branch name too' '[[ "$ARGV" == *"isLatest=true"* ]]'

run_against_stub "$BOM_OK"
assert_true 'no CI at all           -> isLatest=false' '[[ "$ARGV" == *"isLatest=false"* ]]'

run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=feature/x CI_DEFAULT_BRANCH=main DEPENDENCY_TRACK_IS_LATEST=true
assert_true 'an explicit override wins' '[[ "$ARGV" == *"isLatest=true"* ]]'

echo '============================================================'
echo 'Test 6: a merge/pull request never creates a project'
echo '============================================================'
# The single largest contributor to sprawl: a PR whose version file is already
# bumped mints that version's project before the merge, and keeps it if the
# merge never happens.
run_against_stub "$BOM_OK" CI_MERGE_REQUEST_IID=42
assert_true 'GitLab MR    -> skipped'    '[[ -z "$ARGV" ]]'
assert_true 'GitLab MR    -> exit 0'     '[[ $RC -eq 0 ]]'
assert_true 'GitLab MR    -> says why'   '[[ "$STDOUT" == *"pull request"* ]]'

run_against_stub "$BOM_OK" BUILD_REASON=PullRequest
assert_true 'Azure PR     -> skipped'    '[[ -z "$ARGV" ]]'

run_against_stub "$BOM_OK" BUILD_SOURCEBRANCH=refs/pull/7/merge
assert_true 'Azure PR ref -> skipped'    '[[ -z "$ARGV" ]]'

run_against_stub "$BOM_OK" GITHUB_REF=refs/pull/7/merge
assert_true 'GitHub PR    -> skipped'    '[[ -z "$ARGV" ]]'

run_against_stub "$BOM_OK" CI_MERGE_REQUEST_IID=42 DEPENDENCY_TRACK_UPLOAD_ON_PULL_REQUEST=true
assert_true 'the opt-in restores the upload' '[[ "$ARGV" == *"projectName=my-app"* ]]'

echo '============================================================'
echo 'Test 7: the collection parent is sent when configured'
echo '============================================================'
# BomResource.uploadBom resolves the parent ONLY inside its
# `if (project == null && autoCreate)` branch — verified in both 4.14 and 5.0.5
# — so these fields parent the projects this pipeline CREATES and can never
# re-parent one already in the portfolio.
run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main \
  DEPENDENCY_TRACK_PARENT_NAME=my-app
assert_true 'sends parentName' '[[ "$ARGV" == *"parentName=my-app"* ]]'
assert_true 'omits parentVersion when unset' '[[ "$ARGV" != *"parentVersion="* ]]'

run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main \
  DEPENDENCY_TRACK_PARENT_NAME=my-app DEPENDENCY_TRACK_PARENT_VERSION=collection
assert_true 'sends parentVersion when set' '[[ "$ARGV" == *"parentVersion=collection"* ]]'

run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main
assert_true 'sends no parent by default' '[[ "$ARGV" != *"parentName="* ]]'

echo '============================================================'
echo 'Test 8: identity overrides and the versionless case'
echo '============================================================'
run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main \
  DEPENDENCY_TRACK_PROJECT_NAME=override-name DEPENDENCY_TRACK_PROJECT_VERSION=override-version
assert_true 'the name override wins'    '[[ "$ARGV" == *"projectName=override-name"* ]]'
assert_true 'the version override wins' '[[ "$ARGV" == *"projectVersion=override-version"* ]]'

# A missing version is NOT fatal: Dependency-Track trims an empty projectVersion
# to null and keeps ONE versionless project that every build updates — strictly
# better than one project pinned to the literal version `null`.
run_against_stub "$BOM_NO_VERSION" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main
assert_true 'versionless BOM still uploads' '[[ $RC -eq 0 ]]'
assert_true 'versionless BOM warns'         '[[ "$STDOUT" == *"versionless"* ]]'
assert_true 'never sends the literal null'  '[[ "$ARGV" != *"projectVersion=null"* ]]'

echo '============================================================'
echo 'Test 9: a missing BOM is skipped, not failed'
echo '============================================================'
# Consumers without a language-specific BOM generator hit this on every build.
run_against_stub 'NO_BOM' CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main
assert_true 'exits zero'      '[[ $RC -eq 0 ]]'
assert_true 'never calls curl' '[[ -z "$ARGV" ]]'

echo '============================================================'
echo 'Test 10: cross-platform wiring parity'
echo '============================================================'
# A divergent second implementation is exactly what produced the duplication
# this whole change exists to remove, and three files that are each valid YAML
# on their own is something nothing else in CI would catch.
assert_true 'GitLab abstract calls the shared script' \
  'grep -q "global/scripts/tools/dependency-track/run.sh" "$GITLAB_ABSTRACT"'
assert_true 'GitLab abstract no longer inlines its own curl' \
  '! grep -q "api/v1/bom" "$GITLAB_ABSTRACT"'
assert_true 'GitLab abstract no longer uploads from merge requests' \
  '! grep -A6 "^\.dependency-track:" "$GITLAB_ABSTRACT" | grep -q "CI_MERGE_REQUEST_IID"'

# The Go job defines its own `script:`, and GitLab `extends` REPLACES rather
# than appends — so it generated a BOM and threw it away, green, forever.
assert_true 'GitLab Go job actually uploads its BOM' \
  'grep -q "tools/dependency-track/run.sh" "$SCRIPTS_DIR/gitlab/golang/stages/35-management/go.yaml"'

# The uploader reads the BOM's name and version with `jq`, and the golang image the
# Go job runs in ships none, so every upload stopped at `has no .metadata.component.name`.
# The install has to come before the uploader, in the job's own `script:`.
GITLAB_GO_DT="$SCRIPTS_DIR/gitlab/golang/stages/35-management/go.yaml"
go_jq_line="$(grep -n 'install -y --no-install-recommends jq' "$GITLAB_GO_DT" | head -1 | cut -d: -f1)"
go_upload_line="$(grep -n 'tools/dependency-track/run.sh' "$GITLAB_GO_DT" | head -1 | cut -d: -f1)"
assert_true 'GitLab Go job installs jq, which its golang image does not ship, before the upload' \
  '[[ -n "$go_jq_line" && -n "$go_upload_line" && $go_jq_line -lt $go_upload_line ]]'

azure_dt_files=$(grep -rl 'report_dependency_track' "$SCRIPTS_DIR/azure-devops" --include='*.yaml')
azure_total=0
azure_gated=0
for f in $azure_dt_files; do
  azure_total=$((azure_total + 1))
  if grep -q "ne(variables\['Build.Reason'\], 'PullRequest')" "$f"; then
    azure_gated=$((azure_gated + 1))
  fi
done
assert_true "every Azure dependency-track job is PR-gated ($azure_gated/$azure_total)" \
  '[[ $azure_total -gt 0 && $azure_gated -eq $azure_total ]]'

# A tag is the release, and the uploader claims `isLatest` for it, but every Azure management
# stage used to skip tags outright, so a released version never reached the portfolio. Each stage
# that uploads now runs on a tag for that job, asking only that nothing before it failed: every
# stage before it skips a tag, and a skipped stage fails `succeeded()`.
TAG_STAGE_CONDITION="condition: or(succeeded(), and(startsWith(variables['Build.SourceBranch'], 'refs/tags/'), not(failed()), not(canceled())))"
azure_tagged=0
for f in $azure_dt_files; do
  if grep -qF "$TAG_STAGE_CONDITION" "$f" \
    && ! grep -qE "^    condition: and\(succeeded\(\), not\(startsWith\(variables\['Build.SourceBranch'\], 'refs/tags/'\)\)\)" "$f"; then
    azure_tagged=$((azure_tagged + 1))
  fi
done
assert_true "every Azure stage that uploads runs on a tag build ($azure_tagged/$azure_total)" \
  '[[ $azure_total -gt 0 && $azure_tagged -eq $azure_total ]]'

# SonarQube stays off tags, as it was while the whole stage skipped them: a tag build runs no tests
# stage, so its analysis would carry no coverage.
SONAR_TAG_CONDITION="condition: and(succeeded(), not(startsWith(variables['Build.SourceBranch'], 'refs/tags/')))"
azure_sonar_files=$(grep -rl "job: 'report_sonarqube'" "$SCRIPTS_DIR/azure-devops" --include='*.yaml')
sonar_total=0
sonar_off_tags=0
for f in $azure_sonar_files; do
  sonar_total=$((sonar_total + 1))
  if grep -A8 "job: 'report_sonarqube'" "$f" | grep -qF "$SONAR_TAG_CONDITION"; then
    sonar_off_tags=$((sonar_off_tags + 1))
  fi
done
assert_true "every Azure SonarQube job stays off tag builds ($sonar_off_tags/$sonar_total)" \
  '[[ $sonar_total -gt 0 && $sonar_off_tags -eq $sonar_total ]]'

# Azure DevOps publishes no default-branch variable. A comparison against
# `Build.Repository.DefaultBranch` reads correct and is always an empty string,
# so it would disable every upload without a single error anywhere.
#
# Comments are stripped before matching, on the same reasoning as
# test-supply-chain.sh's `drop_comments`: the Azure templates carry a comment
# explaining why that variable must not be used, and a naive grep is failed by
# its own explanation.
assert_true 'no template invents Build.Repository.DefaultBranch' \
  '! grep -rHn "Build.Repository.DefaultBranch" "$SCRIPTS_DIR/azure-devops" --include="*.yaml" | grep -vE ":[0-9]+:[[:space:]]*(-[[:space:]]*)?#" | grep -q .'
assert_true 'the runner does not read BUILD_REPOSITORY_DEFAULTBRANCH either' \
  '! grep -q "BUILD_REPOSITORY_DEFAULTBRANCH" "$RUN_SH"'

# The jobs that hand-install tooling now need git, because the shared script is
# fetched with it.
for f in "$SCRIPTS_DIR"/gitlab/*/stages/35-management/*.yaml; do
  if grep -q 'curl jq' "$f"; then
    assert_true "$(basename "$(dirname "$(dirname "$(dirname "$f")")")") installs git alongside curl/jq" \
      'grep -q "curl jq git" "$f"'
  fi
done

echo '============================================================'
echo 'Test 11: a server that is briefly away is retried, nothing else is'
echo '============================================================'
# A restarting instance answers for a few minutes with no response at all, its
# proxy's 502/503/504, or Cloudflare's 521 ("origin down"). On 2026-10-21 one
# consuming instance went away for about two minutes, and the upload that
# reached it then was answered 521 while the same job passed on its next run. The
# upload is an upsert, so sending it again is safe; an answer that would be the
# same on every attempt is not retried.
STUB_STATUSES='521 521 200' run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main
assert_true 'a 521 is retried until the upload lands' '[[ $CALLS -eq 3 && $RC -eq 0 ]]'
assert_true 'the wait grows with each attempt (30s, then 60s)' '[[ "$SLEEPS" == "30 60" ]]'
assert_true 'each retry names the answer and the attempt' '[[ "$STDOUT" == *"HTTP 521"*"attempt 1 of 5"* ]]'
assert_true 'the upload that lands is reported' '[[ "$STDOUT" == *"Uploaded BOM to Dependency-Track"* ]]'
assert_true 'the retried call still sends the key on stdin' '[[ "$CURL_STDIN" == *"X-Api-Key: fixture-token-placeholder"* ]]'
assert_true 'and never on argv' '[[ "$ARGV" != *"fixture-token-placeholder"* ]]'

STUB_STATUSES='000 502 503 504' run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main
assert_true 'no response, 502, 503 and 504 are retried too' '[[ $CALLS -eq 5 && $RC -eq 0 ]]'

STUB_STATUSES='408 429' run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main
assert_true '408 and 429 ask for a retry and get one' '[[ $CALLS -eq 3 && $RC -eq 0 ]]'

for status in 400 401 403 404 413; do
  STUB_STATUSES="$status" run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main
  assert_true "HTTP $status fails at once, without a retry" \
    '[[ $CALLS -eq 1 && $RC -ne 0 && -z "$SLEEPS" ]]'
done
assert_true 'and the refusal shows the answer and its body' \
  '[[ "$STDOUT" == *"rejected the BOM upload (HTTP 413)"* && "$STDOUT" == *"| error code: 413"* ]]'

STUB_STATUSES='521 521 521 521 521 521' run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main
assert_true 'a server still away after five attempts fails the job' '[[ $CALLS -eq 5 && $RC -ne 0 ]]'
assert_true 'after waiting five minutes in all (30+60+90+120s)' '[[ "$SLEEPS" == "30 60 90 120" ]]'
assert_true 'naming the attempts and the last answer' '[[ "$STDOUT" == *"HTTP 521 on all 5 attempts"* ]]'
assert_true 'with the last response body' '[[ "$STDOUT" == *"| error code: 521"* ]]'

STUB_STATUSES='503 503 503' run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main \
  DEPENDENCY_TRACK_ATTEMPTS=2 DEPENDENCY_TRACK_RETRY_DELAY=7
assert_true 'DEPENDENCY_TRACK_ATTEMPTS bounds the calls' '[[ $CALLS -eq 2 && $RC -ne 0 ]]'
assert_true 'DEPENDENCY_TRACK_RETRY_DELAY sets the wait' '[[ "$SLEEPS" == "7" ]]'

STUB_STATUSES='503 200' run_against_stub "$BOM_OK" CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main \
  DEPENDENCY_TRACK_ATTEMPTS=many DEPENDENCY_TRACK_RETRY_DELAY=soon
assert_true 'a non-integer knob warns' \
  '[[ "$STDOUT" == *"DEPENDENCY_TRACK_ATTEMPTS="*"using 5"* && "$STDOUT" == *"DEPENDENCY_TRACK_RETRY_DELAY="*"using 30"* ]]'
assert_true 'and falls back to the default instead of giving up' '[[ $CALLS -eq 2 && $RC -eq 0 && "$SLEEPS" == "30" ]]'

echo '============================================================'
echo 'Test 12: one project per module, under the repository'"'"'s project'
echo '============================================================'
# A repository with no Go module at its root and several below it gets one BOM
# per module (KI-08). Each is uploaded as the project its module path names, under
# a project for the repository, which has to exist first: a child naming a parent
# that does not is answered 404 even with autoCreate.
module_bom() {
  printf '{"bomFormat":"CycloneDX","specVersion":"1.6","metadata":{"component":{"type":"application","name":"%s","version":"%s"}},"components":[]}' "$1" "$2"
}
# call_args <n>: the argv of the n-th call, one argument per line.
call_args() {
  local call_number="$1"
  printf '%s\n' "$ARGV_ALL" | awk -v n="$call_number" '/^=== end of call$/ { call++; next } call == n - 1 { print }'
}
# field_of <n> <field>: the value the n-th call sent for a form field, or nothing.
field_of() {
  local call_number="$1" field_name="$2"
  call_args "$call_number" | sed -n "s|^$field_name=||p" | head -n 1
}
MODULE_BOMS=(
  ['api']="$(module_bom 'example.test/api' 'v1.2.3')"
  ['lib/tools']="$(module_bom 'example.test/lib/tools' 'v1.2.3')"
)
run_against_stub NO_BOM BUILD_SOURCEBRANCH=refs/tags/v1.2.3 BUILD_REPOSITORY_NAME=tenant-template
assert_true 'the upload succeeds' '[[ $RC -eq 0 ]]'
assert_true 'three uploads: the repository, then each module' '[[ $CALLS -eq 3 ]]'
assert_true 'the repository'"'"'s project comes first, named after the repository' \
  '[[ "$(field_of 1 projectName)" == "tenant-template" ]]'
assert_true 'it is versionless and never claims isLatest' \
  '[[ -z "$(field_of 1 projectVersion)" && "$(field_of 1 isLatest)" == "false" && -z "$(field_of 1 parentName)" ]]'
assert_true 'its BOM holds no component and names the repository' \
  '[[ "$(jq -r ".metadata.component.name" "$PROJECT_DIR/bom-1.json")" == "tenant-template" && "$(jq ".components // [] | length" "$PROJECT_DIR/bom-1.json")" -eq 0 ]]'
assert_true 'each module is named after its module path, normalised as any name is' \
  '[[ "$(field_of 2 projectName)" == "example.test-api" && "$(field_of 3 projectName)" == "example.test-lib-tools" ]]'
assert_true 'each keeps its version and the tag build'"'"'s isLatest' \
  '[[ "$(field_of 2 projectVersion)" == "v1.2.3" && "$(field_of 2 isLatest)" == "true" && "$(field_of 3 isLatest)" == "true" ]]'
assert_true 'each is created under the repository'"'"'s project' \
  '[[ "$(field_of 2 parentName)" == "tenant-template" && "$(field_of 3 parentName)" == "tenant-template" ]]'
assert_true 'the log says how many modules went under which project' \
  '[[ "$STDOUT" == *"Uploading 2 module BOM(s) under the repository'"'"'s project tenant-template."* ]]'

run_against_stub NO_BOM BUILD_SOURCEBRANCH=refs/heads/main BUILD_REASON=PullRequest BUILD_REPOSITORY_NAME=tenant-template
assert_true 'a pull request uploads none of them' '[[ $RC -eq 0 && $CALLS -eq 0 ]]'

run_against_stub NO_BOM CI_COMMIT_BRANCH=main CI_DEFAULT_BRANCH=main CI_PROJECT_NAME=tenant-template
assert_true 'GitLab CI names the repository from CI_PROJECT_NAME' '[[ "$(field_of 1 projectName)" == "tenant-template" ]]'
run_against_stub NO_BOM GITHUB_REF=refs/tags/v1.2.3 GITHUB_REPOSITORY=owner/tenant-template
assert_true 'GitHub Actions names it from GITHUB_REPOSITORY, without the owner' '[[ "$(field_of 1 projectName)" == "tenant-template" ]]'

run_against_stub NO_BOM CI_COMMIT_TAG=v1.2.3 CI_PROJECT_NAME=tenant-template \
  DEPENDENCY_TRACK_PROJECT_NAME=my/repo DEPENDENCY_TRACK_PARENT_NAME=backend DEPENDENCY_TRACK_PROJECT_VERSION=2.0.0
assert_true 'DEPENDENCY_TRACK_PROJECT_NAME names the repository'"'"'s project, normalised' \
  '[[ "$(field_of 1 projectName)" == "my-repo" && "$(field_of 2 parentName)" == "my-repo" ]]'
assert_true 'DEPENDENCY_TRACK_PARENT_NAME is where the repository'"'"'s project is created' \
  '[[ "$(field_of 1 parentName)" == "backend" ]]'
assert_true 'DEPENDENCY_TRACK_PROJECT_VERSION is every module'"'"'s version' \
  '[[ "$(field_of 2 projectVersion)" == "2.0.0" && "$(field_of 3 projectVersion)" == "2.0.0" ]]'

STUB_STATUSES='400 200 200' STUB_BODY='BOM cannot be uploaded to a collection project.' \
  run_against_stub NO_BOM CI_COMMIT_TAG=v1.2.3 CI_PROJECT_NAME=tenant-template
assert_true 'a repository project turned into a collection project still gets its modules' \
  '[[ $RC -eq 0 && $CALLS -eq 3 && "$STDOUT" == *"keeps tenant-template as a collection project"* ]]'

STUB_STATUSES='401' run_against_stub NO_BOM CI_COMMIT_TAG=v1.2.3 CI_PROJECT_NAME=tenant-template
assert_true 'when the repository'"'"'s project cannot be created, no module is sent' \
  '[[ $RC -ne 0 && $CALLS -eq 1 && "$STDOUT" == *"could not be created, so no module was uploaded"* ]]'

STUB_STATUSES='200 400 200' run_against_stub NO_BOM CI_COMMIT_TAG=v1.2.3 CI_PROJECT_NAME=tenant-template
assert_true 'a refused module does not stop the others, and fails the job naming it' \
  '[[ $RC -ne 0 && $CALLS -eq 3 && "$STDOUT" == *"did not take the BOM of: example.test-api"* ]]'

MODULE_BOMS=(
  ['api']="$(module_bom 'example.test/api' 'v1.2.3')"
  ['copy']="$(module_bom 'example.test/api' 'v1.2.3')"
)
run_against_stub NO_BOM CI_COMMIT_TAG=v1.2.3 CI_PROJECT_NAME=tenant-template
assert_true 'two modules declaring one module path fail before any upload' \
  '[[ $RC -ne 0 && $CALLS -eq 0 && "$STDOUT" == *"two modules both declare"* ]]'

MODULE_BOMS=(
  ['api']="$(module_bom 'example.test/api' 'v1.2.3')"
  ['nameless']='{"bomFormat":"CycloneDX","specVersion":"1.6","metadata":{},"components":[]}'
)
run_against_stub NO_BOM CI_COMMIT_TAG=v1.2.3 CI_PROJECT_NAME=tenant-template
assert_true 'a module BOM without a name fails before any upload' \
  '[[ $RC -ne 0 && $CALLS -eq 0 && "$STDOUT" == *"has no .metadata.component.name"* ]]'

MODULE_BOMS=(['api']="$(module_bom 'example.test/api' 'v1.2.3')")
run_against_stub "$BOM_OK" CI_COMMIT_TAG=v1.2.3 CI_PROJECT_NAME=tenant-template
assert_true 'a root bom.json wins over module BOMs left beside it' '[[ $RC -eq 0 && $CALLS -eq 1 && "$ARGV" == *"projectName=my-app"* ]]'
MODULE_BOMS=()

echo
echo '============================================================'
echo "Passed: $TESTS_PASSED  Failed: $TESTS_FAILED"
echo '============================================================'
[[ $TESTS_FAILED -eq 0 ]]
