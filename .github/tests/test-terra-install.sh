#!/usr/bin/env bash
# Validation for the terra CLI installer (`global/scripts/languages/terraform/terra/install.sh`).
#
# Asserts:
#   1. the pin check reads `terra version` from STDERR, where terra writes it, so a machine that
#      already has the pinned terra downloads nothing. It read stdout, never saw a version, and
#      reinstalled terra in every job;
#   2. a stale terra is replaced by the verified download, and no scratch directory is left;
#   3. installs that start together against ONE `$HOME` all succeed and leave a runnable terra.
#      That is how a self-hosted Azure DevOps machine runs its agents, and a pipeline's parallel
#      jobs reach the install together. Staged at shared, fixed paths, one job moved a file
#      another job was still writing, and running terra failed with `Text file busy`;
#   4. a download that fails verification leaves the installed terra as it was;
#   5. the Azure DevOps step stops at a failed install, as GitHub (`shell: bash`) and GitLab
#      (one command per line) already do. It ran without `-e`, so a failed install fell through
#      to `terra install` and `terra version`, and the step passed when the last line did;
#   6. every GitHub step that runs `terra install` passes it the job's token as `GITHUB_TOKEN`, on
#      the step alone. terra looks up Terragrunt's newest release on api.github.com, and GitHub
#      answers an anonymous lookup from an address that has spent its rate limit with no
#      `tag_name`: terra 1.18.16 stopped there with "No version match found". A terra carrying
#      rios0rios0/terra#358 sends the token to that API.
#   7. `install-dependencies.sh` runs `terra install` once and downloads nothing when it succeeds,
#      so a run whose lookup answers is what it was;
#   8. when `terra install` fails, as it does on a fresh runner with no token once GitHub rate-limits
#      the lookup, the pinned Terragrunt is downloaded, verified and put where terra keeps it, and
#      the second `terra install` passes;
#   9. a pinned Terragrunt that fails verification is not installed and does not fail the step on
#      its own: `terra install` runs a second time and its exit status is the step's;
#  10. the Azure DevOps and GitLab templates run `install-dependencies.sh`, not a bare `terra install`.
#
# Runs OFFLINE. curl is a stub that serves release tarballs built here, and the "terra" inside
# them is a shell script that answers `version` as the real binary does: logrus lines on stderr.
# Test 6 reads the workflows with mikefarah/yq: the one on PATH, as on GitHub's hosted runners,
# or else the pinned release, which `resolve-yq.sh` downloads and verifies.

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
INSTALLER="$SCRIPTS_DIR/global/scripts/languages/terraform/terra/install.sh"
DEPENDENCIES="$SCRIPTS_DIR/global/scripts/languages/terraform/terra/install-dependencies.sh"
AZURE_STEP="$SCRIPTS_DIR/azure-devops/terra/abstracts/terra.yaml"
GITLAB_STEP="$SCRIPTS_DIR/gitlab/terra/abstracts/terra.yaml"

GREEN='\033[0;32m'
RED='\033[0;31m'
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

WORK="$(mktemp -d)" || exit 1
trap 'rm -rf "$WORK"' EXIT

# --- Stubs -----------------------------------------------------------------------------------
# curl writes the tarball it is pointed at to the `-o` destination and logs one line per call.
STUBS="$WORK/stubs"
mkdir -p "$STUBS" || exit 1
cat > "$STUBS/curl" <<'STUB'
#!/usr/bin/env sh
destination=''
previous=''
for argument in "$@"; do
  [ "$previous" = "-o" ] && destination="$argument"
  previous="$argument"
done
printf 'download\n' >> "$TERRA_STUB_CURL_LOG"
cat "$TERRA_STUB_TARBALL" > "$destination"
STUB
chmod +x "$STUBS/curl"

