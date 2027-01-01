#!/usr/bin/env bash
# Test script for the changelog validation logic of the three basic-checks templates
# and of global/scripts/shared/changelog-check.sh.
#
# Exercises chlog-based (fragment), chlog release/bump (CHANGELOG.md updated),
# automation-branch (autoupdate's dedupe: a new entry OR one already pending on
# the target branch), documentation-refresh (branch name AND content), and legacy
# (direct CHANGELOG.md edit) changelog validation by creating temporary git repos
# that simulate PR diffs.
#
# EVERY fixture is run against the three templates' real scripts, extracted from their
# YAML below, and against the real `global/scripts/shared/changelog-check.sh`.
# Running all of them is the point. The rule is implemented four
# times -- once per platform template, plus the standalone script -- because the
# `quality:basic-checks` job runs in a minimal image with only the consumer's
# repository on disk and cannot reach the scripts repo (see the comment at the
# top of `changelog-check.sh`). Four implementations of one rule drift silently:
# the script was left non-chlog-aware for the whole life of the templates' chlog
# support, and it therefore FAILED a legitimate fragment-only branch while the
# three templates passed it. Asserting the same expectation against all four here is
# what makes that divergence loud instead of invisible.
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

TESTS_PASSED=0
TESTS_FAILED=0

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# Scratch space for the fixture repositories, from `mktemp -d` so it lands wherever TMPDIR points.
# It used to be a hardcoded `/tmp/basic-checks-test-<name>`, which assumes both that `/tmp` exists
# and that this user may write to it. On Termux/Android neither holds -- `/tmp` is owned by another
# user and mode 771 -- so every fixture failed to be created, and the consequences are in
# `setup_repo` below. The old cleanup was `rm -rf /tmp/basic-checks-test-*`, an unquoted glob over
# a directory shared with every other process on the host; this removes only what this run made.
TEST_TMPDIR="$(mktemp -d)" || { echo "could not create a scratch directory; is TMPDIR writable?" >&2; exit 1; }
trap 'rm -rf "$TEST_TMPDIR"' EXIT

# The changelog half of each template's script, as the template holds it. On Azure DevOps and GitLab
# one script does the rebase check first, which has suites of its own, so it is cut at its heading.
. "$REPO_ROOT/global/scripts/shared/pinned-versions.sh"
. "$REPO_ROOT/global/scripts/shared/verify-download.sh"
. "$REPO_ROOT/global/scripts/shared/resolve-yq.sh"
YQ=""
resolve_yq "$TEST_TMPDIR/yqbin" || { echo "could not resolve mikefarah/yq, so no case can run" >&2; exit 1; }

# extract_step <platform> <template> <yq selector of the script>
extract_step() {
  local name="$1" template="$2" query="$3"
  "$YQ" eval "$query" "$REPO_ROOT/$template" | sed -n '/=== Changelog Check ===/,$p;/^echo "Checking changelog modifications/,$p' \
    > "$TEST_TMPDIR/$name.sh"
  grep -q 'AUTOUPDATE_PREFIX=' "$TEST_TMPDIR/$name.sh" \
    || { echo "could not extract the changelog check from $template" >&2; exit 1; }
}
extract_step github 'github/global/stages/10-code-check/basic-checks/action.yaml' \
  '.runs.steps[] | select(.name == "Check changelog entries") | .run'
extract_step azure-devops 'azure-devops/global/stages/10-code-check/basic-checks.yaml' \
  '.jobs[] | select(.job == "quality_basic_checks") | .steps[] | select(.displayName == "Run basic checks") | .script'
extract_step gitlab 'gitlab/global/stages/10-code-check/basic-checks.yaml' \
  '."quality:basic-checks".script[0]'

# run_template <platform>: runs that platform's changelog check in the current fixture, in the shell
# its runner uses.
run_template() {
  local name="$1"
  local shell=(bash --noprofile --norc)
  case "$name" in
    github) shell+=(-eo pipefail) ;;
    gitlab) shell=(sh -e) ;;
    *) ;;
  esac
  SOURCE_BRANCH="$(git rev-parse --abbrev-ref HEAD)" TARGET_BRANCH=main "${shell[@]}" "$TEST_TMPDIR/$name.sh"
}

