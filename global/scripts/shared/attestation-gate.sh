#!/usr/bin/env sh
#
# attestation-gate.sh -- whether this job can attest build provenance, and why not when it cannot.
#
# An artifact attestation is signed with a short-lived certificate that Sigstore issues against
# the job's OIDC token, and stored through the job token -- so the job needs two permissions,
# `id-token: write` and `attestations: write`. A reusable workflow cannot take either for itself:
# a job of a called workflow that asks for a permission its caller did not grant fails the WHOLE
# run at startup, before any job, with nothing in a log. So the shared workflows ask for nothing,
# a caller grants both, and this step reads what the job actually holds and decides whether the
# attestation step runs. Without a grant the release ships exactly as before, with a notice.
#
# Three reasons not to attest, each a ::notice:: that names it:
#
#   1. the repository is not public. A public repository's attestation is signed by Sigstore's
#      public-good instance and logged in its public transparency log. A private or internal one
#      would use GitHub's own instance, which only GitHub Enterprise Cloud offers -- on Free, Pro
#      and Team the call fails -- and a job cannot read which plan the owner is on;
#   2. the job has no OIDC token: `ACTIONS_ID_TOKEN_REQUEST_URL` is set only for a job granted
#      `id-token: write`;
#   3. the job token may not write attestations. Nothing in a job's environment says so, so the
#      attestations endpoint is asked: a POST with an empty body is refused 403 for a token
#      without `attestations: write`, and as malformed (400 or 422) for a token with it. Nothing
#      is stored either way.
#
# Anything uncertain -- the visibility unreadable, the probe answering anything but 403 -- ATTESTS.
# A consumer that verifies attestations fails closed on a release without one, so a skipped
# attestation is a broken download later; an attestation that cannot be made fails its own step
# now, where the cause is visible.
#
# Read from the environment:
#
#   GITHUB_REPOSITORY             `owner/repo`                                          (required)
#   GH_TOKEN                      the job token, which the attestation itself is stored with
#                                                                                         (required)
#   REPOSITORY_VISIBILITY         `public`, `private` or `internal`, from the event payload
#                                 (`github.event.repository.visibility`); read from the API
#                                 when empty
#   ACTIONS_ID_TOKEN_REQUEST_URL  set by the runner for a job granted `id-token: write`
#   GITHUB_API_URL                defaults to https://api.github.com
#   GITHUB_OUTPUT                 when set, receives `attest=true` or `attest=false`
#
# Exits 0 whatever it decides; non-zero only for a missing required variable.
set -eu

if [ -z "${SCRIPTS_DIR:-}" ]; then
  SCRIPTS_DIR="$(dirname "$(realpath "$0")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi
. "$SCRIPTS_DIR/global/scripts/shared/github-api.sh"

GITHUB_REPOSITORY="${GITHUB_REPOSITORY:-}"
GITHUB_API_URL="${GITHUB_API_URL:-https://api.github.com}"
REPOSITORY_VISIBILITY="${REPOSITORY_VISIBILITY:-}"

if [ -z "$GITHUB_REPOSITORY" ]; then
  echo "::error::GITHUB_REPOSITORY is required, and the runner sets it -- run this from a workflow step." >&2
  exit 1
fi
if [ -z "${GH_TOKEN:-}" ]; then
  echo "::error::GH_TOKEN is required: the job token, which the attestation is stored with." >&2
  exit 1
fi

decide() {
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf 'attest=%s\n' "$1" >> "$GITHUB_OUTPUT"
  fi
  exit 0
}

# The grant both permissions take, spelled once: every notice below that is about a grant ends
# with it, so the fix is in the log whichever reason was hit.
GRANT_HINT="Grant 'id-token: write' and 'attestations: write' in the 'permissions:' of the workflow that calls this one (a called workflow cannot grant them itself), and the next release is attested."

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# 1. A public repository. The event payload carries the visibility on every event this delivery
# runs on; the API is the fallback for one that does not.
if [ -z "$REPOSITORY_VISIBILITY" ]; then
  status="$(github_api GET "${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}" "$work/repository")"
  if [ "$status" = '200' ] && command -v jq > /dev/null 2>&1; then
    REPOSITORY_VISIBILITY="$(jq -r '.visibility // empty' "$work/repository" 2> /dev/null || true)"
  fi
  if [ -z "$REPOSITORY_VISIBILITY" ]; then
    echo "Could not read the visibility of ${GITHUB_REPOSITORY} (HTTP ${status}); attesting, so a repository that cannot be attested fails the attestation step rather than shipping without one."
  fi
fi
case "$REPOSITORY_VISIBILITY" in
  private | internal)
    echo "::notice::Build provenance is not attested: ${GITHUB_REPOSITORY} is ${REPOSITORY_VISIBILITY}, and artifact attestations for a private or internal repository need GitHub Enterprise Cloud. This pipeline attests the releases of public repositories."
    decide false
    ;;
  *) ;;
esac

# 2. An OIDC token. Its absence is the common case -- every caller before it granted
# `id-token: write` -- and the cheapest to read.
if [ -z "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ]; then
  echo "::notice::Build provenance is not attested: this job has no OIDC token, which signs the attestation. ${GRANT_HINT}"
  decide false
fi

# 3. Leave to store an attestation. The body is empty on purpose: refused as malformed by a token
# that may write, refused as forbidden by one that may not, stored by neither.
status="$(github_api POST "${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}/attestations" "$work/probe" '{}')"
case "$status" in
  403)
    echo "::notice::Build provenance is not attested: this job has an OIDC token, but its token may not store attestations in ${GITHUB_REPOSITORY} (HTTP 403). ${GRANT_HINT}"
    decide false
    ;;
  400 | 422)
    echo "The job can attest build provenance: ${GITHUB_REPOSITORY} is ${REPOSITORY_VISIBILITY:-of unknown visibility}, the job has an OIDC token, and its token may store attestations."
    ;;
  *)
    echo "Asking whether this job may store attestations answered HTTP ${status}, which says neither yes nor no; attesting, so a failure is reported by the attestation step itself. Response: $(github_api_excerpt "$work/probe")"
    ;;
esac
decide true