# release <version>: builds `$WORK/release-<version>/terra` and its tarball. The script is padded
# to 8 MiB, about the size of the real binary, because the race lives in the time `tar` spends
# writing it; a few bytes would be written before another job could get in the way.
release() {
  local dir="$WORK/release-$1"
  mkdir -p "$dir" || return 1
  {
    printf '#!/bin/sh\n'
    printf 'if [ "$1" = version ]; then\n'
    printf '  printf "\\033[36mINFO\\033[0m[0000] Terra version: %s                                \\n" >&2\n' "$1"
    printf '  printf "\\033[36mINFO\\033[0m[0000] Terraform version: 1.16.6                          \\n" >&2\n'
    printf '  printf "\\033[36mINFO\\033[0m[0000] Terragrunt version: 1.1.6                          \\n" >&2\n'
    printf 'fi\n'
    printf 'exit 0\n'
    head -c 8388608 /dev/zero | tr '\0' '#'
    printf '\n'
  } > "$dir/terra"
  chmod 755 "$dir/terra"
  tar -czf "$dir/terra.tar.gz" -C "$dir" terra
}
release 1.0.0 || exit 1
release 9.9.9 || exit 1
NEW_SHA256="$(sha256sum "$WORK/release-9.9.9/terra.tar.gz" | awk '{print $1}')"

# home <name> <version>: a fresh `$HOME` with that version of terra already installed.
home() {
  local home_name="$1" version="$2"
  local dir="$WORK/$home_name"
  mkdir -p "$dir/.local/bin" || return 1
  cp "$WORK/release-$version/terra" "$dir/.local/bin/terra" || return 1
  : > "$dir/curl.log"
}

# run_installer <home> <log> [<sha256>]: one run of the installer, asked for 9.9.9, in a clean
# environment: no terra of the host's on PATH, and the release built above verified through
# `TERRA_SHA256_OVERRIDE`, which is how a version other than the committed pin stays verified.
run_installer() {
  local install_home="$1" log_file="$2" sha256="${3:-}"
  env -i HOME="$install_home" PATH="$STUBS:/usr/bin:/bin" SCRIPTS_DIR="$SCRIPTS_DIR" \
    TERRA_VERSION='9.9.9' TERRA_SHA256_OVERRIDE="${sha256:-$NEW_SHA256}" \
    TERRA_STUB_TARBALL="$WORK/release-9.9.9/terra.tar.gz" TERRA_STUB_CURL_LOG="$install_home/curl.log" \
    "$INSTALLER" > "$log_file" 2>&1
}

# version_in <home>: the version the terra installed there reports, read the way terra writes it.
version_in() {
  local install_home="$1"
  "$install_home/.local/bin/terra" version 2>&1 | awk '/Terra version:/{print $NF; exit}'
}

downloads() { local install_home="$1"; wc -l < "$install_home/curl.log" | tr -d ' '; }
leftovers() { local install_home="$1"; find "$install_home/.local/bin" -mindepth 1 -name '.terra*'; }

echo "=== terra installer ==="
echo ""

echo "Test 1: a terra already at the pinned version is kept"
home pinned 9.9.9 || exit 1
run_installer "$WORK/pinned" "$WORK/pinned.log"
PINNED_EXIT=$?
assert_true "the installer exits 0" "[ $PINNED_EXIT -eq 0 ]"
assert_true "it reports terra as already installed" "grep -q 'terra 9.9.9 is already installed' '$WORK/pinned.log'"
assert_true "nothing is downloaded" "[ \"\$(downloads '$WORK/pinned')\" = 0 ]"
echo ""

echo "Test 2: a stale terra is replaced"
home stale 1.0.0 || exit 1
run_installer "$WORK/stale" "$WORK/stale.log"
STALE_EXIT=$?
assert_true "the installer exits 0" "[ $STALE_EXIT -eq 0 ]"
assert_true "terra 9.9.9 is what runs afterwards" "[ \"\$(version_in '$WORK/stale')\" = 9.9.9 ]"
assert_true "the release is downloaded once" "[ \"\$(downloads '$WORK/stale')\" = 1 ]"
assert_true "no scratch directory is left beside it" "[ -z \"\$(leftovers '$WORK/stale')\" ]"
echo ""

echo "Test 3: installs that start together on one HOME all succeed"
home shared 1.0.0 || exit 1
PIDS=()
for job in 1 2 3 4 5 6 7 8; do
  run_installer "$WORK/shared" "$WORK/shared-$job.log" &
  PIDS+=("$!")