# Helper: create a bare "origin" repo and a working clone with a main branch
# containing a base CHANGELOG.md. Returns the working repo path.
setup_repo() {
  local test_name="$1"
  local bare_dir="$TEST_TMPDIR/${test_name}-bare"
  local work_dir="$TEST_TMPDIR/${test_name}"

  rm -rf "$bare_dir" "$work_dir"

  # Every step is checked, and the `cd` most of all. This function runs inside a command
  # substitution, so a failure here is a failure in a SUBSHELL that inherits the caller's working
  # directory -- the repository under test. Unguarded, a `/tmp` this user could not write to left
  # the subshell sitting in that repository while the `git init`, `git config` and `git commit`
  # calls below ran against it: on 2026-09-08 this suite committed into `rios0rios0/pipelines`
  # itself, truncating `CHANGELOG.md` to a stub and rewriting the clone's `user.name` to `test`.
  # `mktemp -d` above removes the cause; these guards make any future variant of it stop here,
  # loudly, rather than somewhere destructive.
  git init --bare -b main "$bare_dir" >/dev/null 2>&1 \
    || { echo "setup_repo: could not create the bare fixture at $bare_dir" >&2; return 1; }
  git clone "$bare_dir" "$work_dir" >/dev/null 2>&1 \
    || { echo "setup_repo: could not clone the fixture into $work_dir" >&2; return 1; }
  cd "$work_dir" \
    || { echo "setup_repo: could not enter $work_dir" >&2; return 1; }
  git config user.name "test" >/dev/null 2>&1
  git config user.email "test@test" >/dev/null 2>&1
  # Throwaway repos must not inherit the developer's signing config. A machine with
  # `commit.gpgsign = true` globally -- and a signer that needs an unlocked agent -- fails every
  # commit below with `failed to write commit object`, which surfaces as `Error 128` from make and
  # reads like a bug in the fixture rather than like the local environment. Nothing here is
  # published, so a signature would prove nothing about anything.
  git config commit.gpgsign false >/dev/null 2>&1
  git config tag.gpgsign false >/dev/null 2>&1
  git checkout -b main >/dev/null 2>&1

  cat > CHANGELOG.md << 'CHANGELOG'
# Changelog

## [Unreleased]

## [1.0.0] - 2026-01-01

### Added

- initial release
CHANGELOG

  git add CHANGELOG.md
  git commit -m "initial commit" >/dev/null 2>&1
  git push origin main >/dev/null 2>&1

  echo "$work_dir"
}

# assert_pass / assert_fail <description>: the verdict of all three templates.
assert_pass() { local description="$1"; assert_templates pass "$description"; }
assert_fail() { local description="$1"; assert_templates fail "$description"; }
assert_templates() {
  local expected="$1" platform verdict
  for platform in github azure-devops gitlab; do
    verdict=fail
    if run_template "$platform" >/dev/null 2>&1; then verdict=pass; fi
    if [[ "$verdict" == "$expected" ]]; then
      echo -e "${GREEN}PASS${NC} $platform: $2"
      TESTS_PASSED=$((TESTS_PASSED + 1))
    else
      echo -e "${RED}FAIL${NC} $platform: $2 (expected $expected, got $verdict)"
      TESTS_FAILED=$((TESTS_FAILED + 1))
    fi
  done
}

# The real shared script, run from the fixture's working tree exactly as a
# consumer would run it. The source branch is passed explicitly so the bump-branch
# flip is exercised through the documented argument rather than through whatever
# the fixture happens to have checked out.
REAL_SCRIPT="$REPO_ROOT/global/scripts/shared/changelog-check.sh"

assert_script_pass() {
  local description="$1"
  local source_branch
  source_branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo '')"
  if sh "$REAL_SCRIPT" main "$source_branch" >/dev/null 2>&1; then
    echo -e "${GREEN}PASS${NC} changelog-check.sh: $description"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo -e "${RED}FAIL${NC} changelog-check.sh: $description (expected pass, got fail)"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

# `assert_script_fail <description> <expected-message>` -- the second argument is
# NOT optional decoration. A script that rejects everything satisfies a bare
# "expected fail" on every negative fixture, which is precisely how the
# non-chlog-aware version of this script scored 9 of these 10 assertions while
# being wrong: it refused a legitimate fragment-only branch AND refused the
# invalid ones, for the same reason, and only the positive fixture noticed.
# Requiring the message pins WHICH branch of the check refused, so a negative
# assertion cannot be satisfied by the wrong code path.
# `assert_script_terminal <description> <unexpected-message>` -- passes only if the
# script exits 0 AND never printed <unexpected-message>. Exit status alone cannot
# see a `case` arm that falls through into a later block, because the later block
# reaches the same verdict for a different reason; the arm is then dead for the
# verdict and a future edit to the later block silently changes the answer. This
# is what the plain pass assertion above could not distinguish.
assert_script_terminal() {
  local description="$1"
  local unexpected="$2"
  local source_branch output
  source_branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo '')"
  if output="$(sh "$REAL_SCRIPT" main "$source_branch" 2>&1)" \
    && ! grep -qF -- "$unexpected" <<< "$output"; then
    echo -e "${GREEN}PASS${NC} changelog-check.sh: $description"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo -e "${RED}FAIL${NC} changelog-check.sh: $description (fell through to '$unexpected')"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

assert_script_fail() {
  local description="$1"
  local expected="$2"
  local source_branch output
  source_branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo '')"
  if output="$(sh "$REAL_SCRIPT" main "$source_branch" 2>&1)"; then
    echo -e "${RED}FAIL${NC} changelog-check.sh: $description (expected fail, got pass)"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  elif ! grep -qF "$expected" <<< "$output"; then
    echo -e "${RED}FAIL${NC} changelog-check.sh: $description (failed for the wrong reason; expected \"$expected\")"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  else
    echo -e "${GREEN}PASS${NC} changelog-check.sh: $description"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  fi
}

echo "=== Basic-checks changelog validation ==="

# ── chlog mode ────────────────────────────────────────────────────────────────

echo ""
echo "── chlog mode ──"

