#!/usr/bin/env sh

# Refuse to deploy a commit that has not passed the checks the project treats as
# its quality gate.
#
# This exists because of a hole that opens in a very common pipeline shape. A
# repository that runs its expensive jobs on `main` and then releases by tagging
# usually skips those jobs on the tag -- the commit is the same one that already
# passed, so repeating twenty minutes of linting and scanning buys nothing. The
# saving is real, but it rests on a premise nothing enforces: a tag can be cut
# from any commit, including one that never reached the default branch or one
# that landed red. Worse, a delivery job that `needs:` those skipped jobs still
# runs, because GitHub counts a skipped dependency as satisfied. The result is a
# release built and deployed with no gate at all, and nothing in the run looks
# wrong.
#
# Check runs are recorded against the COMMIT, not against the ref that triggered
# them, so the verdict from the default-branch push is still readable when the
# tag is pushed. Asserting it costs one API call and pins the exact commit --
# strictly more than re-running the suite on the tag would prove, for none of
# the time.
#
# A BRANCH run that hands over its `needs` context is decided from those jobs
# instead, without reading check runs at all -- see REQUIRE_CHECKS_NEEDS below.
#
# A TAG run also needs its commit to be on the default branch.
#
# A ROLLBACK asked for on purpose may lean on the tag's own release for a check
# whose run is gone -- see REQUIRE_CHECKS_ALLOW_ROLLBACK below.
#
# GitHub-only by nature: check runs are a GitHub concept. GitLab and Azure
# DevOps expose the equivalent through their own pipeline-status APIs, and a
# sibling script can be added here when a consumer needs one.

if [ -z "$SCRIPTS_DIR" ]; then
  SCRIPTS_DIR="$(echo "$(dirname "$(realpath "$0")")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi
TOOL_NAME="require-checks" . "$SCRIPTS_DIR/global/scripts/shared/cleanup.sh"
. "$SCRIPTS_DIR/global/scripts/deploy/common.sh"
. "$SCRIPTS_DIR/global/scripts/shared/github-api.sh"

deploy_require_env "REQUIRE_CHECKS_NAMES" \
  "Newline-separated check-run names that must have succeeded, e.g. the delivery job's own \`needs:\` list."

REQUIRE_CHECKS_COMMIT="${REQUIRE_CHECKS_COMMIT:-${GITHUB_SHA:-}}"
REQUIRE_CHECKS_REPOSITORY="${REQUIRE_CHECKS_REPOSITORY:-${GITHUB_REPOSITORY:-}}"

deploy_require_env "REQUIRE_CHECKS_COMMIT" \
  "The commit to verify. Defaults to GITHUB_SHA inside GitHub Actions."
deploy_require_env "REQUIRE_CHECKS_REPOSITORY" \
  "The owner/repo to query. Defaults to GITHUB_REPOSITORY inside GitHub Actions."

# ON A BRANCH RUN, THE JOBS THIS DEPLOYMENT NEEDS ARE THE VERDICT, NOT THE CHECK
# RUNS. There the required checks are jobs of this same run, and the deployment
# job cannot start until every job it `needs:` has finished, so `toJSON(needs)`
# -- passed in as REQUIRE_CHECKS_NEEDS -- carries their results from the same
# scheduler that started this job. A check run is a second record of each of
# those jobs, written separately, and it can lag behind them or never arrive:
# during a GitHub Actions incident (githubstatus.com, 2026-10-22, "Incident with
# Actions Results") a CodeQL job finished, the job waiting on it started seven
# seconds later, and its check run still read `in_progress` almost an hour on.
# Read through the check runs that was a pending required check, and this gate
# refused a deploy whose every check had passed.
#
# Every result must be `success`. A reusable workflow reports `success` when some
# of its jobs were skipped and the rest passed, and `cancelled` when one of them
# was cancelled (both read off public runs that print `toJSON(needs)`), so
# `success` is the one value saying nothing failed and nothing was cut short.
#
# Only on a branch, and only for this run's own commit and repository. On a tag
# the checks are SKIPPED while the delivery job still runs, so the workflow
# holding them reports `success` all the same -- the hole this gate exists for --
# and a tag reads the check runs the default-branch push left. A commit or a
# repository other than this run's is not covered by this run's jobs at all. Any
# ref type but `branch`, an unknown one included, reads check runs, and so does a
# caller that passes no `needs`, which keeps a hand-written deploy job as it was.
REQUIRE_CHECKS_NEEDS="${REQUIRE_CHECKS_NEEDS:-}"
REQUIRE_CHECKS_REF_TYPE="${REQUIRE_CHECKS_REF_TYPE:-${GITHUB_REF_TYPE:-}}"
RC_FROM_NEEDS='false'
if [ -n "$REQUIRE_CHECKS_NEEDS" ]; then
  if [ "$REQUIRE_CHECKS_REF_TYPE" != 'branch' ]; then
    echo "A '${REQUIRE_CHECKS_REF_TYPE:-unknown}' run, not a branch run: the jobs it needs prove nothing here, so check runs decide."
  elif [ "$REQUIRE_CHECKS_COMMIT" != "${GITHUB_SHA:-}" ]; then
    echo "Verifying $REQUIRE_CHECKS_COMMIT, not this run's own commit: the jobs it needs do not cover it, so check runs decide."
  elif [ "$REQUIRE_CHECKS_REPOSITORY" != "${GITHUB_REPOSITORY:-}" ]; then
    echo "Verifying $REQUIRE_CHECKS_REPOSITORY, not this run's repository: the jobs it needs do not cover it, so check runs decide."
  else
    RC_FROM_NEEDS='true'
  fi
