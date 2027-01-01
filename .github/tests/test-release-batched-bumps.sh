#!/usr/bin/env bash
# Regression test for the version tags `azure-devops/global/stages/40-delivery/release.yaml`
# cuts when one run carries several merges.
#
# A CI trigger with `batch: true` builds every merge that landed while a run was in progress in
# ONE run, at the newest commit. The release job used to read only that commit's message, so a
# version bump merged in the same batch, but not last, was never tagged: no tag, no release, and
# nothing failed. The job now also walks HEAD's first-parent history back to the commit the CI run
# queued before it built -- what this run carries is what came after it -- and tags every bump on
# the way that is newer than the newest version tag and has no tag yet, oldest first, each on its
# own commit. A bump at or before that commit had a run of its own: if that run failed its gate,
# the bump is left to a deliberate re-push of its tag, never tagged by whichever later run passes.
#
# Both steps' scripts are EXTRACTED AND EXECUTED, not grepped: they run against throwaway
# repositories, with a stub `curl` that answers the tag API and records every request, so what is
# asserted is what the API is asked for -- which tag, on which commit, with which notes, in which
# order -- and the outcomes that must not move: a run whose HEAD is the bump tags it as before, a
# run with no new bump and a tag that already exists stay no-ops, and a tag run releases its tag.
# The stub also answers the builds query the walk starts from, with a run queued after this one
# that the job must not take for the previous one.
set -uo pipefail

SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)" || exit 1
RELEASE="$SCRIPTS_DIR/azure-devops/global/stages/40-delivery/release.yaml"

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

TESTS_PASSED=0
TESTS_FAILED=0

pass() { echo -e "${GREEN}  PASS: $1${NC}"; TESTS_PASSED=$((TESTS_PASSED + 1)); }
fail() { echo -e "${RED}  FAIL: $1${NC}"; TESTS_FAILED=$((TESTS_FAILED + 1)); }

assert_eq() {
  local description="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    pass "$description"
  else
    fail "$description"
    printf '        expected: %s\n        actual:   %s\n' "$expected" "$actual"
  fi
}

assert_true() {
  local description="$1" condition="$2"
  if eval "$condition"; then
    pass "$description"
  else
    fail "$description"
  fi
}

for tool in git jq awk sed sort; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo -e "${RED}'$tool' is not installed, so the release scripts cannot run${NC}"
    exit 1
  fi
done

WORK="$(mktemp -d)" || exit 1
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/repos" || exit 1

# ---------------------------------------------------------------------------------------------
# The two scripts, as the agent runs them.

# script_block <file> <n> -- the body of the n-th `script: |` block, dedented: the bash the agent
# runs for that step.
script_block() {
  local document="$1" display_name="$2"
  awk -v want="$display_name" '
    function indent(s) { match(s, /^ */); return RLENGTH }
    !inside && /^ *- script: \|$/ {
      if (++count == want) { inside = 1; key = indent($0) + 2; body = -1 }
      next
    }
    inside {
      if ($0 ~ /^ *$/) { lines[++n] = ""; next }
      if (indent($0) <= key) { exit }
      if (body < 0) { body = indent($0) }
      lines[++n] = substr($0, body + 1)
    }
    END { while (n > 0 && lines[n] == "") { n-- } for (i = 1; i <= n; i++) { print lines[i] } }
  ' "$document"
}

script_block "$RELEASE" 1 > "$WORK/extract.sh"
script_block "$RELEASE" 2 > "$WORK/create-tag.sh"

echo "=== Release job: the steps this suite runs ==="
assert_true "the first step is 'Extract Release Version' and has a script" \
  "[[ -s '$WORK/extract.sh' ]] && grep -qF 'COMMIT_SUBJECT=\"\$(git log -1 --pretty=%B | sed -n' '$WORK/extract.sh'"
assert_true "the second step creates the tags and has a script" \
  "[[ -s '$WORK/create-tag.sh' ]] && grep -q 'annotatedtags' '$WORK/create-tag.sh'"
assert_eq "the job checks out the whole history, which the walk back to the last tag needs, unless told less" \
  "0 1" "$(grep -A2 "name: 'FETCH_DEPTH'" "$RELEASE" | sed -n 's/^ *default: //p') $(grep -c 'fetchDepth: ${{ parameters.FETCH_DEPTH }}$' "$RELEASE")"
assert_true "...and every tag, which tells it where the last release is" \
  "grep -q 'fetchTags: true' '$RELEASE'"
assert_true "the tag step still receives its prefix through VERSION_PREFIX" \
  "grep -q 'VERSION_PREFIX: \"\${{ prefix }}\"' '$RELEASE'"
assert_true "...and the changelog's path through CHANGELOG_PATH" \
  "grep -qF \"CHANGELOG_PATH: '\\\${{ parameters.CHANGELOG_PATH }}'\" '$RELEASE'"
assert_eq "a consumer that names neither releases from main, with the notes of CHANGELOG.md" "main CHANGELOG.md" \
  "$(for name in RELEASE_BRANCH CHANGELOG_PATH; do grep -A2 "name: '$name'" "$RELEASE" | sed -n "s/^ *default: '\(.*\)'$/\1/p"; done | paste -sd' ')"
assert_true "the job runs on the branch the consumer names" \
  "grep '^    condition:' '$RELEASE' | grep -qF \"eq(variables['Build.SourceBranch'], 'refs/heads/\\\${{ parameters.RELEASE_BRANCH }}')\""