echo ""
echo "Test 1: chlog repo with fragment added → should pass"
WORK_DIR="$(setup_repo "chlog-pass")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
git checkout -b feat/test >/dev/null 2>&1
touch .chlog.yaml
mkdir -p .changes/unreleased
echo "kind: Added" > .changes/unreleased/fragment-1.yaml
git add .chlog.yaml .changes/unreleased/fragment-1.yaml
git commit -m "add fragment" >/dev/null 2>&1
assert_pass "chlog repo with fragment added"
assert_script_pass "chlog repo with fragment added"

echo ""
echo "Test 2: chlog repo without fragment → should fail"
WORK_DIR="$(setup_repo "chlog-fail")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
git checkout -b feat/test >/dev/null 2>&1
touch .chlog.yaml
echo "some change" > src.txt
git add .chlog.yaml src.txt
git commit -m "change without fragment" >/dev/null 2>&1
assert_fail "chlog repo without fragment"
assert_script_fail "chlog repo without fragment" "No changelog fragment was added"

echo ""
echo "Test 3: chlog repo with only pre-existing fragment (not newly added) → should fail"
WORK_DIR="$(setup_repo "chlog-old-fragment")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
touch .chlog.yaml
mkdir -p .changes/unreleased
echo "kind: Added" > .changes/unreleased/old-fragment.yaml
git add .chlog.yaml .changes/unreleased/old-fragment.yaml
git commit -m "add chlog config and old fragment" >/dev/null 2>&1
git push origin main >/dev/null 2>&1
git checkout -b feat/test >/dev/null 2>&1
# modify the old fragment instead of adding a new one
echo "kind: Changed" > .changes/unreleased/old-fragment.yaml
git add .changes/unreleased/old-fragment.yaml
git commit -m "modify existing fragment" >/dev/null 2>&1
assert_fail "chlog repo with only modified (not new) fragment"
assert_script_fail "chlog repo with only modified (not new) fragment" "No changelog fragment was added"

echo ""
echo "Test 4: chlog repo on bump branch with CHANGELOG.md updated (no fragment) → should pass"
WORK_DIR="$(setup_repo "chlog-bump-pass")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
touch .chlog.yaml
mkdir -p .changes/unreleased
echo "kind: Added" > .changes/unreleased/frag.yaml
git add .chlog.yaml .changes/unreleased/frag.yaml
git commit -m "add chlog config and fragment" >/dev/null 2>&1
git push origin main >/dev/null 2>&1
git checkout -b chore/bump-1.2.0 >/dev/null 2>&1
# simulate `chlog merge`: consume the fragment into CHANGELOG.md
git rm -q .changes/unreleased/frag.yaml
sed -i 's/## \[Unreleased\]/## [Unreleased]\n\n## [1.2.0] - 2026-01-02\n\n### Added\n\n- merged feature/' CHANGELOG.md
git add CHANGELOG.md
git commit -m "chore(bump): bumped version to 1.2.0" >/dev/null 2>&1
assert_pass "chlog repo on bump branch with CHANGELOG.md updated"
assert_script_pass "chlog repo on bump branch with CHANGELOG.md updated"

echo ""
echo "Test 5: chlog repo on bump branch without CHANGELOG.md update → should fail"
WORK_DIR="$(setup_repo "chlog-bump-fail")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
touch .chlog.yaml
git add .chlog.yaml
git commit -m "add chlog config" >/dev/null 2>&1
git push origin main >/dev/null 2>&1
git checkout -b chore/bump-1.2.0 >/dev/null 2>&1
echo "some change" > src.txt
git add src.txt
git commit -m "chore(bump): bump without changelog" >/dev/null 2>&1
assert_fail "chlog repo on bump branch without CHANGELOG.md update"
assert_script_fail "chlog repo on bump branch without CHANGELOG.md update" "Release/bump PR did not update CHANGELOG.md"

echo ""
echo "Test 6: chlog repo on 'bump/*' branch with CHANGELOG.md updated → should pass"
WORK_DIR="$(setup_repo "chlog-bump-slash-pass")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
touch .chlog.yaml
mkdir -p .changes/unreleased
echo "kind: Added" > .changes/unreleased/frag.yaml
git add .chlog.yaml .changes/unreleased/frag.yaml
git commit -m "add chlog config and fragment" >/dev/null 2>&1
git push origin main >/dev/null 2>&1
git checkout -b bump/1.2.0 >/dev/null 2>&1
git rm -q .changes/unreleased/frag.yaml
sed -i 's/## \[Unreleased\]/## [Unreleased]\n\n## [1.2.0] - 2026-01-02\n\n### Added\n\n- merged feature/' CHANGELOG.md
git add CHANGELOG.md
git commit -m "bump: bumped version to 1.2.0" >/dev/null 2>&1
assert_pass "chlog repo on 'bump/*' branch with CHANGELOG.md updated"
assert_script_pass "chlog repo on 'bump/*' branch with CHANGELOG.md updated"

# ── legacy mode ───────────────────────────────────────────────────────────────

echo ""
echo "── legacy mode ──"