fi

# A ROLLBACK USUALLY COMES AFTER THE CHECK RUNS ARE GONE. GitHub deletes them when
# the repository's Actions retention ends (since 2026-10-01), and a repository may
# keep them for days only. The tag's own run still records every check it does not
# repeat, as `skipped`, and with no `success` beside it this gate refused the one
# deployment that cannot wait for a new release.
#
# The release is still there. In the deployment workflows here it is cut on the
# default branch alone, once the workflow its job `needs:` has succeeded, and a
# release GitHub marked immutable locks its tag to that commit. So when a rollback
# is asked for, an immutable release that the repository's own workflow cut, on the
# very commit this run deploys, may stand in for a check recorded as `skipped` and
# as nothing else.
#
# IT DOES NOT PROVE EVERY REQUIRED CHECK, only those that BLOCK that workflow. A
# job that only reports, with a job-level `continue-on-error`, cannot stop a
# release. `security > sca:yarn-audit` is one, and a caller may require it here
# precisely to make it block. This gate then refused that release its own
# deployment, but once the check runs are gone nothing a tag's token can read tells
# it from any other. Nor does a release prove a check that runs outside that
# workflow, or one the default branch skipped too. So the acceptance below names
# every check the release stood in for, and warns. Rolling back only to a release
# that has already run in production makes the difference moot: this gate read the
# checks themselves when it first did.
#
# Only for this run's own tag, commit and repository, as with `needs` above: the
# release says nothing about any other. Without the variable nothing here changes.
RC_RELEASE_TAG=''
if deploy_is_truthy "${REQUIRE_CHECKS_ALLOW_ROLLBACK:-}"; then
  if [ "$REQUIRE_CHECKS_REF_TYPE" != 'tag' ] || [ -z "${GITHUB_REF_NAME:-}" ]; then
    echo "A rollback was asked for on a '${REQUIRE_CHECKS_REF_TYPE:-unknown}' run, which has no tag of its own, so no release can stand in for a check."
  elif [ "$REQUIRE_CHECKS_COMMIT" != "${GITHUB_SHA:-}" ]; then
    echo "A rollback was asked for, but $REQUIRE_CHECKS_COMMIT is not this run's own commit, so no release can stand in for a check."
  elif [ "$REQUIRE_CHECKS_REPOSITORY" != "${GITHUB_REPOSITORY:-}" ]; then
    echo "A rollback was asked for, but $REQUIRE_CHECKS_REPOSITORY is not this run's repository, so no release can stand in for a check."
  else
    RC_RELEASE_TAG="$GITHUB_REF_NAME"
  fi
fi

# A dry run resolves what would be asserted without calling the API, matching
# every other script in this family and keeping the validation harness offline.
if deploy_is_dry_run; then
  if [ "$RC_FROM_NEEDS" = 'true' ]; then
    echo "DRY RUN: would require every job this deployment needs to have finished 'success' on $REQUIRE_CHECKS_COMMIT, reading no check runs."
    exit 0
  fi
  echo "DRY RUN: would require these checks on $REQUIRE_CHECKS_COMMIT:"
  printf '%s\n' "$REQUIRE_CHECKS_NAMES" | while IFS= read -r _rc_name; do
    [ -n "$_rc_name" ] && echo "  - $_rc_name"
  done
  if [ -n "$RC_RELEASE_TAG" ]; then
    echo "DRY RUN: would read whether the release of '$RC_RELEASE_TAG' can stand in for any of them recorded as skipped alone."
  fi
  exit 0