# render <script> <commit> -- the script with the agent's macros filled in, the way the agent
# substitutes them into the text before bash runs it. This run is build 500 of definition 7.
render() {
  local script="$1" source_version="$2"
  sed -e "s/[$](Build\.SourceVersion)/$source_version/g" \
      -e 's|[$](System\.TeamFoundationCollectionUri)|https://dev.example.invalid/org/|g' \
      -e 's/[$](System\.TeamProject)/project/g' \
      -e 's/[$](System\.DefinitionId)/7/g' \
      -e 's/[$](Build\.BuildId)/500/g' \
      -e 's/[$](Build\.Repository\.ID)/repository-id/g' \
      -e 's/[$](System\.AccessToken)/fixture-token-placeholder/g' "$script"
}
assert_eq "no agent macro is left unfilled in the rendered scripts" "" \
  "$(cat "$WORK/extract.sh" "$WORK/create-tag.sh" | render /dev/stdin 0000000 | grep -oE '\$\([A-Za-z]+\.[A-Za-z.]+\)' | sort -u | tr '\n' ' ')"

# The stub. `curl` ahead of the real one, answering the two calls the job makes:
#   - the builds query: CURL_STUB_BUILDS is the response body, or `fail` for a refusal (`--fail`
#     exits 22). Its argv, the header it read from stdin and its URL are recorded.
#   - the annotated-tag POST: 409 for a tag named in CURL_STUB_EXISTING, CURL_STUB_STATUS otherwise
#     (201 by default). Each request body is recorded as `name commit message` JSON, one per line,
#     and so are its argv and the header it read from stdin.
# `sleep` returns at once, so a retried failure costs nothing.
cat > "$WORK/bin/curl" <<'STUB'
#!/usr/bin/env bash
argv="$*" out='' data='' url='' stdin_header=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    -w|-X) shift 2 ;;
    --header|-H) [[ "$2" == '@-' ]] && stdin_header=true; shift 2 ;;
    --data-binary) data="${2#@}"; shift 2 ;;
    http*) url="$1"; shift ;;
    *) shift ;;
  esac
done
case "$url" in
  *'/_apis/build/builds?'*)
    printf '%s\n' "$argv" >> "$CURL_STUB_DIR/builds-argv.log"
    printf '%s\n' "$url" >> "$CURL_STUB_DIR/builds-url.log"
    if $stdin_header; then cat >> "$CURL_STUB_DIR/builds-stdin.log"; fi
    [[ "${CURL_STUB_BUILDS:-}" != 'fail' ]] || exit 22
    printf '%s' "${CURL_STUB_BUILDS:-}"
    exit 0
    ;;
  *'/_apis/git/repositories/repository-id/annotatedtags?'*) ;;
  *) echo "unexpected URL: $url" >&2; exit 2 ;;
esac
printf '%s\n' "$argv" >> "$CURL_STUB_DIR/tags-argv.log"
if $stdin_header; then cat >> "$CURL_STUB_DIR/tags-stdin.log"; fi
jq -c '{name: .name, commit: .taggedObject.objectId, message: .message}' "$data" >> "$CURL_STUB_DIR/tags.log" || exit 2
name="$(jq -r '.name' "$data")"
status="${CURL_STUB_STATUS:-201}"
case " ${CURL_STUB_EXISTING:-} " in *" $name "*) status=409 ;; esac
printf '{}' > "$out"
printf '%s' "$status"
STUB
printf '#!/usr/bin/env bash\nexit 0\n' > "$WORK/bin/sleep"
chmod +x "$WORK/bin/curl" "$WORK/bin/sleep" || exit 1

# vso_var <output> <name> -- the value a step set with `##vso[task.setvariable]`, which the agent
# hands to the next step as an environment variable.
vso_var() {
  local output_file="$1" variable_name="$2"
  sed -n "s/^##vso\[task\.setvariable variable=$variable_name\]//p" "$output_file" | tail -n 1
}

# builds_response <previous run's commit> <later run's commit> -- the builds query's answer: a
# run queued AFTER this one (501, which the job must skip) and the run queued just before it
# (499), newest first, as the API orders them. `none` answers with no run at all.
builds_response() {
  local previous_sha="$1" current_sha="$2"
  if [[ "$previous_sha" == 'none' ]]; then
    printf '{"count":0,"value":[]}'
  else
    printf '{"count":2,"value":[{"id":501,"sourceVersion":"%s"},{"id":499,"sourceVersion":"%s"}]}' "$current_sha" "$previous_sha"
  fi
}

