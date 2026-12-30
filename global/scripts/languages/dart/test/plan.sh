#!/usr/bin/env sh
#
# List every Flutter test file with the process that runs it and the shard that
# runs that process.
#
#   plan.sh <files per process> <shards>
#
# Prints `<shard>\t<process>\t<directory>\t<path>` per file, sorted by path,
# where <directory> is the one the process's entry file belongs in (`.` for a
# file that runs alone). It reads the checkout and nothing else, so every shard
# and the merge compute the same plan with nothing handed between them.
#
# WHO SHARES A PROCESS depends on the file's own path and text, and on its
# neighbours in path order -- never on sizes or on how many files there are. A
# process is cut where the hash of a path says so (one path in twice the limit)
# or at the limit, so adding or removing a file moves the files up to the next
# cut and no others. Grouping by size or by position would reshuffle the whole
# suite on every new file, and a test that leaks state into its neighbour would
# fail in a change that has nothing to do with it.
#
# A file runs ALONE when sharing would change what it means:
#
#   - it has an annotation on its library (`@Tags`, `@Timeout`, `@TestOn`,
#     `@Skip`, `@Retry`, `@OnPlatform`), which package:test reads from the entry
#     file only -- so an annotation is also how a project keeps a file alone;
#   - it compares goldens, whose paths resolve against the entry file;
#   - it loads a font (`FontLoader`, `loadFontFromList`). Flutter cannot unload
#     one, so every later file in the process would lay its text out with it:
#     other widths, other positions, and other code run by the same test. A font
#     loaded by a helper the file imports is not seen: annotate the file;
#   - its `main` is not a plain `void main() {`: a group may not be async, and a
#     `main` that takes arguments is not one;
#   - it holds both widgets and an HTTP server (next paragraph), or its path
#     needs escaping in an import;
#   - it holds 60 `testWidgets(` or more (next paragraph).
#
# MEMORY. Flutter's test messenger never lets go of a platform message nobody
# answered (`_pendingMessages`), and with it of the whole widget tree of that
# test, so a tester grows with every widget test until it ends: by 6 MB each, up
# to 10, on a large application. So a process also stops taking files where one
# more would bring it above 60 `testWidgets(`. That is the count in the text; a
# loop around one runs more.
#
# Files that start an HTTP server never share with widget files: the widget
# test binding answers every HTTP request in its process with 400. Nor do plain
# tests: `testWidgets` sets that binding up for the whole process while the files
# are declared, so a plain test that forgot to would pass beside it and fail
# alone. The split is read from the text and is a first guess; a file that fails
# for it has its second run, alone (split.sh).
#
# Files under different flutter_test_config.dart files never share either.
#
# WHICH SHARD, and in which order a shard starts its processes, goes by size: it
# changes nothing about who shares a process. Some files fill a tester by
# themselves, and no limit on sharing helps there, so a heavy process starts with
# light ones beside it. Starting the heaviest first put those testers side by
# side, and that was the peak of the whole job.

DART_TEST_DIR_SELF="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)" || exit 1

if [ "$#" -ne 2 ]; then
  echo "Usage: plan.sh <files per process> <shards>" >&2
  exit 2
fi

# `test`, because that is the one directory `flutter test` looks in by itself,
# with the names it takes and those it skips.
if [ ! -d test ]; then
  echo "ERROR: no 'test' directory in '$(pwd)'." >&2
  exit 1
fi

files="$(mktemp)" || exit 1
trap 'rm -f "$files"' EXIT
trap 'exit 1' HUP INT TERM

{
  find test -name 'flutter_test_config.dart' -type f | sed 's|/[^/]*$||' | LC_ALL=C sort | sed 's/^/C	/'
  # split.sh's own folder holds no file of either name, and is left out all the same.
  find test -name '.dart_test_processes' -prune -o -name '*_test.dart' ! -name '._*' \( -type f -o -type l \) -print | LC_ALL=C sort | sed 's/^/F	/'
} > "$files" || exit 1

LC_ALL=C awk -v per_process="$1" -v shards="$2" -v root=test \
  -f "$(dirname "$DART_TEST_DIR_SELF")/common.awk" -f "$DART_TEST_DIR_SELF/plan.awk" < "$files"
