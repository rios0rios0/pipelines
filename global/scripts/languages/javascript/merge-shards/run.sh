#!/usr/bin/env sh
set -e

# Joins the coverage of a test suite split across jobs into the two reports one job running the whole
# suite leaves: `coverage/lcov.info` and `coverage/cobertura-coverage.xml`.
#
#   run.sh <shards directory> <number of shards>
#
# Shard <i>'s coverage is `<shards directory>/coverage-shard-<i>/lcov.info`. Every shard must have left
# one: the coverage of the others alone would read as a suite that covers less than it does.
#
# LCOV is what makes the join simple: its paths are relative to the project, whatever workspace each
# shard ran in, and a line's hits add up. The join and the converter are the ones the Dart pipeline
# uses on the same format. Both are awk, so this needs neither Node.js nor the project's dependencies.

if [ -z "$SCRIPTS_DIR" ]; then
  SCRIPTS_DIR="$(dirname "$(realpath "$0")" | sed 's|\(.*\)/global/scripts/.*|\1|')"
  export SCRIPTS_DIR
fi
LCOV_TOOLS="$SCRIPTS_DIR/global/scripts/languages/dart/test"

if [ "$#" -ne 2 ]; then
  echo "Usage: run.sh <shards directory> <number of shards>" >&2
  exit 2
fi
SHARDS_DIR="$1"
SHARDS="$2"

set --
MISSING=""
for SHARD in $(seq 1 "$SHARDS"); do
  REPORT="$SHARDS_DIR/coverage-shard-$SHARD/lcov.info"
  if [ -s "$REPORT" ]; then
    set -- "$@" "$REPORT"
  else
    MISSING="$MISSING $SHARD"
  fi
done
if [ -n "$MISSING" ] || [ "$#" -eq 0 ]; then
  echo "ERROR: no coverage from shard(s)$MISSING of $SHARDS under '$SHARDS_DIR'." >&2
  echo "  An artifact 'coverage-shard-<i>' that expired is written again by re-running every job." >&2
  exit 1
fi

mkdir -p coverage
LC_ALL=C awk -f "$LCOV_TOOLS/lcov-join.awk" "$@" > coverage/lcov.info
"$LCOV_TOOLS/lcov-to-cobertura.sh" coverage/lcov.info coverage/cobertura-coverage.xml "$(pwd)"