# run_release <repo> <source branch> <previous run's commit | none | fail> [prefix] -- both steps
# on the repository's HEAD, as build 500, with the CI run queued before it having built the given
# commit. The run queued after it (501) built LATER_RUN, HEAD unless set. Leaves EXTRACT_OUT /
# TAG_OUT (logs), EXTRACT_EXIT / TAG_EXIT, REQUESTS (one `name@commit` per tag request, in order)
# and the step variables SKIP / VERSION_SET / BATCHED.
run_release() {
  local repo="$1" branch="$2" previous="$3" prefix="${4:-}" head builds
  head="$(git -C "$repo" rev-parse HEAD)" || return 1
  if [[ "$previous" == 'fail' ]]; then
    builds='fail'
  else
    builds="$(builds_response "$previous" "${LATER_RUN:-$head}")"
  fi
  render "$WORK/extract.sh" "$head" > "$WORK/extract.run"
  render "$WORK/create-tag.sh" "$head" > "$WORK/create-tag.run"
  EXTRACT_OUT="$WORK/extract.out"
  TAG_OUT="$WORK/tag.out"
  rm -rf "$WORK/stub" && mkdir -p "$WORK/stub" || return 1
  : > "$WORK/stub/tags.log"
  (
    cd "$repo" || exit 1
    PATH="$WORK/bin:$PATH" CURL_STUB_DIR="$WORK/stub" CURL_STUB_BUILDS="$builds" \
      BUILD_SOURCEBRANCH="$branch" BUILD_SOURCEBRANCHNAME="${branch##*/}" bash "$WORK/extract.run"
  ) > "$EXTRACT_OUT" 2>&1
  EXTRACT_EXIT=$?
  SKIP="$(vso_var "$EXTRACT_OUT" SKIP_RELEASE)"
  VERSION_SET="$(vso_var "$EXTRACT_OUT" RELEASE_VERSION)"
  BATCHED="$(vso_var "$EXTRACT_OUT" BATCHED_RELEASES)"
  (
    cd "$repo" || exit 1
    PATH="$WORK/bin:$PATH" CURL_STUB_DIR="$WORK/stub" \
      CURL_STUB_EXISTING="${CURL_STUB_EXISTING:-}" CURL_STUB_STATUS="${CURL_STUB_STATUS:-}" \
      SKIP_RELEASE="$SKIP" RELEASE_VERSION="$VERSION_SET" BATCHED_RELEASES="$BATCHED" \
      VERSION_PREFIX="$prefix" CHANGELOG_PATH="$CHANGELOG" bash "$WORK/create-tag.run"
  ) > "$TAG_OUT" 2>&1
  TAG_EXIT=$?
  REQUESTS="$(jq -r '.name + "@" + .commit' "$WORK/stub/tags.log" | tr '\n' ' ')"
  REQUESTS="${REQUESTS% }"
}

# notes_of <n> -- the message of the n-th request (1-based).
notes_of() {
  sed -n "${1}p" "$WORK/stub/tags.log" | jq -r '.message'
}

# ---------------------------------------------------------------------------------------------
# Fixture repositories. `main` takes every change as a merge commit (`--no-ff`), so the branch's
# first parent is the chain of merges, as on a server that merges pull requests.

# The changelog the fixtures write and the job is told to read.
CHANGELOG='CHANGELOG.md'

# new_repo <name> -- prints the path of a repository on `main` with an empty changelog.
new_repo() {
  local dir="$WORK/repos/$1"
  mkdir -p "$dir" || return 1
  git -C "$dir" init -q -b main || return 1
  git -C "$dir" config user.name 'Fixture'
  git -C "$dir" config user.email 'fixture@example.invalid'
  git -C "$dir" config commit.gpgsign false
  git -C "$dir" config tag.gpgsign false
  git -C "$dir" config core.hooksPath "$dir/.git/no-hooks"
  printf '# Changelog\n\n## [Unreleased]\n' > "$dir/$CHANGELOG"
  git -C "$dir" add "$CHANGELOG" || return 1
  git -C "$dir" commit -q -m 'chore: initial commit' || return 1
  printf '%s' "$dir"
}

# merge <repo> <branch> <merge message> -- a change on <branch>, merged into main; prints the merge.
merge() {
  local repo="$1" branch="$2" message="$3"
  git -C "$repo" checkout -q -b "$branch" main || return 1
  printf '%s\n' "$branch" >> "$repo/work.txt"
  git -C "$repo" add work.txt || return 1
  git -C "$repo" commit -q -m "feat: $branch" || return 1
  git -C "$repo" checkout -q main || return 1
  git -C "$repo" merge -q --no-ff -m "$message" "$branch" || return 1
  git -C "$repo" rev-parse HEAD
}

# bump <repo> <version> <merge message> [branch] -- a bump pull request (a changelog section for
# the version, committed as `chore(bump)`) merged into main; prints the merge commit.
bump() {
  local repo="$1" version="$2" message="$3" branch="${4:-chore/bump-$2}"
  git -C "$repo" checkout -q -b "$branch" main || return 1
  awk -v v="$version" '{ print } /^## \[Unreleased\]$/ { print ""; print "## [" v "] - 2026-01-01"; print ""; print "- notes for " v }' \
    "$repo/$CHANGELOG" > "$repo/CHANGELOG.next" || return 1
  mv -f "$repo/CHANGELOG.next" "$repo/$CHANGELOG" || return 1
  git -C "$repo" add "$CHANGELOG" || return 1
  git -C "$repo" commit -q -m "chore(bump): bumped version to $version" || return 1
  git -C "$repo" checkout -q main || return 1
  git -C "$repo" merge -q --no-ff -m "$message" "$branch" || return 1
  git -C "$repo" rev-parse HEAD
}

# released <repo> <version> [commit] -- the version's tag, as a previous run created it.
released() {
  local repository="$1" tag_name="$2" tagged_commit="${3:-}"
  git -C "$repository" tag -a "$tag_name" -m "$tag_name" "${tagged_commit:-HEAD}"
}