echo ""
echo "Test 7: legacy repo with CHANGELOG.md modified under [Unreleased] → should pass"
WORK_DIR="$(setup_repo "legacy-pass")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
git checkout -b feat/test >/dev/null 2>&1
sed -i 's/## \[Unreleased\]/## [Unreleased]\n\n### Added\n\n- new feature/' CHANGELOG.md
git add CHANGELOG.md
git commit -m "add changelog entry" >/dev/null 2>&1
assert_pass "legacy repo with CHANGELOG.md entry under [Unreleased]"
assert_script_pass "legacy repo with CHANGELOG.md entry under [Unreleased]"

echo ""
echo "Test 8: legacy repo without CHANGELOG.md modification → should fail"
WORK_DIR="$(setup_repo "legacy-fail")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
git checkout -b feat/test >/dev/null 2>&1
echo "some change" > src.txt
git add src.txt
git commit -m "change without changelog" >/dev/null 2>&1
assert_fail "legacy repo without CHANGELOG.md modification"
assert_script_fail "legacy repo without CHANGELOG.md modification" "CHANGELOG.md was NOT modified"

echo ""
echo "Test 9: legacy repo with entry below version section (not under [Unreleased]) → should fail"
WORK_DIR="$(setup_repo "legacy-wrong-section")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
git checkout -b feat/test >/dev/null 2>&1
cat > CHANGELOG.md << 'CHANGELOG'
# Changelog

## [Unreleased]

## [1.0.0] - 2026-01-01

### Added

- initial release
- entry in wrong section
CHANGELOG
git add CHANGELOG.md
git commit -m "add entry in wrong section" >/dev/null 2>&1
assert_fail "legacy repo with entry below version section"
assert_script_fail "legacy repo with entry below version section" "entries are NOT under [Unreleased]"

echo ""
echo "Test 10: legacy repo with CHANGELOG.md missing [Unreleased] section → should fail"
WORK_DIR="$(setup_repo "legacy-no-unreleased")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
git checkout -b feat/test >/dev/null 2>&1
cat > CHANGELOG.md << 'CHANGELOG'
# Changelog

## [1.0.0] - 2026-01-01

### Added

- initial release
- new entry without unreleased section
CHANGELOG
git add CHANGELOG.md
git commit -m "modify changelog without unreleased" >/dev/null 2>&1
assert_fail "legacy repo with CHANGELOG.md missing [Unreleased] section"
assert_script_fail "legacy repo with CHANGELOG.md missing [Unreleased] section" "does not contain an [Unreleased] section"

# ── automation branches (autoupdate's dedupe) ─────────────────────────────────
#
# autoupdate does not restate an entry the target branch already records as
# pending -- it runs unattended on a schedule, so without that check yesterday's
# bullet is written again verbatim on every run. A correct autoupdate branch can
# therefore carry no entry at all, and the strict rules above fail it.
#
# For a branch carrying the automation prefix the requirement becomes "a new
# entry OR one already pending". The fixtures below pin both halves: the
# exemption applies, it is NOT a blanket skip (nothing pending still fails), and
# it does NOT extend to human branches -- for a person who forgot the entry,
# "something else was already pending" is a coincidence, not a defence.

echo ""
echo "── automation branches (autoupdate dedupe) ──"

echo ""
echo "Test 11: chlog repo, automation branch, no fragment, target has one pending -> should pass"
WORK_DIR="$(setup_repo "auto-chlog-pending")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
touch .chlog.yaml
mkdir -p .changes/unreleased
echo "kind: 'Changed'" > .changes/unreleased/pending.yaml
git add .chlog.yaml .changes/unreleased/pending.yaml
git commit -m "add chlog config and a pending fragment" >/dev/null 2>&1
git push origin main >/dev/null 2>&1
git checkout -b chore/autoupdate-2026-08-26 >/dev/null 2>&1
echo "require example.com/x v1.2.3" > go.mod
git add go.mod
git commit -m "chore(deps): update Go module dependencies" >/dev/null 2>&1
assert_pass "chlog repo, automation branch, entry already pending on target"
assert_script_pass "chlog repo, automation branch, entry already pending on target"

echo ""
echo "Test 12: chlog repo, automation branch, no fragment, nothing pending -> should fail"
WORK_DIR="$(setup_repo "auto-chlog-empty")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
mkdir -p .changes/unreleased
# A .gitkeep is what holds the directory open in git; it is not an entry, and
# counting it would wave through every automation branch in such a repository.
touch .changes/unreleased/.gitkeep
git add .changes/unreleased/.gitkeep
git commit -m "add an empty unreleased directory" >/dev/null 2>&1
git push origin main >/dev/null 2>&1
git checkout -b chore/autoupdate-2026-08-26 >/dev/null 2>&1
echo "require example.com/x v1.2.3" > go.mod
git add go.mod
git commit -m "chore(deps): update Go module dependencies" >/dev/null 2>&1
assert_fail "chlog repo, automation branch, nothing added and nothing pending"
assert_script_fail "chlog repo, automation branch, nothing added and nothing pending" \
  "No changelog fragment was added, and none is pending"

