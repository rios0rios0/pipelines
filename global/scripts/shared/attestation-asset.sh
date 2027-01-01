#!/usr/bin/env sh
#
# attestation-asset.sh -- attach the build provenance attestation to the tag's release, as the
# asset `attestation.jsonl`, before the release is published.
#
# `actions/attest` signs the archives' build provenance and stores the attestation with the
# repository, where `gh attestation verify` fetches it through the API. That fetch is why a
# verifier needs a token: the API answers 60 requests an hour to an address without one, and not
# at all to a machine that cannot reach it. The attestation is a Sigstore bundle, the file
# `actions/attest` wrote, and that bundle is all a verifier needs. Attached to the release, it is
# downloaded with the archives and `checksums.txt`, and
#
#   gh attestation verify <archive> --bundle attestation.jsonl --repo <owner/repo> \
#     --signer-workflow rios0rios0/pipelines/.github/workflows/go-binary.yaml
#
# verifies an archive with no token and no request to the API: gh fetches only Sigstore's trust
# roots (TUF), and from 2.51.0 on it skips its login check when it is given `--bundle`. Without
# `--bundle`, `gh attestation verify` works as it always did, through the API.
#
# The bundle is attached BEFORE the release is published, like every other asset: immutable
# releases refuse an upload into a published release. A re-run of the job attests the archives
# again, so it replaces a bundle that an earlier attempt attached. The file is JSON Lines, one
# bundle a line, which is what its `.jsonl` tells gh: gh reads a `.jsonl` file line by line and a
# `.json` file as one document, and `actions/attest` writes its one bundle on one line.
#
# Read from the environment:
#
#   RELEASE_TAG             the release's tag, e.g. `1.2.3`                             (required)
#   ATTESTATION_BUNDLE      the bundle `actions/attest` wrote: its `bundle-path` output (required)
#   GH_TOKEN                a token with push access: the job token with `contents: write`
#                                                                                         (required)
#   GITHUB_REPOSITORY       `owner/repo`                                                (required)
#   GITHUB_API_URL          defaults to https://api.github.com
#   GITHUB_SERVER_URL       defaults to https://github.com: the server the download URL names
#   GITHUB_OUTPUT           when set, receives `name=` and `url=` of the attached asset
#   GITHUB_API_ATTEMPTS     tries on a 5xx or a transport failure (default 3)
#   GITHUB_API_RETRY_DELAY  seconds between those tries (default 5)
#
# The release is the tag's one draft, found among the repository's releases as
# `release-publish.sh` finds it. With no draft, it is the tag's published release, which
# `release-state.sh` let the job go on with only because it is not immutable: one published by
# hand, or by this pipeline before it published last. Two drafts are never guessed between.
# Exit 0 once the bundle is on the release; exit 1 on anything else.
set -eu

if [ -z "${SCRIPTS_DIR:-}" ]; then
  SCRIPTS_DIR="$(dirname "$(realpath "$0")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi
. "$SCRIPTS_DIR/global/scripts/shared/github-api.sh"

# A fixed name, like `checksums.txt`: a consumer builds the download URL from the tag alone, as
# `<owner>/<repo>/releases/download/<tag>/attestation.jsonl` on the GitHub server.
ASSET_NAME='attestation.jsonl'

RELEASE_TAG="${RELEASE_TAG:-}"
ATTESTATION_BUNDLE="${ATTESTATION_BUNDLE:-}"
GITHUB_REPOSITORY="${GITHUB_REPOSITORY:-}"
GITHUB_API_URL="${GITHUB_API_URL:-https://api.github.com}"
GITHUB_SERVER_URL="${GITHUB_SERVER_URL:-https://github.com}"
attempts="${GITHUB_API_ATTEMPTS:-3}"
delay="${GITHUB_API_RETRY_DELAY:-5}"

if [ -z "$RELEASE_TAG" ]; then
  echo "::error::RELEASE_TAG is required: the tag of the release to attach the attestation bundle to." >&2
  exit 1
fi
if [ -z "$ATTESTATION_BUNDLE" ]; then
  echo "::error::ATTESTATION_BUNDLE is required: the file 'Attest build provenance' wrote, its 'bundle-path' output." >&2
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
  echo "::error::'jq' is required to check the attestation bundle and find the release of '${RELEASE_TAG}', but is not installed on this runner." >&2
  exit 1
fi

output() {
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf '%s=%s\n' "$1" "$2" >> "$GITHUB_OUTPUT"
  fi
}