# ---------------------------------------------------------------------------------------------
echo ""
echo "=== HEAD is the bump: tagged exactly as before ==="
R="$(new_repo head-is-bump)" || exit 1
bump "$R" 1.0.0 'Merged PR 101: chore(bump): bumped version to 1.0.0' > /dev/null && released "$R" 1.0.0
PREVIOUS="$(merge "$R" feat/a 'Merged PR 102: feat: added a')"
HEAD_SHA="$(bump "$R" 1.1.0 'Merged PR 103: chore(bump): bumped version to 1.1.0')"
run_release "$R" refs/heads/main "$PREVIOUS"
assert_eq "the version comes from HEAD" "1.1.0" "$VERSION_SET"
assert_eq "nothing below HEAD is collected" "" "$BATCHED"
assert_eq "one tag, on HEAD" "1.1.0@$HEAD_SHA" "$REQUESTS"
assert_true "its notes are the 1.1.0 section" "notes_of 1 | grep -q 'notes for 1.1.0' && ! notes_of 1 | grep -q 'notes for 1.0.0'"
assert_eq "the step succeeds" "0" "$TAG_EXIT"

echo ""
echo "=== The bump is one commit below HEAD: tagged on the bump, not on HEAD ==="
R="$(new_repo bump-below-head)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0 'Merged PR 101: chore(bump): bumped version to 1.0.0')" && released "$R" 1.0.0
BUMP_SHA="$(bump "$R" 1.1.0 'Merged PR 102: chore(bump): bumped version to 1.1.0')"
HEAD_SHA="$(merge "$R" feat/a 'Merged PR 103: feat: added a')"
LATER_RUN="$BUMP_SHA" run_release "$R" refs/heads/main "$PREVIOUS"
assert_eq "HEAD is not a bump" "true" "$SKIP"
assert_eq "the bump below HEAD is collected" "1.1.0=$BUMP_SHA" "$BATCHED"
assert_eq "one tag, on the bump commit" "1.1.0@$BUMP_SHA" "$REQUESTS"
assert_true "...which is not HEAD" "[[ '$BUMP_SHA' != '$HEAD_SHA' ]]"
assert_true "its notes are the 1.1.0 section of the bump commit's CHANGELOG.md" "notes_of 1 | grep -q 'notes for 1.1.0'"
assert_eq "the step succeeds" "0" "$TAG_EXIT"
assert_true "the log says HEAD gets no tag of its own" "grep -q 'HEAD is not a bump commit' '$TAG_OUT'"
assert_true "the previous run is the one queued before this one (499), not the later one (501, which built the bump)" \
  "[[ '$REQUESTS' == '1.1.0@$BUMP_SHA' ]]"
assert_true "the builds query asks for this pipeline's CI runs on this branch" \
  "grep -q 'definitions=7&branchName=refs/heads/main&reasonFilter=individualCI,batchedCI' '$WORK/stub/builds-url.log'"
assert_true "the token reaches curl on stdin" "grep -q 'Authorization: Bearer fixture-token-placeholder' '$WORK/stub/builds-stdin.log'"
assert_true "...and never its argv" "! grep -q 'fixture-token-placeholder' '$WORK/stub/builds-argv.log'"
assert_eq "every request that creates a tag reads it from stdin as well" \
  "$(grep -c . "$WORK/stub/tags.log") Authorization: Bearer fixture-token-placeholder" \
  "$(sort "$WORK/stub/tags-stdin.log" | uniq -c | sed 's/^ *//')"
assert_true "...and never from its argv" \
  "[[ -s '$WORK/stub/tags-argv.log' ]] && ! grep -q 'fixture-token-placeholder' '$WORK/stub/tags-argv.log'"

echo ""
echo "=== Two bumps in one batch: both tagged, oldest first, each on its own commit ==="
R="$(new_repo two-bumps)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0 "Merge branch 'chore/bump-1.0.0'")" && released "$R" 1.0.0
FIRST="$(bump "$R" 1.1.0 "Merge branch 'chore/bump-1.1.0'")"
merge "$R" feat/a 'Merge pull request #7 from feat/a' > /dev/null
SECOND="$(bump "$R" 1.2.0 'Merge pull request #8 from chore/bump-1.2.0 into main')"
merge "$R" feat/b 'Merge pull request #9 from feat/b' > /dev/null
run_release "$R" refs/heads/main "$PREVIOUS"
assert_eq "both bumps are collected, oldest first" "1.1.0=$FIRST 1.2.0=$SECOND" "$BATCHED"
assert_eq "two tags, oldest first, each on its own commit" "1.1.0@$FIRST 1.2.0@$SECOND" "$REQUESTS"
assert_true "each tag carries its own version's notes" \
  "notes_of 1 | grep -q 'notes for 1.1.0' && ! notes_of 1 | grep -q 'notes for 1.2.0' && notes_of 2 | grep -q 'notes for 1.2.0'"
assert_eq "the step succeeds" "0" "$TAG_EXIT"

