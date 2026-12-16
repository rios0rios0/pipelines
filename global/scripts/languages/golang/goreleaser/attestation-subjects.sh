#!/usr/bin/env sh
#
# attestation-subjects.sh -- the checksums file a build provenance attestation names its subjects from.
#
# `actions/attest` takes its subjects from a checksums file (`subject-checksums`), one
# `<digest>  <name>` line per artifact -- exactly what GoReleaser publishes beside the archives.
# Attesting from that file binds the provenance to the very digests a consumer already checks
# with `sha256sum --check`: every archive the release lists, nothing the release does not.
#
# The file is found in GoReleaser's own record of what it built rather than at an assumed path: a
# project's configuration may rename it (a Terraform provider's `<name>_<version>_SHA256SUMS`),
# move `dist`, or split it into one file per artifact. One checksums file is handed over as it is;
# several are joined into one; none is an error, since the attestation step runs only where it
# was decided the job can attest, and a release it silently did not attest breaks every consumer
# that verifies attestations.
#
# Read from the environment:
#
#   GORELEASER_ARTIFACTS  the `artifacts` output of goreleaser-action: the JSON GoReleaser writes
#                         to `<dist>/artifacts.json`. When empty, `GORELEASER_DIST` (default
#                         `dist`) is read instead
#   RUNNER_TEMP           where joined checksums files go
#   GITHUB_OUTPUT         when set, receives `checksums=` (the file to attest from)
set -eu

GORELEASER_ARTIFACTS="${GORELEASER_ARTIFACTS:-}"
GORELEASER_DIST="${GORELEASER_DIST:-dist}"

if ! command -v jq > /dev/null 2>&1; then
  echo "::error::'jq' is required to read GoReleaser's artifact list but is not installed on this runner." >&2
  exit 1
fi

if [ -n "$GORELEASER_ARTIFACTS" ]; then
  artifacts="$GORELEASER_ARTIFACTS"
elif [ -f "${GORELEASER_DIST}/artifacts.json" ]; then
  artifacts="$(cat "${GORELEASER_DIST}/artifacts.json")"
else
  echo "::error::no record of what GoReleaser built: goreleaser-action returned no 'artifacts' output and ${GORELEASER_DIST}/artifacts.json does not exist, so there is nothing to attest." >&2
  exit 1
fi

if ! checksums="$(printf '%s' "$artifacts" | jq -r 'if type == "array" then ([.[] | select(.type == "Checksum") | .path] | unique | .[]) else error("not a list") end')"; then
  echo "::error::GoReleaser's artifact list is not the list it writes to artifacts.json." >&2
  exit 1
fi

if [ -z "$checksums" ]; then
  echo "::error::GoReleaser produced no checksums file, and the build provenance attestation takes its subjects from one. The shared template always writes checksums.txt; a project configuration with 'checksum: disable: true' must enable it again for its releases to be attested." >&2
  exit 1
fi

list="$(mktemp)"
trap 'rm -f "$list"' EXIT
printf '%s\n' "$checksums" > "$list"

missing=''
count=0
while IFS= read -r path; do
  count=$((count + 1))
  if [ ! -f "$path" ]; then
    missing="${missing} '${path}'"
  fi
done < "$list"
if [ -n "$missing" ]; then
  echo "::error::GoReleaser lists checksums files that are not on disk:${missing}." >&2
  exit 1
fi

if [ "$count" -eq 1 ]; then
  subjects="$checksums"
else
  # `awk 1` rather than `cat`: it ends every line, the last of each file included, so two files
  # cannot run together into one line that names no artifact.
  subjects="${RUNNER_TEMP:-/tmp}/attestation-subjects.txt"
  while IFS= read -r path; do
    awk 1 "$path"
  done < "$list" > "$subjects"
fi

echo "Attesting the $(grep -c . "$subjects") artifacts listed in ${subjects}:"
sed 's/^/  /' "$subjects"

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  printf 'checksums=%s\n' "$subjects" >> "$GITHUB_OUTPUT"
fi