echo ""
echo "Test 13: chlog repo, automation branch, fragment added -> should pass"
WORK_DIR="$(setup_repo "auto-chlog-fragment")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
touch .chlog.yaml
git add .chlog.yaml
git commit -m "add chlog config" >/dev/null 2>&1
git push origin main >/dev/null 2>&1
git checkout -b chore/autoupdate-2026-08-26 >/dev/null 2>&1
mkdir -p .changes/unreleased
echo "kind: 'Changed'" > .changes/unreleased/new.yaml
git add .changes/unreleased/new.yaml
git commit -m "chore(deps): update Go module dependencies" >/dev/null 2>&1
assert_pass "chlog repo, automation branch, fragment added"
assert_script_pass "chlog repo, automation branch, fragment added"

echo ""
echo "Test 14: chlog repo, HUMAN branch, no fragment, target has one pending -> should fail"
WORK_DIR="$(setup_repo "auto-chlog-human")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
touch .chlog.yaml
mkdir -p .changes/unreleased
echo "kind: 'Changed'" > .changes/unreleased/pending.yaml
git add .chlog.yaml .changes/unreleased/pending.yaml
git commit -m "add chlog config and a pending fragment" >/dev/null 2>&1
git push origin main >/dev/null 2>&1
git checkout -b feat/test >/dev/null 2>&1
echo "some change" > src.txt
git add src.txt
git commit -m "change without fragment" >/dev/null 2>&1
assert_fail "chlog repo, human branch, pending fragment is not a defence"
assert_script_fail "chlog repo, human branch, pending fragment is not a defence" \
  "No changelog fragment was added"

echo ""
echo "Test 15: legacy repo, automation branch, no edit, [Unreleased] has entries -> should pass"
WORK_DIR="$(setup_repo "auto-legacy-pending")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
sed -i 's/## \[Unreleased\]/## [Unreleased]\n\n### Changed\n\n- changed the Go module dependencies to their latest versions/' CHANGELOG.md
git add CHANGELOG.md
git commit -m "record a pending entry" >/dev/null 2>&1
git push origin main >/dev/null 2>&1
git checkout -b chore/autoupdate-2026-08-26 >/dev/null 2>&1
echo "require example.com/x v1.2.3" > go.mod
git add go.mod
git commit -m "chore(deps): update Go module dependencies" >/dev/null 2>&1
assert_pass "legacy repo, automation branch, entry already under [Unreleased]"
assert_script_pass "legacy repo, automation branch, entry already under [Unreleased]"

echo ""
echo "Test 16: legacy repo, automation branch, no edit, [Unreleased] empty -> should fail"
WORK_DIR="$(setup_repo "auto-legacy-empty")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
git checkout -b chore/autoupdate-2026-08-26 >/dev/null 2>&1
echo "require example.com/x v1.2.3" > go.mod
git add go.mod
git commit -m "chore(deps): update Go module dependencies" >/dev/null 2>&1
assert_fail "legacy repo, automation branch, nothing recorded anywhere"
assert_script_fail "legacy repo, automation branch, nothing recorded anywhere" \
  "CHANGELOG.md was NOT modified"

echo ""
echo "Test 17: legacy repo, HUMAN branch, no edit, [Unreleased] has entries -> should fail"
WORK_DIR="$(setup_repo "auto-legacy-human")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
sed -i 's/## \[Unreleased\]/## [Unreleased]\n\n### Changed\n\n- an entry somebody else recorded/' CHANGELOG.md
git add CHANGELOG.md
git commit -m "record a pending entry" >/dev/null 2>&1
git push origin main >/dev/null 2>&1
git checkout -b feat/test >/dev/null 2>&1
echo "some change" > src.txt
git add src.txt
git commit -m "change without changelog" >/dev/null 2>&1
assert_fail "legacy repo, human branch, pending entry is not a defence"
assert_script_fail "legacy repo, human branch, pending entry is not a defence" \
  "CHANGELOG.md was NOT modified"

# ── dependency bots ───────────────────────────────────────────────────────────
#
# Dependabot is exempted OUTRIGHT, where autoupdate's exemption above is
# conditional, and the asymmetry is the point: autoupdate can write an entry and
# merely declines to restate one already pending, while Dependabot cannot write
# one at all. Its branches carry a read-only token, so nothing running on them
# can commit a fragment back, and this organisation's own updater is not a
# substitute --- it deliberately skips SHA pins, which is exactly what these
# repositories pin with. Before the gate reached them, every merged Dependabot
# pull request carried no changelog entry of any kind.
#
# The fixtures pin both halves, as the autoupdate ones do: the exemption applies
# on the chlog path and the legacy path, and it does NOT extend to a human
# branch that merely happens to bump a dependency.

echo ""
echo "── dependency bots (unconditional exemption) ──"

echo ""
echo "Test 18: chlog repo, dependabot branch, no fragment -> should pass"
WORK_DIR="$(setup_repo "dependabot-chlog")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
touch .chlog.yaml
mkdir -p .changes/unreleased
touch .changes/unreleased/.gitkeep
git add .chlog.yaml .changes/unreleased/.gitkeep
git commit -m "add chlog config" >/dev/null 2>&1
git push origin main >/dev/null 2>&1
git checkout -b dependabot/github_actions/github-actions-7a5a078ad4 >/dev/null 2>&1
mkdir -p .github/workflows
echo "      - uses: actions/checkout@d23441a # v6.1.0" > .github/workflows/build.yaml
git add .github/workflows/build.yaml
git commit -m "chore(deps): bump actions/checkout" >/dev/null 2>&1
assert_pass "chlog repo, dependabot branch, no fragment"
assert_script_pass "chlog repo, dependabot branch, no fragment"
# The chlog arm must be TERMINAL. Without its `exit 0` the script falls out of the
# `esac` into the legacy CHANGELOG.md block -- whose own dependabot arm reaches the
# same verdict, so the two assertions above pass either way while the chlog arm is
# dead. Narrow the legacy arm later and every chlog repo's Dependabot PR goes red.
assert_script_terminal "chlog repo, dependabot branch, chlog arm is terminal" \
  "CHANGELOG.md entry not required"