R="$(new_repo two-bumps-head)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0 'chore(bump): bumped version to 1.0.0')" && released "$R" 1.0.0
FIRST="$(bump "$R" 1.1.0 'Merged PR 201: chore(bump): bumped version to 1.1.0')"
merge "$R" feat/a 'Merged PR 202: feat: added a' > /dev/null
SECOND="$(bump "$R" 1.2.0 'Merged PR 203: chore(bump): bumped version to 1.2.0')"
run_release "$R" refs/heads/main "$PREVIOUS"
assert_eq "with HEAD the second bump, HEAD keeps its version" "1.2.0" "$VERSION_SET"
assert_eq "...and only the bump below it is collected" "1.1.0=$FIRST" "$BATCHED"
assert_eq "...and both are tagged, the older first" "1.1.0@$FIRST 1.2.0@$SECOND" "$REQUESTS"

R="$(new_repo two-bumps-prefix)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0 'Merged PR 301: chore(bump): bumped version to 1.0.0')" && released "$R" v1.0.0
FIRST="$(bump "$R" 1.1.0 'Merged PR 302: chore(bump): bumped version to 1.1.0')"
SECOND="$(bump "$R" 1.2.0 'Merged PR 303: chore(bump): bumped version to 1.2.0')"
merge "$R" feat/a 'Merged PR 304: feat: added a' > /dev/null
run_release "$R" refs/heads/main "$PREVIOUS" v
assert_eq "a tag prefix applies to every tag" "v1.1.0@$FIRST v1.2.0@$SECOND" "$REQUESTS"

echo ""
echo "=== A bump whose own run failed its gate is left to a deliberate re-push ==="
R="$(new_repo own-run-failed)" || exit 1
bump "$R" 1.0.0 'Merged PR 101: chore(bump): bumped version to 1.0.0' > /dev/null && released "$R" 1.0.0
BUMP_SHA="$(bump "$R" 1.1.0 'Merged PR 102: chore(bump): bumped version to 1.1.0')"
merge "$R" fix/a 'Merged PR 103: fix: repaired what failed the gate' > /dev/null
run_release "$R" refs/heads/main "$BUMP_SHA"
assert_eq "a bump the previous run built (and failed on) is not collected" "" "$BATCHED"
assert_eq "...nothing is asked for" "" "$REQUESTS"
assert_true "...with no warning: it is not this run's to release" "! grep -q '##\[warning\]' '$EXTRACT_OUT'"
assert_eq "...and the step succeeds" "0" "$TAG_EXIT"

echo ""
echo "=== Without a previous run placed below HEAD, nothing below HEAD is tagged ==="
R="$(new_repo previous-unknown)" || exit 1
bump "$R" 1.0.0 'Merged PR 101: chore(bump): bumped version to 1.0.0' > /dev/null && released "$R" 1.0.0
BUMP_SHA="$(bump "$R" 1.1.0 'Merged PR 102: chore(bump): bumped version to 1.1.0')"
merge "$R" feat/a 'Merged PR 103: feat: added a' > /dev/null
run_release "$R" refs/heads/main fail
assert_eq "an unreadable builds query collects nothing" "" "$BATCHED$REQUESTS"
assert_true "...says why, naming the bump it leaves" \
  "grep -q \"##\[warning\]Bump commits below HEAD have no tag yet (1.1.0=$BUMP_SHA), but the CI run queued before this one could not be read\" '$EXTRACT_OUT'"
assert_eq "...and both steps succeed" "0 0" "$EXTRACT_EXIT $TAG_EXIT"
run_release "$R" refs/heads/main none
assert_eq "no CI run before this one collects nothing" "" "$BATCHED$REQUESTS"
assert_true "...and says so" "grep -q 'could not be read' '$EXTRACT_OUT'"
run_release "$R" refs/heads/main 0123456789abcdef0123456789abcdef01234567
assert_eq "a previous run outside this branch's history collects nothing" "" "$BATCHED$REQUESTS"
assert_true "...and says so" "grep -q \"is not in this branch's history\" '$EXTRACT_OUT'"
run_release "$R" refs/heads/main "$(git -C "$R" rev-parse HEAD)"
assert_eq "a previous run on this same commit collects nothing" "" "$BATCHED$REQUESTS"
assert_true "...and says so" "grep -q 'built this same commit' '$EXTRACT_OUT'"

echo ""
echo "=== The tag already exists: a no-op ==="
R="$(new_repo exists-head)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0 'Merged PR 101: chore(bump): bumped version to 1.0.0')" && released "$R" 1.0.0
HEAD_SHA="$(bump "$R" 1.1.0 'Merged PR 102: chore(bump): bumped version to 1.1.0')"
CURL_STUB_EXISTING='1.1.0' run_release "$R" refs/heads/main "$PREVIOUS"
assert_eq "HEAD's tag is asked for once, as before" "1.1.0@$HEAD_SHA" "$REQUESTS"
assert_eq "...and the 409 is a success" "0" "$TAG_EXIT"
assert_true "...that says so" "grep -q \"Tag '1.1.0' already exists (HTTP 409)\" '$TAG_OUT'"

R="$(new_repo exists-below)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0 'Merged PR 101: chore(bump): bumped version to 1.0.0')" && released "$R" 1.0.0
bump "$R" 1.1.0 'Merged PR 102: chore(bump): bumped version to 1.1.0' > /dev/null && released "$R" 1.1.0
merge "$R" feat/a 'Merged PR 103: feat: added a' > /dev/null
run_release "$R" refs/heads/main "$PREVIOUS"
assert_eq "a bump below HEAD that is already tagged is not collected" "" "$BATCHED"
assert_eq "...and nothing is asked for" "" "$REQUESTS"
assert_true "...the step skips as before" "grep -q 'because no bump commit was detected' '$TAG_OUT'"
assert_eq "...and succeeds" "0" "$TAG_EXIT"