done
FAILED_JOBS=0
for pid in "${PIDS[@]}"; do
  wait "$pid" || FAILED_JOBS=$((FAILED_JOBS + 1))
done
assert_true "all 8 installers exit 0" "[ $FAILED_JOBS -eq 0 ]"
assert_true "none of them hit 'Text file busy'" "! grep -qi 'text file busy' '$WORK'/shared-*.log"
assert_true "none of them lost its file to another job" "! grep -qE 'cannot (stat|access)|No such file' '$WORK'/shared-*.log"
assert_true "none of them reported an error" "! grep -q 'ERROR' '$WORK'/shared-*.log"
assert_true "terra 9.9.9 is what runs afterwards" "[ \"\$(version_in '$WORK/shared')\" = 9.9.9 ]"
assert_true "no scratch directory is left beside it" "[ -z \"\$(leftovers '$WORK/shared')\" ]"
echo ""

echo "Test 4: a download that fails verification changes nothing"
home tampered 1.0.0 || exit 1
run_installer "$WORK/tampered" "$WORK/tampered.log" "$(printf '%064d' 0)"
TAMPERED_EXIT=$?
assert_true "the installer fails" "[ $TAMPERED_EXIT -ne 0 ]"
assert_true "it names the checksum mismatch" "grep -q 'checksum mismatch' '$WORK/tampered.log'"
assert_true "the installed terra is still 1.0.0" "[ \"\$(version_in '$WORK/tampered')\" = 1.0.0 ]"
assert_true "no scratch directory is left beside it" "[ -z \"\$(leftovers '$WORK/tampered')\" ]"
echo ""

echo "Test 5: the Azure DevOps step stops at a failed install"
assert_true "its script starts with 'set -e'" \
  "grep -A1 -E '^[[:space:]]+- script: [|]\$' '$AZURE_STEP' | grep -qE '^[[:space:]]+set -e\$'"
echo ""

echo "Test 6: every GitHub step that runs \`terra install\` hands it the job's token"
# On the step itself: set on the job or the workflow, the token would reach every later step too,
# the consumer's own Terraform included. Every GitHub workflow and composite action that names
# `terra install` is read with mikefarah/yq, and yq decides which of its steps run it.
EXPECTED_TOKEN='${{ github.token }}'
INSTALL_STEP='select((.run // "") | test("(?m)^\\s*terra install(\\s|$)"))'
YQ="$(
  # shellcheck source=/dev/null
  . "$SCRIPTS_DIR/global/scripts/shared/pinned-versions.sh"
  # shellcheck source=/dev/null
  . "$SCRIPTS_DIR/global/scripts/shared/verify-download.sh"
  # shellcheck source=/dev/null
  . "$SCRIPTS_DIR/global/scripts/shared/resolve-yq.sh"
  resolve_yq "$WORK/yq" >&2 && printf '%s' "$YQ"
)"