# ---------------------------------------------------------------------------------------------
# Check the bundle before anything is asked of the API: a file that is not one Sigstore bundle a
# line would be attached, published and then refused by every verifier, for good once the release
# is immutable.
# ---------------------------------------------------------------------------------------------
if [ ! -s "$ATTESTATION_BUNDLE" ]; then
  echo "::error::the attestation bundle '${ATTESTATION_BUNDLE}' is missing or empty. 'Attest build provenance' writes it: read its log above." >&2
  exit 1
fi
if ! jq -e -R -s '
    split("\n") | map(select(length > 0) | fromjson)
    | if length > 0 and all(.[]; type == "object" and ((.mediaType // "") | tostring | startswith("application/vnd.dev.sigstore.bundle")))
      then length
      else error("not one Sigstore bundle a line")
      end
  ' "$ATTESTATION_BUNDLE" > /dev/null 2>&1; then
  echo "::error::'${ATTESTATION_BUNDLE}' is not JSON Lines holding one Sigstore bundle a line, so 'gh attestation verify --bundle' could not read it, and it is not attached. 'Attest build provenance' writes it: read its log above." >&2
  exit 1
fi
size="$(wc -c < "$ATTESTATION_BUNDLE" | tr -d ' ')"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# ---------------------------------------------------------------------------------------------
# Find the release: the tag's one draft, paged through as `release-publish.sh` does, or else the
# tag's published release.
# ---------------------------------------------------------------------------------------------
: > "$work/drafts"
page=1
while [ "$page" -le 10 ]; do
  status="$(github_api GET "${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}/releases?per_page=100&page=${page}" "$work/page")"
  if [ "$status" != '200' ]; then
    echo "::error::could not list the releases of ${GITHUB_REPOSITORY} (HTTP ${status}), so the release of '${RELEASE_TAG}' to attach the attestation bundle to cannot be found. Response: $(github_api_excerpt "$work/page")" >&2
    exit 1
  fi
  if ! count="$(jq -r 'if type == "array" then length else error("not a list") end' "$work/page" 2> /dev/null)"; then
    echo "::error::GitHub answered HTTP 200 for the releases of ${GITHUB_REPOSITORY}, but not with a list. Response: $(github_api_excerpt "$work/page")" >&2
    exit 1
  fi
  jq -c --arg tag "$RELEASE_TAG" '.[] | select(.draft == true and .tag_name == $tag)' "$work/page" >> "$work/drafts"
  if [ "$count" -lt 100 ]; then
    break
  fi
  page=$((page + 1))
done

drafts="$(grep -c . "$work/drafts" || true)"

if [ "$drafts" -gt 1 ]; then
  echo "::error::${drafts} draft releases in ${GITHUB_REPOSITORY} carry tag '${RELEASE_TAG}', and which one to attach the attestation bundle to is not guessed. Each is listed below as id, name and asset count: keep the one GoReleaser uploaded into, delete the others (Releases page, or 'gh api -X DELETE repos/${GITHUB_REPOSITORY}/releases/<id>'), and re-run this job." >&2
  jq -r '"  \(.id)\t\(.name // "")\t\(.assets | length)"' "$work/drafts" >&2
  exit 1
fi

if [ "$drafts" -eq 1 ]; then
  cp "$work/drafts" "$work/release"
else
  status="$(github_api GET "${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}/releases/tags/$(github_api_tag_path "$RELEASE_TAG")" "$work/release")"
  if [ "$status" != '200' ]; then
    echo "::error::${GITHUB_REPOSITORY} holds no draft release for tag '${RELEASE_TAG}', and no published one (HTTP ${status} reading it), so there is no release to attach the attestation bundle to. The release step creates that draft and GoReleaser uploads into it, so one of them did not run as it should: read their logs above." >&2
    exit 1
  fi
  if [ "$(jq -r '.immutable == true' "$work/release" 2> /dev/null || echo unknown)" = 'true' ]; then
    # Only a race gets here: `release-state.sh` stops the job before GoReleaser on a release that
    # is immutable already, so this one was published while the job ran.
    echo "::error::release '${RELEASE_TAG}' was published while this job ran, before its attestation bundle could be attached, and it is immutable, so nothing can be added to it any more: $(jq -r '.html_url // empty' "$work/release" 2> /dev/null || true). The attestation itself is stored with ${GITHUB_REPOSITORY}, so 'gh attestation verify' still verifies the release's archives through the API; only the bundle for verifying them offline is missing, and the next release carries one." >&2
    exit 1
  fi
fi

release_id="$(jq -r '.id // empty' "$work/release" 2> /dev/null || true)"
upload_url="$(jq -r '.upload_url // empty' "$work/release" 2> /dev/null || true)"
# The upload URL ends in a URI template, `.../releases/<id>/assets{?name,label}`, for the query
# this script writes itself.
upload_url="${upload_url%%\{*}"
if [ -z "$release_id" ] || [ -z "$upload_url" ]; then
  echo "::error::the release of '${RELEASE_TAG}' that GitHub returned carries no id or no upload URL, so the attestation bundle cannot be attached to it. Response: $(github_api_excerpt "$work/release")" >&2
  exit 1
fi

# remove_asset <id> -- deletes an asset of the release: a bundle an earlier attempt attached, or
# one an upload left half-stored. The API refuses a second asset of one name. Its answer goes in a
# variable of its own: the upload loop still reports the upload's `status` after a deletion.
remove_asset() {
  stale_asset_id="$1"
  deleted_status="$(github_api DELETE "${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}/releases/assets/$stale_asset_id" "$work/deleted")"
  case "$deleted_status" in
    204 | 404) ;;
    *)
      echo "::error::GitHub would not delete the asset ${ASSET_NAME} (id $stale_asset_id) of release '${RELEASE_TAG}' in ${GITHUB_REPOSITORY} (HTTP ${deleted_status}), so this run's attestation bundle cannot take its place. The release is left as it is; re-run this job once the cause is fixed. Response: $(github_api_excerpt "$work/deleted")" >&2
      exit 1
      ;;
  esac
}

# A bundle an earlier attempt attached belongs to an attestation this run replaced: the archives
# were attested again.
existing="$(jq -r --arg name "$ASSET_NAME" '[.assets[]? | select(.name == $name) | .id] | first // empty' "$work/release")"
if [ -n "$existing" ]; then
  echo "Replacing the attestation bundle an earlier attempt attached to release '${RELEASE_TAG}' (asset id ${existing})."
  remove_asset "$existing"
fi

# ---------------------------------------------------------------------------------------------
# Upload it. An answer that never came, or a 5xx, may still have stored the asset, and the API
# refuses a second asset of one name, so the release's assets are read before each new try: the
# bundle already there, whole, is a success, and a partial one is deleted before the next upload.
# ---------------------------------------------------------------------------------------------
try=1
while :; do
  status="$(github_api_upload "${upload_url}?name=${ASSET_NAME}" "$ATTESTATION_BUNDLE" "$work/uploaded")"
  if [ "$status" = '201' ]; then
    break
  fi
  case "$status" in
    5* | 000) ;;
    *)
      echo "::error::GitHub would not attach the attestation bundle to release '${RELEASE_TAG}' (id ${release_id}) in ${GITHUB_REPOSITORY} (HTTP ${status}). The release is left as it is; re-run this job once the cause is fixed. Response: $(github_api_excerpt "$work/uploaded")" >&2
      exit 1
      ;;
  esac
  listed="$(github_api GET "${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}/releases/${release_id}/assets?per_page=100" "$work/assets")"
  if [ "$listed" = '200' ]; then
    landed="$(jq -r --arg name "$ASSET_NAME" --argjson size "$size" \
      '[.[]? | select(.name == $name)] | first // empty | "\(.id) \(.state) \(.size == $size)"' \
      "$work/assets" 2> /dev/null || true)"
    case "$landed" in
      *' uploaded true')
        echo "The upload of the attestation bundle was answered HTTP ${status}, but the bundle reached release '${RELEASE_TAG}' whole."
        break
        ;;
      ?*)
        remove_asset "${landed%% *}"
        ;;
      *) ;;
    esac
  fi
  if [ "$try" -ge "$attempts" ]; then
    echo "::error::the attestation bundle could not be attached to release '${RELEASE_TAG}' (id ${release_id}) in ${GITHUB_REPOSITORY}: the last of ${attempts} uploads was answered HTTP ${status}. The release is left as it is; re-run this job. Response: $(github_api_excerpt "$work/uploaded")" >&2
    exit 1
  fi
  echo "HTTP ${status} uploading the attestation bundle (attempt ${try} of ${attempts}); retrying in ${delay}s." >&2
  sleep "$delay"
  try=$((try + 1))
done

# Not the asset's `browser_download_url`: a draft's names `untagged-<hash>` in place of the tag,
# and stops working once the release is published. This one works from then on.
url="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/releases/download/${RELEASE_TAG}/${ASSET_NAME}"
echo "Attached the attestation bundle (${size} bytes) to release '${RELEASE_TAG}' as ${ASSET_NAME}: ${url}"
echo "It verifies an archive of the release with no token and no request to the API:"
echo "  gh attestation verify <archive> --bundle ${ASSET_NAME} --repo ${GITHUB_REPOSITORY} --signer-workflow rios0rios0/pipelines/.github/workflows/go-binary.yaml"
output name "$ASSET_NAME"
output url "$url"