R="$(new_repo exists-tag-run)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0 'Merged PR 101: chore(bump): bumped version to 1.0.0')" && released "$R" 1.0.0
bump "$R" 1.0.5 'Merged PR 102: chore(bump): bumped version to 1.0.5' > /dev/null
HEAD_SHA="$(bump "$R" 1.1.0 'Merged PR 103: chore(bump): bumped version to 1.1.0')" && released "$R" 1.1.0
CURL_STUB_EXISTING='1.1.0' run_release "$R" refs/tags/1.1.0 "$PREVIOUS"
assert_eq "a tag run takes its version from the tag" "1.1.0" "$VERSION_SET"
assert_eq "...walks nothing, even past an untagged bump" "" "$BATCHED"
assert_true "...and queries no builds" "[[ ! -s '$WORK/stub/builds-url.log' ]]"
assert_eq "...asks for its own tag only" "1.1.0@$HEAD_SHA" "$REQUESTS"
assert_eq "...and the 409 is a success" "0" "$TAG_EXIT"

echo ""
echo "=== No bump since the last tag: a no-op ==="
R="$(new_repo no-bump)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0 'Merged PR 101: chore(bump): bumped version to 1.0.0')" && released "$R" 1.0.0
merge "$R" feat/a 'Merged PR 102: feat: added a' > /dev/null
merge "$R" feat/b 'Merged PR 103: feat: added b' > /dev/null
run_release "$R" refs/heads/main "$PREVIOUS"
assert_eq "nothing is collected" "" "$BATCHED"
assert_eq "nothing is asked for" "" "$REQUESTS"
assert_true "the step skips with today's message" "grep -q \"Skipping tag creation for prefix '' because no bump commit was detected.\" '$TAG_OUT'"
assert_true "...with no warning" "! grep -q '##\[warning\]' '$EXTRACT_OUT' '$TAG_OUT'"
assert_eq "...and succeeds" "0" "$TAG_EXIT"

echo ""
echo "=== What the walk leaves alone ==="
R="$(new_repo no-tags)" || exit 1
bump "$R" 1.1.0 'Merged PR 101: chore(bump): bumped version to 1.1.0' > /dev/null
merge "$R" feat/a 'Merged PR 102: feat: added a' > /dev/null
run_release "$R" refs/heads/main none
assert_eq "a repository with no version tag at all collects nothing (a first release is unchanged)" "" "$REQUESTS"
assert_true "...and queries no builds" "[[ ! -s '$WORK/stub/builds-url.log' ]]"

R="$(new_repo older-than-newest)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0 'Merged PR 101: chore(bump): bumped version to 1.0.0')" && released "$R" 1.0.0
bump "$R" 1.1.0 'Merged PR 102: chore(bump): bumped version to 1.1.0' > /dev/null
bump "$R" 1.2.0 'Merged PR 103: chore(bump): bumped version to 1.2.0' > /dev/null && released "$R" v1.2.0
merge "$R" feat/a 'Merged PR 104: feat: added a' > /dev/null
run_release "$R" refs/heads/main "$PREVIOUS"
assert_eq "the walk stops at the newest release, in any tag form, and an older untagged bump stays untagged" "" "$REQUESTS"

R="$(new_repo duplicate)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0 'Merged PR 101: chore(bump): bumped version to 1.0.0')" && released "$R" 1.0.0
bump "$R" 1.1.0 'Merged PR 102: chore(bump): bumped version to 1.1.0' chore/bump-1.1.0-first > /dev/null
merge "$R" feat/a 'Merged PR 103: feat: added a' > /dev/null
AGAIN="$(bump "$R" 1.1.0 'Merged PR 104: chore(bump): bumped version to 1.1.0' chore/bump-1.1.0-again)"
merge "$R" feat/b 'Merged PR 105: feat: added b' > /dev/null
run_release "$R" refs/heads/main "$PREVIOUS"
assert_eq "a version bumped twice is tagged once, on its newest bump" "1.1.0@$AGAIN" "$REQUESTS"

R="$(new_repo inner-commit)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0 'Merged PR 101: chore(bump): bumped version to 1.0.0')" && released "$R" 1.0.0
MERGED="$(bump "$R" 1.1.0 'Merged PR 102: chore(bump): bumped version to 1.1.0')"
INNER="$(git -C "$R" rev-parse "$MERGED^2")"
merge "$R" feat/a 'Merged PR 103: feat: added a' > /dev/null
run_release "$R" refs/heads/main "$PREVIOUS"
assert_eq "the merge commit on the branch is tagged, not the bump commit inside the pull request" "1.1.0@$MERGED" "$REQUESTS"
assert_true "...whose message also says chore(bump)" "[[ '$INNER' != '$MERGED' ]] && git -C '$R' log -1 --format=%s '$INNER' | grep -q 'chore(bump)'"