echo ""
echo "Test 19: legacy repo, dependabot branch, no CHANGELOG.md edit -> should pass"
WORK_DIR="$(setup_repo "dependabot-legacy")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
git checkout -b dependabot/github_actions/github-actions-781e586a15 >/dev/null 2>&1
mkdir -p .github/workflows
echo "      - uses: actions/setup-go@924ae3a # v6.5.0" > .github/workflows/build.yaml
git add .github/workflows/build.yaml
git commit -m "chore(deps): bump actions/setup-go" >/dev/null 2>&1
assert_pass "legacy repo, dependabot branch, no CHANGELOG.md edit"
assert_script_pass "legacy repo, dependabot branch, no CHANGELOG.md edit"

echo ""
echo "Test 20: chlog repo, HUMAN branch bumping a dependency, no fragment -> should fail"
WORK_DIR="$(setup_repo "dependabot-human")"
cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
touch .chlog.yaml
mkdir -p .changes/unreleased
touch .changes/unreleased/.gitkeep
git add .chlog.yaml .changes/unreleased/.gitkeep
git commit -m "add chlog config" >/dev/null 2>&1
git push origin main >/dev/null 2>&1
git checkout -b feat/bump-actions-by-hand >/dev/null 2>&1
mkdir -p .github/workflows
echo "      - uses: actions/checkout@d23441a # v6.1.0" > .github/workflows/build.yaml
git add .github/workflows/build.yaml
git commit -m "chore(deps): bump actions/checkout by hand" >/dev/null 2>&1
assert_fail "chlog repo, human branch bumping a dependency, no fragment"
assert_script_fail "chlog repo, human branch bumping a dependency, no fragment" \
  "No changelog fragment was added"

# ── the documentation refresh ─────────────────────────────────────────────────
#
# config-automation's weekly refresh needs no entry, on its own branch and only for the
# files it may commit. Anything else on that branch still needs one: a dependency, a
# workflow or a fix does get pushed onto it.
#
# The check prints the paths behind its verdict, so every case asserts the verdict, the
# message AND the exact paths, in all four implementations.

echo ""
echo "── documentation refresh (branch name AND content) ──"

REFRESH_BRANCH='chore/config-and-docs-refresh'

# What the refresh may commit: the paths config-automation's own tests accept
# (`test/domain/fixtures/refresh_paths.go`), the root `.gitignore`, a name git would quote,
# and directories whose names only start or end like an excluded one.
REFRESH_ACCEPTED=(
  README.md CONTRIBUTING.md .github/CONTRIBUTING.md docs/CONTRIBUTING.md .azuredevops/CONTRIBUTING.md
  .github/copilot-instructions.md .gitignore
  AGENTS.md CLAUDE.md packages/api/AGENTS.md packages/api/CLAUDE.md .claude/CLAUDE.md
  'some folder/AGENTS.md' 'criação/AGENTS.md' rebuild/AGENTS.md vendor-tools/CLAUDE.md
  .claude/agents/reviewer.md .claude/commands/release/check.md .claude/rules/go/testing.md
  .claude/skills/release/SKILL.md .claude/skills/release/references/usage.md
  packages/web/.claude/rules/layout.md
  .github/agents/reviewer.agent.md .github/skills/review/SKILL.md
  .github/skills/review/references/examples.md .github/instructions/go.instructions.md
  .github/prompts/check.prompt.md packages/web/.github/instructions/layout.instructions.md
)

# What it may not: the paths those tests refuse, then the neighbours a looser pattern lets in.
REFRESH_REFUSED=(
  .claude/settings.json .mcp.json .claude/skills/release/scripts/run.sh .github/workflows/default.yaml
  SECURITY.md LICENSE docs/adr/0001-decision.md src/main.go
  .github/instructions/notes.md .github/prompts/notes.md
  .github/rules/layout.md .github/commands/check.md .claude/instructions/go.instructions.md
  .claude/prompts/check.prompt.md .claude/notes.md packages/api/README.md packages/api/CONTRIBUTING.md
  packages/api/.gitignore packages/api/.github/copilot-instructions.md docs/index.md
  internal/prompts/refresh.md templates/AGENTS.md.tmpl docs/MY-AGENTS.md
  my.claude/rules/layout.md my.github/skills/review/SKILL.md
)
for excluded in .venv venv node_modules vendor third_party third-party dist build target generated __pycache__; do
  REFRESH_REFUSED+=("$excluded/AGENTS.md" "packages/$excluded/.claude/rules/layout.md")
done