# leaked_tokens <file>: how many places above a step set GITHUB_TOKEN -- the workflow, or a job
# with a step that runs `terra install`.
leaked_tokens() {
  local workflow_file="$1"
  "$YQ" eval "(.env.GITHUB_TOKEN // \"\"),
    (.jobs[] | select([.steps[] | $INSTALL_STEP] | length > 0) | .env.GITHUB_TOKEN // \"\")" "$workflow_file" | grep -c .
}

assert_true "mikefarah/yq resolves, so the workflows can be read" "[ -n \"\$YQ\" ]"
INSTALL_STEPS=0
if [[ -n "$YQ" ]]; then
  printf '%s\n' 'env:' '  GITHUB_TOKEN: x' 'jobs:' '  install:' '    env:' '      GITHUB_TOKEN: x' \
    '    steps:' '      - run: terra install' > "$WORK/leaky.yaml"
  assert_true "a token on the workflow and on the installing job is counted twice (canary)" \
    "[ \"\$(leaked_tokens '$WORK/leaky.yaml')\" = 2 ]"

  # Only a file that names `terra install` at all is parsed; yq then decides which steps run it.
  while IFS= read -r file; do
    relative="${file#"$SCRIPTS_DIR"/}"
    if ! steps="$("$YQ" eval "(.jobs[].steps[], .runs.steps[]) | $INSTALL_STEP |
      [(parent | parent | key), (.name // \"<unnamed>\"), (.env.GITHUB_TOKEN // \"<unset>\")] | @tsv" "$file")"; then
      assert_true "$relative is readable YAML" "false"
      continue
    fi
    [[ -n "$steps" ]] || continue
    while IFS=$'\t' read -r job step token; do
      INSTALL_STEPS=$((INSTALL_STEPS + 1))
      # Compared here, not in the condition: `eval` would read the expression as a substitution.
      passes=false
      [[ "$token" = "$EXPECTED_TOKEN" ]] && passes=true
      assert_true "$relative: '$step' in $job passes the job's token as GITHUB_TOKEN" "$passes"
    done <<< "$steps"
    assert_true "$relative: the token is set on those steps alone, not on their job or the workflow" \
      "[ \"\$(leaked_tokens '$file')\" = 0 ]"
  done < <(grep -rl --include='*.yaml' --include='*.yml' 'terra install' \
    "$SCRIPTS_DIR/.github/workflows" "$SCRIPTS_DIR/github" | sort)
fi
assert_true "the GitHub workflows and actions run \`terra install\` in at least one step" \
  "[ $INSTALL_STEPS -gt 0 ]"
echo ""

# --- install-dependencies.sh ----------------------------------------------------------------
# A terra stub whose `install` fails, as terra does on a rate-limited lookup with no Terragrunt
# installed, unless `TG_STUB_LOOKUP=ok` or a Terragrunt already runs; and a curl stub that logs the
# URL it is asked for and serves a stand-in Terragrunt.
TG_STUBS="$WORK/tg-stubs"
mkdir -p "$TG_STUBS" || exit 1
cat > "$TG_STUBS/terra" <<'STUB'
#!/usr/bin/env sh
[ "$1" = install ] || exit 0
printf 'install\n' >> "$TG_STUB_TERRA_LOG"
if [ "$TG_STUB_LOOKUP" = ok ] || terragrunt -v > /dev/null 2>&1; then
  exit 0
fi
echo 'FATA Could not find the latest Terragrunt version to install: HTTP 403' >&2
exit 1
STUB
cat > "$TG_STUBS/curl" <<'STUB'
#!/usr/bin/env sh
destination=''
previous=''
for argument in "$@"; do
  [ "$previous" = "-o" ] && destination="$argument"
  case "$argument" in https://*) printf '%s\n' "$argument" >> "$TG_STUB_CURL_LOG" ;; esac
  previous="$argument"
done
cat "$TG_STUB_BINARY" > "$destination"
STUB
chmod +x "$TG_STUBS/terra" "$TG_STUBS/curl"
printf '#!/bin/sh\necho "terragrunt version v0.0.0-stub"\n' > "$WORK/terragrunt-stub"
TG_STUB_SHA256="$(sha256sum "$WORK/terragrunt-stub" | awk '{print $1}')"
PINNED_TERRAGRUNT="$(
  # shellcheck source=/dev/null
  . "$SCRIPTS_DIR/global/scripts/shared/pinned-versions.sh" && printf '%s' "$TERRAGRUNT_PINNED_VERSION"
)"

# run_dependencies <home> <log> <lookup> [<sha256 override>]: one run in a clean environment.
run_dependencies() {
  local install_home="$1" log_file="$2" lookup="$3" sha256="${4:-}"
  mkdir -p "$install_home" || return 1
  : > "$install_home/terra.log"
  : > "$install_home/curl.log"
  env -i HOME="$install_home" PATH="$TG_STUBS:/usr/bin:/bin" SCRIPTS_DIR="$SCRIPTS_DIR" \
    TG_STUB_LOOKUP="$lookup" TG_STUB_BINARY="$WORK/terragrunt-stub" \
    TG_STUB_TERRA_LOG="$install_home/terra.log" TG_STUB_CURL_LOG="$install_home/curl.log" \
    ${sha256:+TERRAGRUNT_SHA256_OVERRIDE="$sha256"} \
    "$DEPENDENCIES" > "$log_file" 2>&1
}
installs() { local install_home="$1"; wc -l < "$install_home/terra.log" | tr -d ' '; }

echo "Test 7: a \`terra install\` that succeeds is all that runs"
run_dependencies "$WORK/tg-ok" "$WORK/tg-ok.log" ok
TG_OK_EXIT=$?
assert_true "the script exits 0" "[ $TG_OK_EXIT -eq 0 ]"
assert_true "\`terra install\` runs once" "[ \"\$(installs '$WORK/tg-ok')\" = 1 ]"
assert_true "nothing is downloaded" "[ \"\$(downloads '$WORK/tg-ok')\" = 0 ]"
assert_true "no Terragrunt is installed" "[ ! -e '$WORK/tg-ok/.local/bin/terragrunt' ]"
echo ""

echo "Test 8: a failed \`terra install\` gets the pinned Terragrunt and passes the second time"
run_dependencies "$WORK/tg-fallback" "$WORK/tg-fallback.log" limited "$TG_STUB_SHA256"
TG_FALLBACK_EXIT=$?
assert_true "the script exits 0" "[ $TG_FALLBACK_EXIT -eq 0 ]"
assert_true "\`terra install\` runs twice" "[ \"\$(installs '$WORK/tg-fallback')\" = 2 ]"
assert_true "the pinned release's asset is downloaded, from the download URL, once" \
  "[ \"\$(cat '$WORK/tg-fallback/curl.log')\" = 'https://github.com/gruntwork-io/terragrunt/releases/download/v$PINNED_TERRAGRUNT/terragrunt_linux_amd64' ] || [ \"\$(uname -m)\" != x86_64 ]"
assert_true "nothing asks the GitHub API" "! grep -q 'api.github.com' '$WORK/tg-fallback/curl.log'"
assert_true "Terragrunt runs from \$HOME/.local/bin, where terra installs it" \
  "'$WORK/tg-fallback/.local/bin/terragrunt' -v | grep -q 'v0.0.0-stub'"
assert_true "no scratch directory is left beside it" \
  "[ -z \"\$(find '$WORK/tg-fallback/.local/bin' -mindepth 1 -name '.terragrunt*')\" ]"
echo ""

echo "Test 9: a pinned Terragrunt that fails verification leaves the step to \`terra install\`"
# No override: the committed digest of the pin, which the stand-in does not match.
run_dependencies "$WORK/tg-tampered" "$WORK/tg-tampered.log" limited
TG_TAMPERED_EXIT=$?
assert_true "the exit status is the second \`terra install\`'s" "[ $TG_TAMPERED_EXIT -eq 1 ]"
assert_true "\`terra install\` still runs twice" "[ \"\$(installs '$WORK/tg-tampered')\" = 2 ]"
assert_true "it names the checksum mismatch" "grep -q 'checksum mismatch' '$WORK/tg-tampered.log'"
assert_true "it warns that the fallback failed" \
  "grep -q 'could not install the pinned Terragrunt' '$WORK/tg-tampered.log'"
assert_true "no Terragrunt is installed" "[ ! -e '$WORK/tg-tampered/.local/bin/terragrunt' ]"
assert_true "no scratch directory is left" \
  "[ -z \"\$(find '$WORK/tg-tampered/.local/bin' -mindepth 1 -name '.terragrunt*')\" ]"
echo ""

echo "Test 10: the Azure DevOps and GitLab templates run install-dependencies.sh"
for template in "$AZURE_STEP" "$GITLAB_STEP"; do
  relative="${template#"$SCRIPTS_DIR"/}"
  assert_true "$relative runs install-dependencies.sh" \
    "grep -qE '^[[:space:]]+(- )?\"?[^ ]*/terraform/terra/install-dependencies\\.sh\"?\$' '$template'"
  assert_true "$relative runs no bare \`terra install\`" \
    "! grep -qE '^[[:space:]]+(- )?terra install' '$template'"
done
echo ""

echo "=== Summary ==="
echo "Passed: $TESTS_PASSED"
echo "Failed: $TESTS_FAILED"
[[ "$TESTS_FAILED" -eq 0 ]]
