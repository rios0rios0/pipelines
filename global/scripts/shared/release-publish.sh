#!/usr/bin/env sh
#
# release-publish.sh -- publish the draft release of a tag, once everything is attached to it.
#
# The Go binary delivery cuts its release as a DRAFT (the release step), uploads the archives and
# their checksums into it (GoReleaser), attests their build provenance and attaches the
# attestation (`attestation-asset.sh`), and publishes it only then, with this script. A draft is
# not a release yet: no one without push access sees it, it is not the repository's latest
# release, and nothing about it is locked.
#
# Publishing last is what makes the flow work with GitHub's immutable releases, which lock a
# release the moment it is published, its assets included: a release published first and filled
# in afterwards -- this pipeline's order until then -- could never receive its archives. It is
# right without the setting too: no one can download a release while half its archives are
# still uploading, and a build that fails leaves a draft behind, not a published release with
# nothing in it.
#
# Read from the environment:
#
#   RELEASE_TAG             the release's tag, e.g. `1.2.3`                             (required)
#   GH_TOKEN                a token with push access: the job token with `contents: write`
#                                                                                         (required)
#   GITHUB_REPOSITORY       `owner/repo`                                                (required)
#   GITHUB_API_URL          defaults to https://api.github.com
#   GITHUB_OUTPUT           when set, receives `url=` and `immutable=` of the published release
#   GITHUB_API_ATTEMPTS     tries on a 5xx or a transport failure (default 3)
#   GITHUB_API_RETRY_DELAY  seconds between those tries (default 5)
#
# The draft is found by its tag among the repository's releases, which list drafts to a token
# with push access, and exactly one must carry it: the release step reuses an existing draft for
# its tag rather than adding one, and GoReleaser uploads into that draft by name. Two drafts are
# never guessed between. No `make_latest` is sent, so GitHub marks the release latest as it does
# for any newly published one -- what the release step did when it published the release itself.
# Exit 0 once the release is published (or already was); exit 1 on anything else.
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
  echo "::error::RELEASE_TAG is required: the tag whose draft release to publish." >&2
  exit 1
fi
if [ -z "$GITHUB_REPOSITORY" ]; then
  echo "::error::GITHUB_REPOSITORY is required, and the runner sets it -- run this from a workflow step." >&2
  exit 1
fi
if [ -z "${GH_TOKEN:-}" ]; then
  echo "::error::GH_TOKEN is required: a token with push access to ${GITHUB_REPOSITORY}, which the job token has with 'contents: write'." >&2
  exit 1
fi
if ! command -v jq > /dev/null 2>&1; then
  echo "::error::'jq' is required to find the draft release of '${RELEASE_TAG}' but is not installed on this runner." >&2
  exit 1
fi

output() {
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf '%s=%s\n' "$1" "$2" >> "$GITHUB_OUTPUT"
  fi
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# ---------------------------------------------------------------------------------------------
# Find the draft. The list is newest first and a draft just updated sits at its top, but a
# repository with many releases is paged through rather than assumed: the endpoint serves at most
# 100 a page, and ten pages are a thousand releases.
# ---------------------------------------------------------------------------------------------
: > "$work/drafts"
page=1
while [ "$page" -le 10 ]; do
  status="$(github_api GET "${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}/releases?per_page=100&page=${page}" "$work/page")"
  if [ "$status" != '200' ]; then
    echo "::error::could not list the releases of ${GITHUB_REPOSITORY} (HTTP ${status}), so the draft of '${RELEASE_TAG}' cannot be found. Response: $(github_api_excerpt "$work/page")" >&2
    exit 1
  fi
  if ! count="$(jq -r 'if type == "array" then length else error("not a list") end' "$work/page" 2> /dev/null)"; then
    echo "::error::GitHub answered HTTP 200 for the releases of ${GITHUB_REPOSITORY}, but not with a list. Response: $(github_api_excerpt "$work/page")" >&2
    exit 1
  fi
  jq -r --arg tag "$RELEASE_TAG" \
    '.[] | select(.draft == true and .tag_name == $tag) | "\(.id)\t\(.name // "")\t\(.assets | length)"' \
    "$work/page" >> "$work/drafts"
  if [ "$count" -lt 100 ]; then
    break
  fi
  page=$((page + 1))
done

drafts="$(grep -c . "$work/drafts" || true)"

if [ "$drafts" -eq 0 ]; then
  # Nothing to publish may mean it is done already: a re-run after this step succeeded, or a
  # person who published it by hand while the job ran. Anything else is a draft that was never
  # made, which only a broken upload explains, and publishing nothing is no success.
  status="$(github_api GET "${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}/releases/tags/$(github_api_tag_path "$RELEASE_TAG")" "$work/release")"
  if [ "$status" = '200' ]; then
    url="$(jq -r '.html_url // empty' "$work/release" 2> /dev/null || true)"
    echo "::notice::release '${RELEASE_TAG}' is already published, so there is no draft of it to publish: ${url}"
    output url "$url"
    output immutable "$(jq -r '.immutable == true' "$work/release" 2> /dev/null || echo false)"
    exit 0
  fi
  echo "::error::${GITHUB_REPOSITORY} holds no draft release for tag '${RELEASE_TAG}', and no published one (HTTP ${status} reading it). The release step creates that draft and GoReleaser uploads into it, so one of them did not run as it should: read their logs above." >&2
  exit 1
fi

if [ "$drafts" -gt 1 ]; then
  echo "::error::${drafts} draft releases in ${GITHUB_REPOSITORY} carry tag '${RELEASE_TAG}', and which one to publish is not guessed. Each is listed below as id, name and asset count: keep the one GoReleaser uploaded into, delete the others (Releases page, or 'gh api -X DELETE repos/${GITHUB_REPOSITORY}/releases/<id>'), and re-run this job." >&2
  sed 's/^/  /' "$work/drafts" >&2
  exit 1
fi

release_id="$(cut -f1 "$work/drafts")"
release_assets="$(cut -f3 "$work/drafts")"

# ---------------------------------------------------------------------------------------------
# Publish it. The only field sent is `draft`: the title, the notes and the prerelease flag stay
# what the release step and GoReleaser made them.
# ---------------------------------------------------------------------------------------------
status="$(github_api PATCH "${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}/releases/${release_id}" "$work/published" '{"draft":false}')"
if [ "$status" != '200' ]; then
  echo "::error::GitHub would not publish the draft release of '${RELEASE_TAG}' (id ${release_id}) in ${GITHUB_REPOSITORY} (HTTP ${status}). The draft and its ${release_assets} assets are left as they are; re-run this job once the cause is fixed. Response: $(github_api_excerpt "$work/published")" >&2
  exit 1
fi

if [ "$(jq -r '.draft' "$work/published" 2> /dev/null || echo unknown)" != 'false' ]; then
  echo "::error::GitHub answered HTTP 200 to publishing the release of '${RELEASE_TAG}' (id ${release_id}), but the release it returned is not published. Response: $(github_api_excerpt "$work/published")" >&2
  exit 1
fi

url="$(jq -r '.html_url // empty' "$work/published")"
immutable="$(jq -r '.immutable == true' "$work/published")"
echo "Published release '${RELEASE_TAG}' with ${release_assets} assets: ${url}"
if [ "$immutable" = 'true' ]; then
  echo "It is immutable: immutable releases are enabled on ${GITHUB_REPOSITORY}, so its tag and assets are locked from now on, and GitHub has attested the release (gh release verify ${RELEASE_TAG} --repo ${GITHUB_REPOSITORY})."
fi
output url "$url"
output immutable "$immutable"
