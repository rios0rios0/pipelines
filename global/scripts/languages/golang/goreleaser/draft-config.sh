#!/usr/bin/env sh
#
# draft-config.sh -- the GoReleaser configuration of a release that is published last.
#
# Usage: draft-config.sh [<output-file>]
#
# The Go binary delivery used to upload into a release the release step had already PUBLISHED.
# GitHub's immutable releases lock a release the moment it is published, assets included, so in
# a repository with the setting on, every upload after that point is refused. The delivery
# therefore works on a DRAFT: the release step creates it with its notes, GoReleaser uploads
# into it, the archives are attested, and `release-publish.sh` publishes it last. This script
# writes the GoReleaser side of that: the configuration the project would release with -- the
# shared template `prepare.sh` wrote, or the project's own -- with five keys of its `release:`
# section set, to a file OUTSIDE the repository (GoReleaser refuses to release from a dirty
# tree, and a project's own file is never edited):
#
#   draft: true                        GoReleaser uploads and leaves the release a draft; the
#                                      job publishes it once the attestation exists
#   use_existing_draft: true           upload into the release step's draft, with its notes,
#                                      instead of creating a second release for the tag
#   name_template: '{{ .Tag }}'        the draft is found by NAME, and the release step names
#                                      it after its tag -- GoReleaser's own default, set because
#                                      a project naming its release otherwise would never find
#                                      the draft and would cut a second one
#   replace_existing_artifacts: true   a re-run of a job that uploaded part of the assets before
#                                      it failed replaces them rather than failing on the first
#                                      one that exists -- safe on a draft, which nobody downloads
#   replace_existing_draft: false      with `draft: true`, `true` DELETES every draft of that
#                                      name before creating one -- the release step's draft and
#                                      its notes among them
#
# The project's `release.mode`, `extra_files`, `prerelease` and every other key are kept. Read
# from the environment: `RUNNER_TEMP`, where the file goes when no path is given, and
# `GITHUB_OUTPUT`, which receives `config=` (the file) and `args=` (the GoReleaser arguments that
# select it).
set -eu

if [ -z "${SCRIPTS_DIR:-}" ]; then
  SCRIPTS_DIR="$(dirname "$(realpath "$0")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi

OUTPUT_FILE="${1:-${RUNNER_TEMP:-/tmp}/goreleaser-draft.yaml}"

# The file GoReleaser itself would read, in its own order: the first of these that exists. Not
# goreleaser-action's order -- it takes the LAST that exists -- because GoReleaser is what reads
# the configuration, and the two disagree only for a project holding two of them.
source_file=''
for candidate in .config/goreleaser.yml .config/goreleaser.yaml .goreleaser.yml .goreleaser.yaml goreleaser.yml goreleaser.yaml; do
  if [ -f "$candidate" ]; then
    source_file="$candidate"
    break
  fi
done
if [ -z "$source_file" ]; then
  echo "::error::no GoReleaser configuration in $(pwd): 'Prepare GoReleaser config' writes .goreleaser.yaml from the shared template when a project has none, so it did not run, or ran elsewhere." >&2
  exit 1
fi

. "$SCRIPTS_DIR/global/scripts/shared/pinned-versions.sh"
. "$SCRIPTS_DIR/global/scripts/shared/verify-download.sh"
. "$SCRIPTS_DIR/global/scripts/shared/resolve-yq.sh"

# Resolved into a directory of its own, never `./bin`: a yq downloaded into the checkout would
# leave the tree dirty, and GoReleaser refuses to release from a dirty tree.
yq_dir="$(mktemp -d)"
trap 'rm -rf "$yq_dir"' EXIT
YQ=''
if ! resolve_yq "$yq_dir"; then
  echo "::error::mikefarah/yq ${YQ_VERSION}, which writes the draft release configuration, could not be resolved." >&2
  exit 1
fi

# What the project asked for that this flow overrides, said aloud rather than dropped in silence.
name_template="$("$YQ" eval '.release.name_template // ""' "$source_file")"
case "$name_template" in
  '' | '{{ .Tag }}' | '{{.Tag}}') ;;
  *)
    echo "::warning::${source_file} names the release '${name_template}', but this pipeline names it after its tag: the release step creates the draft under that name, and GoReleaser finds the draft by name. The release is titled '{{ .Tag }}'; drop release.name_template, or retitle the release once it is published."
    ;;
esac
if [ "$("$YQ" eval '.release.replace_existing_draft // false' "$source_file")" = 'true' ]; then
  echo "::warning::${source_file} sets release.replace_existing_draft, which deletes the release step's draft and its notes before GoReleaser uploads; it is turned off for this release."
fi

mkdir -p "$(dirname "$OUTPUT_FILE")"
"$YQ" eval '
  .release.draft = true |
  .release.use_existing_draft = true |
  .release.name_template = "{{ .Tag }}" |
  .release.replace_existing_artifacts = true |
  .release.replace_existing_draft = false
' "$source_file" > "$OUTPUT_FILE"

echo "Draft release configuration written to ${OUTPUT_FILE}, from ${source_file}. Its release section:"
"$YQ" eval '.release' "$OUTPUT_FILE" | sed 's/^/  /'

# Quoted for a runner whose temporary directory holds a space: goreleaser-action hands `args` to
# `@actions/exec`, which splits it the way a shell would and drops the double quotes, and reads
# `--config` back out of it with yargs, which does the same.
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    printf 'config=%s\n' "$OUTPUT_FILE"
    printf 'args=--config "%s"\n' "$OUTPUT_FILE"
  } >> "$GITHUB_OUTPUT"
fi