fi

# Below the dry-run exit on purpose. A dry run reaches its verdict without
# calling the API or reading any JSON, so demanding these binaries first would
# make the hermetic path depend on tools it never uses -- and fail on a runner
# that has neither. `deploy_npm_cli` skips its own installation on a dry run for
# the same reason.
if ! command -v jq > /dev/null 2>&1; then
  echo "ERROR: 'jq' is required to read check runs and job results but is not installed." >&2
  exit 1
fi

# Decided before a transport is even chosen, so a branch deploy needs neither
# `gh` nor `curl` and does not depend on the API it no longer reads.
if [ "$RC_FROM_NEEDS" = 'true' ]; then
  # Projected to `{job, result}` before it is written, because the report
  # directory is published as an artifact and a job's outputs do not belong in
  # it. Anything that is not a non-empty object fails here: an empty `needs`
  # would make "every dependency succeeded" vacuously true.
  NEEDS_FILE="$REPORT_PATH/needs.json"
  if ! printf '%s' "$REQUIRE_CHECKS_NEEDS" | jq \
    'if type == "object" and length > 0
     then [to_entries[] | {job: .key, result: (.value.result // "none")}]
     else error("not a needs context") end' > "$NEEDS_FILE" 2> /dev/null; then
    rm -f "$NEEDS_FILE"
    echo "ERROR: REQUIRE_CHECKS_NEEDS is not the needs context of a job that has dependencies." >&2
    echo "Pass toJSON(needs) from a job that declares needs:, or pass nothing to read check runs instead." >&2
    exit 1
  fi

  echo "Branch run on its own commit: deciding from the jobs this deployment needs, not from check runs."
  # Job ids hold no spaces, so a space separates the two fields. Counted with
  # `for` rather than `while read` for the reason given at the check-run loop
  # below: a pipeline would count in a subshell and forget the total. `set -f`
  # keeps an entry from being expanded as a filename pattern on its way in.
  RC_SEEN=0
  RC_BAD=0
  OLD_IFS="$IFS"
  IFS='
'
  set -f
  for _rc_entry in $(jq -r '.[] | "\(.job) \(.result)"' "$NEEDS_FILE"); do
    RC_SEEN=$((RC_SEEN + 1))
    _rc_job="${_rc_entry%% *}"
    _rc_result="${_rc_entry#* }"
    if [ "$_rc_result" = 'success' ]; then
      echo "OK: '$_rc_job' finished 'success'"
    else
      echo "ERROR: '$_rc_job' finished '$_rc_result', not 'success'." >&2
      RC_BAD=$((RC_BAD + 1))
    fi
  done
  set +f
  IFS="$OLD_IFS"

  # `RC_SEEN` is a belt: the fold above already refused an empty object, and a
  # gate whose failure mode would be approval does not get to rely on that.
  if [ "$RC_SEEN" -eq 0 ] || [ "$RC_BAD" -ne 0 ]; then
    echo "ERROR: this run has not shown that the checks passed for $REQUIRE_CHECKS_COMMIT." >&2
    echo "Re-run the jobs that did not finish 'success'." >&2
    exit 1
  fi

  echo "Every job this deployment needs finished 'success' for $REQUIRE_CHECKS_COMMIT, and on a branch the required checks run inside them."
  exit 0
fi

# `gh` is PREFERRED, not required. It ships on GitHub-hosted runners and on
# almost no self-hosted one, and this was the only script in the deploy family
# that needed it -- `render/run.sh` already reaches the same kind of API with
# `curl` and `jq`, so the fallback below adds no assumption the family did not
# already make. A consumer on a self-hosted runner otherwise fails at the FIRST
# step of its deployment, with a message about a CLI it has no reason to have
# installed, after the whole pipeline has already passed.
if command -v gh > /dev/null 2>&1; then
  RC_TRANSPORT='gh'
elif command -v curl > /dev/null 2>&1; then
  RC_TRANSPORT='curl'
else
  echo "ERROR: reading check runs needs either 'gh' or 'curl', and neither is installed." >&2
  exit 1
fi

# A TAG DEPLOYS ONLY WHAT THE DEFAULT BRANCH HOLDS. Check runs belong to a commit, whichever run
# recorded them, so the head of a pull request nobody merged can have every required check green, and
# a tag on it would reach production without a review. `HEAD` is GitHub's own name for the default
# branch, and seen from there a commit it holds is `identical` or `behind`. A rollback is asked too:
# its tag is no safer for being old. An answer that cannot be read is a refusal.
if [ "$REQUIRE_CHECKS_REF_TYPE" = 'tag' ] && [ "$REQUIRE_CHECKS_COMMIT" = "${GITHUB_SHA:-}" ] \
  && [ "$REQUIRE_CHECKS_REPOSITORY" = "${GITHUB_REPOSITORY:-}" ]; then
  _rc_compare="repos/$REQUIRE_CHECKS_REPOSITORY/compare/HEAD...$REQUIRE_CHECKS_COMMIT?per_page=1"
  if [ "$RC_TRANSPORT" = 'gh' ]; then
    _rc_place="$(gh api "$_rc_compare" --jq '.status')" || _rc_place=''
  else
    COMPARE_FILE="$REPORT_PATH/compare.json"
    _rc_code="$(GH_TOKEN="$(printf '%s' "${GH_TOKEN:-${GITHUB_TOKEN:-}}")" \
      github_api GET "${GITHUB_API_URL:-https://api.github.com}/$_rc_compare" "$COMPARE_FILE")"
    _rc_place=''
    [ "$_rc_code" = '200' ] && _rc_place="$(jq -r '.status? // empty' "$COMPARE_FILE" 2> /dev/null)"
    # The report directory is published, and the answer holds commits and their authors.
    rm -f "$COMPARE_FILE" "$COMPARE_FILE.err"
  fi
  case "$_rc_place" in
    identical | behind) ;;
    ahead | diverged)
      echo "ERROR: the default branch does not hold $REQUIRE_CHECKS_COMMIT, so this tag is not deployed, whatever its checks say." >&2
      echo "Merge the commit first, then tag the default branch." >&2
      exit 1
      ;;
    *)
      echo "ERROR: could not read whether the default branch holds $REQUIRE_CHECKS_COMMIT, so this tag is not deployed." >&2
      echo "The job needs 'contents: read' and a token that can see this repository. If it has both, re-run the job." >&2
      exit 1
      ;;
  esac
fi

# `cleanup.sh` re-exports REPORT_PATH as the tool's own subdirectory, so the
# tool name must NOT be repeated here.
CHECKS_FILE="$REPORT_PATH/check-runs.json"

# Both transports emit the same thing: one `{name, conclusion}` object per line,
# which `jq -s` then collects into the array everything below reads. Keeping the
# shapes identical is what lets the matching logic -- the part that has actually
# been wrong before -- stay transport-agnostic and be tested once.
rc_fetch_with_gh() {
  gh api --paginate \
    "repos/$REQUIRE_CHECKS_REPOSITORY/commits/$REQUIRE_CHECKS_COMMIT/check-runs" \
    --jq '.check_runs[] | {name, conclusion}'
}

# Paginated by hand because the REST endpoint has no cursor worth following
# here: a page shorter than the limit is the last one. Capped so a malformed
# response cannot spin forever.
rc_fetch_with_curl() {
  # Read through a command substitution, which drops a newline at the end: a secret
  # pasted with one would end the line of configuration the token goes in on below,
  # in the middle of its quotes, and curl would refuse the file.
  _rc_token="$(printf '%s' "${GH_TOKEN:-${GITHUB_TOKEN:-}}")"
  if [ -z "$_rc_token" ]; then
    echo "ERROR: no token available. Set GH_TOKEN (the composite action passes it)." >&2
    return 1
  fi
  _rc_api="${GITHUB_API_URL:-https://api.github.com}"
  _rc_page=1
  while [ "$_rc_page" -le 20 ]; do
    # `--location`, because a repository or an organisation that has been RENAMED
    # answers **301**, not 404, and the body of that redirect is a `message`
    # object rather than a page of check runs. `-f` does not catch it -- it fails
    # on 4xx and 5xx only -- so without this the redirect body was parsed as the
    # answer, `.check_runs` read as null, `length` answered 0, and the gate
    # reported every required check as missing. That is the exact opposite of
    # what happened: a fully green commit refused by a deploy whose log blames
    # the tests. `github.repository` is resolved when the run is CREATED, so a
    # rename between that moment and the deployment job reaching this script is
    # enough, and the deploy is the last job in the run.
    #
    # `--proto '=https' --proto-redir '=https'`, because following a redirect is
    # only safe if it cannot be followed into plain HTTP with the bearer token
    # attached. curl already drops the Authorization header when a redirect
    # crosses to another HOST; the scheme is the half it would otherwise keep.
    #
    # The token goes in on stdin, as a line of curl configuration, and never on
    # argv: any user of the machine can read that for as long as the request runs,
    # and a runner with no `gh` is a self-hosted one. `printf` is the shell's own,
    # so it is no process whose argv could be read either.
    _rc_body="$(printf 'header = "Authorization: Bearer %s"\n' "$_rc_token" | curl -sS -f -L \
      --config - \
      --proto '=https' --proto-redir '=https' \
      -H 'Accept: application/vnd.github+json' \
      -H 'X-GitHub-Api-Version: 2022-11-28' \
      "$_rc_api/repos/$REQUIRE_CHECKS_REPOSITORY/commits/$REQUIRE_CHECKS_COMMIT/check-runs?per_page=100&page=$_rc_page")" \
      || return 1

    # An answer that is not a check-run page is a MISCONFIGURATION, and it must
    # never be readable as "this commit has no checks": those are opposite
    # verdicts, only one of them is the repository's fault, and the second is the
    # one somebody would spend an afternoon re-running green jobs over. Anything
    # without a `check_runs` ARRAY is refused here rather than folded into an
    # empty list -- a redirect body, an error envelope, an HTML error page from a
    # proxy, or a truncated response all land in this branch.
    if [ "$(printf '%s' "$_rc_body" \
      | jq -r 'if type == "object" and (.check_runs | type) == "array"
               then "page" else "other" end' 2> /dev/null)" != 'page' ]; then
      # What the answer SAID, by whatever route can still say it. `jq` produces
      # nothing at all when the body is not JSON -- an HTML error page from a
      # proxy or a gateway, which is the case this guard most needs to be legible
      # for -- and its stderr is suppressed here, so reading `.message` alone
      # leaves the line as `It said:` with nothing after it. The raw first line is
      # the fallback: long enough to recognise `502 Bad Gateway`, truncated so a
      # whole error page cannot be pasted into a job log.
      _rc_said="$(printf '%s' "$_rc_body" | jq -r '.message? // empty' 2> /dev/null)"
      if [ -z "$_rc_said" ]; then
        _rc_said="$(printf '%s' "$_rc_body" | tr '\n\r\t' '   ' | sed -n '1s/\(.\{0,200\}\).*/\1/p')"
      fi
      [ -z "$_rc_said" ] && _rc_said='the response was empty'

      echo "ERROR: $_rc_api did not answer a check-run page for $REQUIRE_CHECKS_REPOSITORY@$REQUIRE_CHECKS_COMMIT." >&2
      echo "It said: $_rc_said" >&2
      echo "Check that REQUIRE_CHECKS_REPOSITORY still names this repository -- a renamed owner or repo answers a redirect here." >&2
      return 1
    fi

    printf '%s' "$_rc_body" | jq -c '.check_runs[] | {name, conclusion}'
    _rc_count="$(printf '%s' "$_rc_body" | jq -r '.check_runs | length')"
    [ "$_rc_count" -lt 100 ] && break
    _rc_page=$((_rc_page + 1))
  done
  unset _rc_token _rc_api _rc_page _rc_body _rc_count _rc_said
}

# Collected to a file and THEN folded into an array, rather than piped straight
# into `jq -s`. A pipeline reports the status of its RIGHT-hand side, and `jq -s`
# succeeds on empty input by answering `[]` -- so every refusal the fetch
# function raises was discarded, the gate carried on with an empty list, and a
# missing token or an unreadable repository surfaced as "no successful check",
# i.e. as a commit that had failed rather than as a job that was misconfigured.
# `pipefail` is not POSIX, so the pipeline is what has to go.
RAW_FILE="$REPORT_PATH/check-runs.jsonl"
echo "Reading check runs through '$RC_TRANSPORT'."
if ! "rc_fetch_with_$RC_TRANSPORT" > "$RAW_FILE"; then
  echo "ERROR: failed to read check runs for $REQUIRE_CHECKS_COMMIT." >&2
  echo "The job needs 'checks: read' permission and a token that can see this repository." >&2
  exit 1
fi
# CHECKED, and this is the one place in the script where an unchecked command
# would be worst. `jq -s` truncates its target before it fails, so a stream it
# cannot assemble leaves `$CHECKS_FILE` EMPTY -- and an empty file does not make
# the gate refuse, it makes the gate PASS: `jq ... | length` prints nothing, the
# per-name test becomes `[ "" -eq 0 ]`, POSIX `sh` answers "Illegal number" with
# status 2, and `if` reads that as false and takes the `else` branch, which is
# the one that prints `OK`. Every required check reported as passing, on a commit
# whose check runs were never read. A deploy gate is allowed to be wrong in one
# direction only.
if ! jq -s '.' < "$RAW_FILE" > "$CHECKS_FILE"; then
  echo "ERROR: the check runs read from $REQUIRE_CHECKS_REPOSITORY could not be assembled into an array." >&2
  echo "The transport answered, but not in the one-object-per-line shape both transports emit." >&2
  rm -f "$RAW_FILE"
  exit 1
fi
rm -f "$RAW_FILE"

echo "Check runs recorded against $REQUIRE_CHECKS_COMMIT:"
jq -r '.[] | "  \(.conclusion // "pending")\t\(.name)"' "$CHECKS_FILE"

# Whether a required check is recorded, and as `skipped` every time. That is how a
# tag's own run records a check it does not repeat, so it is what is left once the
# default branch's run of it is gone. Anything else is not the release's to answer
# for: a failure, a cancellation and a pending run are verdicts of their own, and a
# name with no record at all is one nobody checked. Matched as the loop below
# matches.
#
# A job whose name holds an expression reads as one nobody checked: GitHub records a
# skipped job without evaluating its name, so `tests > test:race` is on record as
# `tests > test:${{ inputs.extra_test_name }}`. A rollback that requires such a name
# is refused. Taking the expression for a wildcard would accept a mistyped name too.
rc_skipped_alone() {
  _rc_required="$1"
  [ "$(jq -r --arg n "$_rc_required" \
    '[.[] | select(.name == $n or (.name | endswith(" / " + $n)))]
     | if length > 0 and all(.[]; .conclusion == "skipped") then "yes" else "no" end' "$CHECKS_FILE")" = 'yes' ]
}

# What to do about a release that does not qualify. A refusal over one that could
# not be READ says nothing of the kind: releasing again cures no outage.
RC_INSTEAD='Revert on the default branch and release again instead: a new release has check runs of its own.'

# Prints `ok` when the release of $RC_RELEASE_TAG may stand in for a check, and
# otherwise why it may not. The caller compares with that one word, because silence
# is not a yes: `jq` prints nothing and exits 0 on an empty answer.
rc_release_verdict() {
  # Without the newline a pasted secret ends in, as in `rc_fetch_with_curl`.
  GH_TOKEN="$(printf '%s' "${GH_TOKEN:-${GITHUB_TOKEN:-}}")"
  if [ -z "$GH_TOKEN" ]; then
    echo "there is no token to read it with. Set GH_TOKEN (the composite action passes it)"
    return
  fi
  if ! command -v curl > /dev/null 2>&1; then
    echo "reading it needs 'curl', which is not installed"
    return
  fi

  _rc_repo="${GITHUB_API_URL:-https://api.github.com}/repos/$REQUIRE_CHECKS_REPOSITORY"
  _rc_tag="$(github_api_tag_path "$RC_RELEASE_TAG")"
  _rc_status="$(github_api GET "$_rc_repo/releases/tags/$_rc_tag" "$RELEASE_FILE")"
  case "$_rc_status" in
    200)
      # `-s`, and one document exactly: a release followed by anything else is not one.
      # GitHub names who CREATED a release, not who published it, so a draft a workflow
      # left behind qualifies whoever publishes it. Its tag was pushed before it, on the
      # commit that passed, and `rc_tag_verdict` holds this run to that commit.
      _rc_why="$(jq -rs --arg tag "$RC_RELEASE_TAG" --arg bot 'github-actions[bot]' --arg instead "$RC_INSTEAD" '
        if length != 1 or (.[0] | type != "object" or (has("tag_name") | not)) then empty
        else .[0]
          | if .tag_name != $tag then "GitHub answered with the release of another tag, \(.tag_name | tojson)"
            elif .draft != false then "it is a draft, so it was never published"
            elif .immutable != true then "it is not immutable, so its tag may have moved since it was published"
            elif .author.login != $bot then "it was cut by \(.author.login | tojson), not by a workflow of this repository (\($bot))"
            else "ok" end
          | if . == "ok" then . else "\(.). \($instead)" end
        end' "$RELEASE_FILE" 2> /dev/null)"
      if [ "$_rc_why" = 'ok' ]; then
        rc_tag_verdict "$_rc_repo/commits/refs/tags/$_rc_tag"
      else
        printf '%s\n' "${_rc_why:-GitHub answered HTTP 200, but not with a release. It said: $(github_api_excerpt "$RELEASE_FILE")}"
      fi
      ;;
    404)
      echo "the tag has no published release, or none this token may see (the job needs 'contents: read'). $RC_INSTEAD"
      ;;
    401 | 403)
      printf '%s\n' "the token may not read it (HTTP $_rc_status); the job needs 'contents: read'. GitHub said: $(github_api_excerpt "$RELEASE_FILE")"
      ;;
    30*)
      echo "GitHub answered with a redirect (HTTP $_rc_status), which is what a renamed repository gets. Dispatch the workflow again"
      ;;
    *)
      printf '%s\n' "it could not be read (HTTP $_rc_status), so re-run the job. GitHub said: $(github_api_excerpt "$RELEASE_FILE")"
      ;;
  esac
}