# refresh_fixture <name> <chlog|legacy> <branch> [<path> ...]: enters a repository whose branch
# changes exactly the given paths, not committed yet.
refresh_fixture() {
  local name="$1" layout="$2" branch="$3" file
  shift 3
  WORK_DIR="$(setup_repo "$name")"
  cd "${WORK_DIR:?setup_repo returned no fixture path}" || exit 1
  if [[ "$layout" == 'chlog' ]]; then
    mkdir -p .changes/unreleased
    touch .chlog.yaml .changes/unreleased/.gitkeep
  fi
  echo "package main" > main.go
  echo "# Project" > README.md
  refresh_commit
  git push origin main >/dev/null 2>&1
  git checkout -b "$branch" >/dev/null 2>&1
  for file in "$@"; do
    mkdir -p "$(dirname "$file")"
    echo "changed" >> "$file"
  done
}

# `--force`: a developer's global gitignore may hide `node_modules/`, `.venv/` and the like.
refresh_commit() {
  git add --all --force
  git commit -m "chore(refresh): refreshed configuration and documentation" >/dev/null 2>&1
}

# assert_refresh <pass|fail> <message> <description> [<path> ...]: all four implementations give
# that verdict, print that message, and list exactly those paths.
assert_refresh() {
  local expected="$1" message="$2" description="$3" wanted implementation output verdict listed
  shift 3
  wanted="$(printf '%s\n' "$@" | LC_ALL=C sort)"
  for implementation in github azure-devops gitlab changelog-check.sh; do
    verdict=fail
    if [[ "$implementation" == 'changelog-check.sh' ]]; then
      if output="$(sh "$REAL_SCRIPT" main "$(git rev-parse --abbrev-ref HEAD)" 2>&1)"; then verdict=pass; fi
    elif output="$(run_template "$implementation" 2>&1)"; then
      verdict=pass
    fi
    listed="$(sed -n 's/^  - //p' <<< "$output" | LC_ALL=C sort)"
    if [[ "$verdict" == "$expected" && "$output" == *"$message"* && "$listed" == "$wanted" ]]; then
      echo -e "${GREEN}PASS${NC} $implementation: $description"
      TESTS_PASSED=$((TESTS_PASSED + 1))
    else
      echo -e "${RED}FAIL${NC} $implementation: $description (expected $expected with '$message', got $verdict; missing paths are marked -, unexpected ones +)"
      diff -U0 <(echo "$wanted") <(echo "$listed") | sed '1,3d;s/^/        /' || true
      TESTS_FAILED=$((TESTS_FAILED + 1))
    fi
  done
}

for layout in chlog legacy; do
  missing='No changelog fragment was added'
  [[ "$layout" == 'legacy' ]] && missing='CHANGELOG.md was NOT modified'

  echo ""
  echo "Test 21 ($layout): refresh branch, only files the refresh may commit -> should pass"
  refresh_fixture "refresh-docs-$layout" "$layout" "$REFRESH_BRANCH" "${REFRESH_ACCEPTED[@]}"
  refresh_commit
  assert_refresh pass 'changelog entry not required for:' "$layout repo, refresh branch, documentation only" \
    "${REFRESH_ACCEPTED[@]}"

  echo ""
  echo "Test 22 ($layout): refresh branch that also carries code -> should fail, naming the file"
  refresh_fixture "refresh-code-$layout" "$layout" "$REFRESH_BRANCH" README.md main.go
  refresh_commit
  assert_refresh fail "$missing" "$layout repo, refresh branch, documentation and code" main.go

  echo ""
  echo "Test 23 ($layout): the same documentation on any other branch -> should fail"
  for branch in docs/readme "$REFRESH_BRANCH-2" "feat/$REFRESH_BRANCH"; do
    refresh_fixture "refresh-other-$layout" "$layout" "$branch" "${REFRESH_ACCEPTED[@]}"
    refresh_commit
    assert_refresh fail "$missing" "$layout repo, '$branch', documentation only"
  done
done
missing='No changelog fragment was added'

echo ""
echo "Test 24: refresh branch, documentation and every file the refresh may not commit -> should fail, naming those"
refresh_fixture refresh-refused chlog "$REFRESH_BRANCH" "${REFRESH_ACCEPTED[@]}" "${REFRESH_REFUSED[@]}"
refresh_commit
assert_refresh fail "$missing" "refresh branch, files the refresh may not commit" "${REFRESH_REFUSED[@]}"

echo ""
echo "Test 25: refresh branch, code renamed to a listed name -> should fail, naming the old name"
refresh_fixture refresh-rename chlog "$REFRESH_BRANCH"
git mv main.go AGENTS.md
refresh_commit
assert_refresh fail "$missing" "refresh branch, main.go renamed to AGENTS.md" main.go

echo ""
echo "Test 26: refresh branch whose change is empty or cannot be read -> should fail"
refresh_fixture refresh-empty chlog "$REFRESH_BRANCH"
git commit --allow-empty -m "an empty commit" >/dev/null 2>&1
assert_refresh fail "$missing" "refresh branch, empty diff" '(no change could be read)'
refresh_fixture refresh-unreadable chlog docs/other-history README.md
git checkout --orphan "$REFRESH_BRANCH" >/dev/null 2>&1
refresh_commit
assert_refresh fail "$missing" "refresh branch, no history in common with the target" '(no change could be read)'

