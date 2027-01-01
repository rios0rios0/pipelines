#!/usr/bin/env sh

# Complete the folder of a static site before it is tested, published or compared with what is
# published: run the project's own command, then write the version file, unless the command has.
#
#   STATIC_PREPARE_COMMAND  shell of the project, run from its root; optional
#   STATIC_VERSION_FILE     written in the folder as {"version", "commit"}; empty writes none
#   SITE_VERSION, SITE_COMMIT   what it says; the command can read them too

set -eu
. "$(dirname "$(realpath "$0")")/../common.sh"

if [ -n "${STATIC_PREPARE_COMMAND:-}" ]; then
  sh -eu -c "$STATIC_PREPARE_COMMAND"
fi
static_require_site

if [ -n "${STATIC_VERSION_FILE:-}" ]; then
  target="$STATIC_SITE_DIRECTORY/$STATIC_VERSION_FILE"
  if [ ! -f "$target" ]; then
    mkdir -p "$(dirname "$target")"
    jq --null-input --arg version "${SITE_VERSION:-}" --arg commit "${SITE_COMMIT:-}" \
      '{version: $version, commit: $commit}' > "$target"
  fi
  if [ "$(jq -r '.commit // empty' "$target")" != "${SITE_COMMIT:-}" ]; then
    echo "ERROR: $target does not name the commit ${SITE_COMMIT:-(empty)}; the check after the deployment reads its \"commit\"." >&2
    exit 1
  fi
fi