# Prints `ok` when the tag is on the commit this run deploys, and otherwise what is
# wrong. THE RELEASE IS THE TAG'S, NOT THIS RUN'S: a re-run keeps the commit its run
# was created with, so one created before the tag was deleted and cut again would
# deploy the old commit on the strength of the new release. An immutable release
# locks its tag, so the commit read here is the one it was cut on.
#
# `refs/tags/`, because `commits/tags/<tag>` answers 422 for an annotated tag.
rc_tag_verdict() {
  _rc_status="$(github_api GET "$1" "$RELEASE_FILE.commit")"
  _rc_commit=''
  if [ "$_rc_status" = '200' ]; then
    _rc_commit="$(jq -rs 'if length == 1 then .[0] | objects | .sha | strings else empty end' \
      "$RELEASE_FILE.commit" 2> /dev/null)"
  fi
  if [ -z "$_rc_commit" ]; then
    printf '%s\n' "the commit its tag is on could not be read (HTTP $_rc_status), so re-run the job. GitHub said: $(github_api_excerpt "$RELEASE_FILE.commit")"
  elif [ "$_rc_commit" != "$REQUIRE_CHECKS_COMMIT" ]; then
    printf '%s\n' "its tag is on $_rc_commit, not on this run's $REQUIRE_CHECKS_COMMIT, so the tag was cut again after this run was created. Dispatch the workflow again instead of re-running it"
  else
    echo 'ok'
  fi
}