echo ""
echo "Test 27: refresh branch that does add an entry -> validated like any other"
refresh_fixture refresh-entry-chlog chlog "$REFRESH_BRANCH" README.md .changes/unreleased/new.yaml
refresh_commit
assert_refresh pass 'Found changelog fragment(s)' "chlog repo, refresh branch, fragment added" .changes/unreleased/new.yaml
refresh_fixture refresh-entry-legacy legacy "$REFRESH_BRANCH" README.md
sed -i 's/## \[Unreleased\]/## [Unreleased]\n\n### Changed\n\n- changed the documentation/' CHANGELOG.md
refresh_commit
assert_refresh pass 'correctly placed under [Unreleased]' "legacy repo, refresh branch, entry added" CHANGELOG.md
refresh_fixture refresh-entry-misplaced legacy "$REFRESH_BRANCH" README.md CHANGELOG.md
refresh_commit
assert_refresh fail 'NOT under [Unreleased]' "legacy repo, refresh branch, entry under a released version" CHANGELOG.md

# ── the four implementations must move together ───────────────────────────────
#
# The fixtures above run all four implementations, so a copy that behaves differently
# fails there. This is the cheap tripwire for an arm no fixture reaches: if a future
# edit drops one from any of the four, one of these fails and names the file.

echo ""
echo "── all four implementations carry the chlog path ──"

assert_contains() {
  local file="$1"
  local needle="$2"
  if grep -qF -- "$needle" "$REPO_ROOT/$file"; then
    echo -e "${GREEN}PASS${NC} $file mentions '$needle'"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo -e "${RED}FAIL${NC} $file no longer mentions '$needle' -- the four changelog checks have drifted"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

for impl in \
  'global/scripts/shared/changelog-check.sh' \
  'github/global/stages/10-code-check/basic-checks/action.yaml' \
  'gitlab/global/stages/10-code-check/basic-checks.yaml' \
  'azure-devops/global/stages/10-code-check/basic-checks.yaml'; do
  assert_contains "$impl" '.chlog.yaml'
  # The dependency-bot exemption is one short arm in each copy, so it is easy to
  # drop from one while editing another.
  assert_contains "$impl" 'dependabot/*)'
  assert_contains "$impl" '.changes/unreleased/'
  # `--diff-filter=A` is the load-bearing half of the fragment rule: without it,
  # editing an entry somebody else already recorded counts as this change's entry.
  assert_contains "$impl" '--diff-filter=A'
  assert_contains "$impl" 'chore/bump-*|bump/*'
  # The automation exemption: autoupdate legitimately files no entry when the
  # target branch already records the statement, so dropping this arm turns every
  # scheduled dependency pull request red.
  assert_contains "$impl" 'AUTOUPDATE_BRANCH_PREFIX'
  assert_contains "$impl" '"$AUTOUPDATE_PREFIX"*)'
done

# The documentation refresh is one block, the same text in all four, so that its list of
# paths cannot mean one thing on one platform and another elsewhere. The scripts extracted
# from the templates have already lost the YAML's indentation.
refresh_block() { local file="$1"; sed -n '/^# The weekly documentation refresh/,/^fi$/p' "$file"; }
for platform in github azure-devops gitlab; do
  if [[ -n "$(refresh_block "$REAL_SCRIPT")" ]] \
    && diff <(refresh_block "$REAL_SCRIPT") <(refresh_block "$TEST_TMPDIR/$platform.sh"); then
    echo -e "${GREEN}PASS${NC} $platform: the documentation refresh block is changelog-check.sh's"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo -e "${RED}FAIL${NC} $platform: the documentation refresh block differs from changelog-check.sh's (diff above)"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
done

echo ""
echo "── all three rebase checks take the same REBASE_CHECK modes ──"

# Azure DevOps defaults to warn (its build runs on the merge with the target); the
# others judge the branch alone, so they default to enforce. The executed cases are
# in test-azure-devops-rebase-check.sh and test-gitlab-rebase-check.sh.
for impl in \
  'github/global/stages/10-code-check/basic-checks/action.yaml' \
  'gitlab/global/stages/10-code-check/basic-checks.yaml' \
  'azure-devops/global/stages/10-code-check/basic-checks.yaml'; do
  assert_contains "$impl" 'warn | enforce | off)'
done
assert_contains 'azure-devops/global/stages/10-code-check/basic-checks.yaml' 'REBASE_CHECK_MODE="${REBASE_CHECK:-warn}"'
assert_contains 'gitlab/global/stages/10-code-check/basic-checks.yaml' 'REBASE_CHECK_MODE="${REBASE_CHECK:-enforce}"'
assert_contains 'github/global/stages/10-code-check/basic-checks/action.yaml' 'REBASE_CHECK: "${{ inputs.rebase_check }}"'
assert_contains 'github/global/stages/10-code-check/basic-checks/action.yaml' "default: 'enforce'"

# ── summary ───────────────────────────────────────────────────────────────────

echo ""
echo "=== Results ==="
echo "Passed: $TESTS_PASSED"
echo "Failed: $TESTS_FAILED"
[[ $TESTS_FAILED -eq 0 ]]