echo ""
echo "=== A fork's four-segment versions: each tagged whole, on its own commit ==="
# given: a fork released as 1.0.0.1, then a bump in each format, the last one at HEAD
R="$(new_repo four-segment)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0.1 'Merged PR 101: chore(bump): bumped version to 1.0.0.1')" && released "$R" 1.0.0.1
FIRST="$(bump "$R" 1.0.0.2 "Merge branch 'chore/bump-1.0.0.2'")"
SECOND="$(bump "$R" 1.0.0.3 'Merge pull request #8 from chore/bump-1.0.0.3 into main')"
HEAD_SHA="$(bump "$R" 1.0.0.4 'Merged PR 104: chore(bump): bumped version to 1.0.0.4')"
# when
run_release "$R" refs/heads/main "$PREVIOUS"
# then
assert_eq "HEAD's version keeps its fourth segment" "1.0.0.4" "$VERSION_SET"
assert_eq "the bumps below HEAD are collected whole, oldest first" "1.0.0.2=$FIRST 1.0.0.3=$SECOND" "$BATCHED"
assert_eq "three tags, each on its own commit, and never the three-segment 1.0.0" \
  "1.0.0.2@$FIRST 1.0.0.3@$SECOND 1.0.0.4@$HEAD_SHA" "$REQUESTS"
assert_true "each tag carries its own version's notes" \
  "notes_of 1 | grep -q 'notes for 1.0.0.2' && ! notes_of 1 | grep -q 'notes for 1.0.0.3' && notes_of 3 | grep -q 'notes for 1.0.0.4'"

# given: the dash form, released as 1.0.1-1, with a branch-merge bump to 1.0.1-2 below HEAD
R="$(new_repo four-segment-dash)" || exit 1
PREVIOUS="$(bump "$R" 1.0.1-1 'Merged PR 101: chore(bump): bumped version to 1.0.1-1')" && released "$R" 1.0.1-1
BUMP_SHA="$(bump "$R" 1.0.1-2 "Merge branch 'chore/bump-1.0.1-2'")"
merge "$R" feat/a 'Merged PR 103: feat: added a' > /dev/null
# when
run_release "$R" refs/heads/main "$PREVIOUS"
# then
assert_eq "a dash four-segment bump below HEAD is tagged whole, on its own commit" "1.0.1-2@$BUMP_SHA" "$REQUESTS"

# given: an untagged four-segment bump older than the newest release
R="$(new_repo four-segment-older)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0.1 'Merged PR 101: chore(bump): bumped version to 1.0.0.1')" && released "$R" 1.0.0.1
bump "$R" 1.0.0.2 'Merged PR 102: chore(bump): bumped version to 1.0.0.2' > /dev/null
bump "$R" 1.0.0.3 'Merged PR 103: chore(bump): bumped version to 1.0.0.3' > /dev/null && released "$R" 1.0.0.3
merge "$R" feat/a 'Merged PR 104: feat: added a' > /dev/null
# when
run_release "$R" refs/heads/main "$PREVIOUS"
# then
assert_eq "the walk stops at the newest four-segment release, and an older untagged bump stays untagged" "" "$REQUESTS"

echo ""
echo "=== Untagged bumps that earlier runs built stay untagged when the job is added ==="
# given: a fork whose newest tag is 1.0.0.1, two later bumps that no run tagged (each built by a
# CI run of its own, before the job existed), and the merge that adds the release job on top
R="$(new_repo job-added)" || exit 1
bump "$R" 1.0.0.1 'Merged PR 101: chore(bump): bumped version to 1.0.0.1' > /dev/null && released "$R" 1.0.0.1
bump "$R" 1.0.0.2 'Merged PR 102: chore(bump): bumped version to 1.0.0.2' > /dev/null
PREVIOUS="$(bump "$R" 1.0.0.3 'Merged PR 103: chore(bump): bumped version to 1.0.0.3')"
merge "$R" chore/release-job 'Merged PR 104: chore: added the release job' > /dev/null
# when: the job's first run, the CI run before it having built the newer of the two bumps
run_release "$R" refs/heads/main "$PREVIOUS"
# then
assert_eq "HEAD is not a bump" "true" "$SKIP"
assert_eq "neither untagged bump is collected" "" "$BATCHED"
assert_eq "...nothing is asked for" "" "$REQUESTS"
assert_true "...with no warning" "! grep -q '##\[warning\]' '$EXTRACT_OUT'"

echo ""
echo "=== A bump named only in a merge's description is not a bump ==="
# given: a released 1.0.0 and a real bump to 1.1.0 whose merge carries a description, then a
# feature merge whose pull request description reads like a bump to 1.2.0, and at HEAD one whose
# description quotes a bump branch merge to 1.3.0
R="$(new_repo description-only)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0 'Merged PR 101: chore(bump): bumped version to 1.0.0')" && released "$R" 1.0.0
BUMP_SHA="$(bump "$R" 1.1.0 $'Merged PR 102: chore(bump): bumped version to 1.1.0\n\nBumped the version.')"
merge "$R" feat/a $'Merged PR 103: feat: added a\n\nchore(bump): bumped version to 1.2.0' > /dev/null
merge "$R" feat/b $'Merged PR 104: feat: added b\n\nMerge branch \'chore/bump-1.3.0\'' > /dev/null
# when: the run on main reads HEAD and walks below it
run_release "$R" refs/heads/main "$PREVIOUS"
# then: only the subjects count -- HEAD is no bump, and the walk passes the feature merge by
assert_eq "HEAD, whose description quotes a bump, is not a bump" "true:" "$SKIP:$VERSION_SET"
assert_eq "only the real bump below HEAD is collected" "1.1.0=$BUMP_SHA" "$BATCHED"
assert_eq "...and tagged, on its own commit" "1.1.0@$BUMP_SHA" "$REQUESTS"
assert_eq "...and both steps succeed" "0 0" "$EXTRACT_EXIT $TAG_EXIT"