# Each name is required to have SUCCEEDED, rather than the whole commit being
# required to carry no failure. The negative form is wrong twice over: every
# workflow attaches its runs to the same commit, so an unrelated keep-alive ping
# would trip it, and a failed deploy from an earlier attempt would make the gate
# permanently refuse to retry the very deploy it guards. It is also too weak on
# its own, because a commit nobody ever tested carries no failures either.
#
# Split on newline with `for` rather than piping into `while read`: a pipeline
# runs its right-hand side in a subshell, so the counter would be incremented in
# a process that exits before it can be read, and every missing check would be
# forgotten by the time the total is tested.
NAMED=0
MISSING=0
SKIPPED=0
SKIPPED_NAMES=''
OLD_IFS="$IFS"
IFS='
'
for REQUIRED in $REQUIRE_CHECKS_NAMES; do
  [ -z "$REQUIRED" ] && continue
  NAMED=$((NAMED + 1))
  # Exact match first, then a SUFFIX match on the ` / `-delimited path.
  #
  # GitHub composes a check's name from the calling job and the called workflow's
  # job, so a stage this repository publishes as `tests > test:all` is recorded as
  # `default / go / tests > test:all` once a consumer calls it through a reusable
  # workflow -- and the prefix changes again if either job is renamed. Matching
  # only on equality made this list silently unsatisfiable: every name read as
  # missing, and the fix was to paste a prefix that is not the caller's to
  # guarantee. That is exactly the coupling a shared gate should not have.
  #
  # The suffix is anchored on ` / ` so it can only match a whole trailing segment:
  # `tests > test:all` matches `default / go / tests > test:all` and never
  # `smoke-tests > test:all`. A caller that wants the strict form can still write
  # the fully-qualified name, which the equality branch takes first.
  FOUND="$(jq -r --arg n "$REQUIRED" \
    '[.[] | select(.conclusion == "success")
          | select(.name == $n or (.name | endswith(" / " + $n)))] | length' "$CHECKS_FILE")"
  # Fails CLOSED on anything that is not a count. `jq` prints nothing when it
  # cannot read the file, and the arithmetic test errors rather than being false
  # -- which `if` cannot distinguish from a passing check. Belt to the braces
  # above: the fold is now checked, so this should be unreachable, and a gate
  # whose failure mode is "approve everything" does not get to rely on should.
  case "$FOUND" in
    '' | *[!0-9]*) FOUND=0 ;;
  esac
  if [ "$FOUND" -ne 0 ]; then
    echo "OK: $REQUIRED"
  elif [ -n "$RC_RELEASE_TAG" ] && rc_skipped_alone "$REQUIRED"; then
    echo "SKIPPED: $REQUIRED is recorded as skipped alone, so the release of '$RC_RELEASE_TAG' has to stand in for it."
    SKIPPED=$((SKIPPED + 1))
    SKIPPED_NAMES="${SKIPPED_NAMES:+$SKIPPED_NAMES, }$REQUIRED"
  else
    echo "ERROR: no successful '$REQUIRED' for $REQUIRE_CHECKS_COMMIT." >&2
    MISSING=$((MISSING + 1))
  fi
