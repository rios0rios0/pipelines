#!/usr/bin/env sh
#
# release-state.sh -- what the release of a tag is, and a refusal to touch one that is immutable.
#
# A repository can turn on GitHub's immutable releases (Settings > General > Releases, or
# `PUT /repos/{owner}/{repo}/immutable-releases`). From then on a release is locked the moment it
# is published: no asset can be added, replaced or deleted, and its tag can be neither moved nor
# deleted while the release exists. Deleting the release frees nothing either, since its tag name
# can never be used again. Only the title and the notes stay editable.
#
# Every way this pipeline re-cuts a release runs into that lock: a re-run of the release of a
# version that is already published, a dispatch on its tag, a bump that names a version whose tag
# already exists. Each used to end in a different error from a different tool -- GoReleaser's
# `already exists and is immutable`, a 422 from an asset upload, the release step's advice to
# delete the tag, which for an immutable release cannot be followed. So the release is read first,
# and an immutable one stops the job with the one fix that exists: release a new version.
#
# Detected from the release itself (`immutable` on the REST release object), never from the
# repository setting: the setting can be switched off later and the releases published under it
# stay locked, while a release published before it was switched on stays open.
#
# Read from the environment:
#
#   RELEASE_TAG             the release's tag, prefix included, e.g. `1.2.3` or `v1.2.3` (required)
#   GH_TOKEN                a token that can read the repository's releases               (required)
#   GITHUB_REPOSITORY       `owner/repo`                                                  (required)
#   GITHUB_API_URL          defaults to https://api.github.com
#   GITHUB_OUTPUT           when set, receives `state=` (`none` or `published`) and `immutable=`
#   GITHUB_API_ATTEMPTS     tries on a 5xx or a transport failure (default 3)
#   GITHUB_API_RETRY_DELAY  seconds between those tries (default 5)
#
# `state=none` means the tag has no PUBLISHED release: the endpoint read here answers 404 for a
# draft, and a draft is still open, which is what the draft-first flow relies on. Exit 0 for
# `none` and for a published release that is not immutable (today's flow, unchanged); exit 1 for
# an immutable one, and for any answer that says neither.
set -eu

if [ -z "${SCRIPTS_DIR:-}" ]; then
  SCRIPTS_DIR="$(dirname "$(realpath "$0")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi
. "$SCRIPTS_DIR/global/scripts/shared/github-api.sh"

RELEASE_TAG="${RELEASE_TAG:-}"
GITHUB_REPOSITORY="${GITHUB_REPOSITORY:-}"
GITHUB_API_URL="${GITHUB_API_URL:-https://api.github.com}"

if [ -z "$RELEASE_TAG" ]; then
  echo "::error::RELEASE_TAG is required: the tag whose release to read." >&2
  exit 1
fi
if [ -z "$GITHUB_REPOSITORY" ]; then
  echo "::error::GITHUB_REPOSITORY is required, and the runner sets it -- run this from a workflow step." >&2
  exit 1
fi
if [ -z "${GH_TOKEN:-}" ]; then
  echo "::error::GH_TOKEN is required: a token that can read the releases of ${GITHUB_REPOSITORY}." >&2
  exit 1
fi

output() {
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf '%s=%s\n' "$1" "$2" >> "$GITHUB_OUTPUT"
  fi
}

body="$(mktemp)"
trap 'rm -f "$body" "$body.err"' EXIT

url="${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}/releases/tags/$(github_api_tag_path "$RELEASE_TAG")"
status="$(github_api GET "$url" "$body")"

case "$status" in
  404)
    echo "Tag '${RELEASE_TAG}' has no published release in ${GITHUB_REPOSITORY}: it is cut, or completed from its draft, by this run."
    output state none
    output immutable false
    exit 0
    ;;
  200)
    ;;
  401 | 403)
    echo "::error::the token may not read the releases of ${GITHUB_REPOSITORY} (HTTP ${status}). The job needs 'contents: read' at least; a release job is granted 'contents: write'. Response: $(github_api_excerpt "$body")" >&2
    exit 1
    ;;
  30*)
    echo "::error::${GITHUB_REPOSITORY} answered HTTP ${status} (a redirect) for the release of '${RELEASE_TAG}'. A repository or organisation that was RENAMED redirects, and an authenticated request is deliberately not followed: update the repository name." >&2
    exit 1
    ;;
  *)
    echo "::error::could not read the release of '${RELEASE_TAG}' in ${GITHUB_REPOSITORY} (HTTP ${status}), so whether it can still change is unknown. Re-run the job. Response: $(github_api_excerpt "$body")" >&2
    exit 1
    ;;
esac

# A published release exists. Reading its `immutable` field takes a JSON parser, and jq is what
# GitHub's hosted runners carry. It is needed on this path only: the common one, a version with
# no release yet, never reaches here.
if ! command -v jq > /dev/null 2>&1; then
  echo "::error::tag '${RELEASE_TAG}' already has a published release in ${GITHUB_REPOSITORY}, and 'jq' is required to read whether it is immutable but is not installed on this runner." >&2
  exit 1
fi

# A release object without the field is read as mutable: that is a server that has no immutable
# releases at all (GitHub Enterprise Server before the feature), where today's flow is the right
# one. An answer that is not a release object at all says nothing, and stops the job.
if ! immutable="$(jq -r 'if type == "object" and has("tag_name") then (.immutable == true | tostring) else "unknown" end' "$body" 2> /dev/null)"; then
  immutable='unknown'
fi
release_url="$(jq -r '.html_url // empty' "$body" 2> /dev/null || true)"

case "$immutable" in
  true)
    # The three things the reader needs, in order: why it is locked, what can no longer happen,
    # and what to do instead. Deleting the tag -- the advice the release step gives for a tag on
    # the wrong commit -- is exactly what this lock forbids, and a deleted immutable release
    # leaves its tag name unusable for good, so it is named here as a dead end, not a fix.
    echo "::error::release '${RELEASE_TAG}' is immutable because immutable releases are enabled on ${GITHUB_REPOSITORY}: its tag and its assets can no longer change, so this run cannot cut or complete it again, and deleting the tag or the release would not free the version -- a deleted immutable release's tag can never be used again. The fix is to release a new version: merge a bump to the next one. ${release_url}" >&2
    output state published
    output immutable true
    exit 1
    ;;
  false)
    echo "Tag '${RELEASE_TAG}' already has a published release that is not immutable: ${release_url}"
    output state published
    output immutable false
    exit 0
    ;;
  *)
    echo "::error::GitHub answered HTTP 200 for the release of '${RELEASE_TAG}' in ${GITHUB_REPOSITORY}, but not with a release, so whether it can still change is unknown. Response: $(github_api_excerpt "$body")" >&2
    exit 1
    ;;
esac