echo ""
echo "=== A fork with a branch and a changelog of its own ==="
# given: a fork released from `custom`, whose notes are in CHANGELOG_FORK.md beside the upstream
# project's CHANGELOG.md, with a bump below HEAD and one at HEAD
CHANGELOG='CHANGELOG_FORK.md'
R="$(new_repo fork)" || exit 1
printf '# Changelog\n\n## [Unreleased]\n\n## [9.9.9] - 2026-01-01\n\n- notes of the upstream project\n' > "$R/CHANGELOG.md"
git -C "$R" add CHANGELOG.md && git -C "$R" commit -q -m 'docs: released 9.9.9'
PREVIOUS="$(bump "$R" 1.0.0.1 'Merged PR 101: chore(bump): bumped version to 1.0.0.1')" && released "$R" 1.0.0.1
FIRST="$(bump "$R" 1.0.0.2 'Merge pull request 102 from chore/bump-1.0.0.2 into custom')"
SECOND="$(bump "$R" 1.0.0.3 'Merge pull request 103 from chore/bump-1.0.0.3 into custom')"
# when
run_release "$R" refs/heads/custom "$PREVIOUS"
# then
assert_eq "both bumps are tagged, each on its own commit" "1.0.0.2@$FIRST 1.0.0.3@$SECOND" "$REQUESTS"
assert_eq "the notes are the fork's, below HEAD and at HEAD" "- notes for 1.0.0.2 - notes for 1.0.0.3" \
  "$(for n in 1 2; do notes_of "$n" | grep .; done | paste -sd' ')"
CHANGELOG='CHANGELOG.md'

echo ""
echo "=== A clone of the last commits only ==="
# given: two bumps since the previous run, cloned with every tag at a depth that reaches it (3) and
# at one that does not (2)
R="$(new_repo large-history)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0 'Merged PR 101: chore(bump): bumped version to 1.0.0')" && released "$R" 1.0.0
FIRST="$(bump "$R" 1.1.0 'Merged PR 102: chore(bump): bumped version to 1.1.0')"
SECOND="$(bump "$R" 1.2.0 'Merged PR 103: chore(bump): bumped version to 1.2.0')"
for DEPTH in 2 3; do
  git init -q "$WORK/repos/depth-$DEPTH" \
    && git -C "$WORK/repos/depth-$DEPTH" fetch -q --tags --depth="$DEPTH" "file://$R" main \
    && git -C "$WORK/repos/depth-$DEPTH" checkout -q --detach FETCH_HEAD || exit 1
done
# when
run_release "$WORK/repos/depth-3" refs/heads/main "$PREVIOUS"
# then
assert_eq "deep enough: both bumps are tagged, each on its own commit" "1.1.0@$FIRST 1.2.0@$SECOND" "$REQUESTS"
# when
run_release "$WORK/repos/depth-2" refs/heads/main "$PREVIOUS"
# then
assert_eq "too shallow: only the bump at HEAD is tagged" "1.2.0@$SECOND" "$REQUESTS"
assert_true "...and a warning names the one left out" \
  "grep '^##\[warning\]' '$EXTRACT_OUT' | grep -qF '1.1.0=$FIRST'"

echo ""
echo "=== Failures stay loud, and messages stay out of the log ==="
R="$(new_repo failure)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0 'Merged PR 101: chore(bump): bumped version to 1.0.0')" && released "$R" 1.0.0
FIRST="$(bump "$R" 1.1.0 'Merged PR 102: chore(bump): bumped version to 1.1.0')"
bump "$R" 1.2.0 'Merged PR 103: chore(bump): bumped version to 1.2.0' > /dev/null
CURL_STUB_STATUS=500 run_release "$R" refs/heads/main "$PREVIOUS"
assert_true "a tag the API keeps refusing fails the step" "[[ '$TAG_EXIT' -ne 0 ]]"
assert_eq "...after its retries, before HEAD's tag is asked for" \
  "1.1.0@$FIRST 1.1.0@$FIRST 1.1.0@$FIRST 1.1.0@$FIRST 1.1.0@$FIRST" "$REQUESTS"

R="$(new_repo injection)" || exit 1
PREVIOUS="$(bump "$R" 1.0.0 'Merged PR 101: chore(bump): bumped version to 1.0.0')" && released "$R" 1.0.0
bump "$R" 1.1.0 'Merged PR 102: chore(bump): bumped version to 1.1.0' > /dev/null
merge "$R" feat/a $'Merged PR 103: feat: added a\n\n##vso[task.setvariable variable=INJECTED]boom' > /dev/null
merge "$R" feat/b 'Merged PR 104: feat: added b' > /dev/null
run_release "$R" refs/heads/main "$PREVIOUS"
assert_eq "the walk itself succeeds" "0" "$EXTRACT_EXIT"
assert_true "no commit message the walk reads reaches the log" "! grep -q 'variable=INJECTED' '$EXTRACT_OUT' '$TAG_OUT'"

echo ""
echo "Passed: $TESTS_PASSED, Failed: $TESTS_FAILED"
[[ "$TESTS_FAILED" -eq 0 ]]