done
IFS="$OLD_IFS"

# A list of blank lines is not an empty variable, so it got this far, and nothing
# above required anything of the commit.
if [ "$NAMED" -eq 0 ]; then
  echo "ERROR: REQUIRE_CHECKS_NAMES names no check, so nothing was required of $REQUIRE_CHECKS_COMMIT." >&2
  exit 1
fi

if [ "$MISSING" -ne 0 ]; then
  echo "ERROR: $MISSING required check(s) did not pass for $REQUIRE_CHECKS_COMMIT." >&2
  echo "Tag a commit that passed on the default branch, or re-run the failed jobs for it." >&2
  if [ -n "$RC_RELEASE_TAG" ]; then
    echo "A release stands in only for a check recorded as skipped and as nothing else, so the release of '$RC_RELEASE_TAG' was not read." >&2
    echo "A job whose name holds an expression is recorded unevaluated when it is skipped, so no record matches its name here." >&2
  fi
  exit 1
fi

if [ "$SKIPPED" -ne 0 ]; then
  RELEASE_FILE="$(mktemp)" || exit 1
  trap 'rm -f "$RELEASE_FILE" "$RELEASE_FILE.err" "$RELEASE_FILE.commit" "$RELEASE_FILE.commit.err"' EXIT
  RC_VERDICT="$(rc_release_verdict)"
  if [ "$RC_VERDICT" != 'ok' ]; then
    echo "ERROR: the release of '$RC_RELEASE_TAG' cannot stand in for the $SKIPPED check(s) recorded as skipped alone: $RC_VERDICT" >&2
    exit 1
  fi

  # Projected for the reason `needs.json` is: the report directory is published as
  # an artifact, and the release's notes do not belong in it.
  RELEASE_RECORD="$REPORT_PATH/release.json"
  jq '{tag_name, immutable, draft, author: .author.login, published_at, html_url}' "$RELEASE_FILE" > "$RELEASE_RECORD"
  echo "OK: the release of '$RC_RELEASE_TAG' stands in for the $SKIPPED check(s) recorded as skipped alone: $SKIPPED_NAMES"
  jq -r --arg commit "$REQUIRE_CHECKS_COMMIT" '"It is immutable, so its tag cannot leave \($commit). \(.author) cut it, and it was published on \(.published_at): \(.html_url)"' "$RELEASE_RECORD"
  echo "It proves the checks that block the workflow its release job waited for, not one that only reports (a job-level 'continue-on-error', as on 'security > sca:yarn-audit') and not one outside that workflow."
  echo "Roll back only to a release that has already run in production: this gate read the checks themselves when it first did."
  if [ "${GITHUB_ACTIONS:-}" = 'true' ]; then
    echo "::warning title=Required checks::the check runs of $SKIPPED_NAMES are gone, so the release of $RC_RELEASE_TAG stood in for them. It does not prove a check that only reports (continue-on-error): roll back only to a release that has already run in production"
  fi
  exit 0
fi

echo "All required checks passed for $REQUIRE_CHECKS_COMMIT."
