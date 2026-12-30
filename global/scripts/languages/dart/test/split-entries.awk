# Write the entry file of every process that runs several test files, and print
# `<entry file>\t<test file>` for all of them, by process number. A process of
# one file has no entry file: the test file is its own.
#
#   awk -v shard=<i> -v folder=<name> -f split-entries.awk < <plan.sh's output>

BEGIN { FS = "\t" }

$1 == shard {
    if ($2 + 0 > last) last = $2 + 0
    DIR[$2 + 0] = $3
    FILE[$2 + 0, ++SIZE[$2 + 0]] = $4
}

END {
    for (p = 1; p <= last; p++) {
        if (!(p in SIZE)) continue
        entry = (SIZE[p] == 1) ? FILE[p, 1] : write_entry(p)
        for (i = 1; i <= SIZE[p]; i++) print entry "\t" FILE[p, i]
    }
}

# No `_test.dart` in the name, so a test that lists the project's test files
# does not count these.
function write_entry(p,    entry, i, imports, groups) {
    entry = DIR[p] "/" folder "/process_" p ".dart"
    for (i = 1; i <= SIZE[p]; i++) {
        imports = imports "import '../" substr(FILE[p, i], length(DIR[p]) + 2) "' as f" i ";\n"
        groups = groups "  group('" FILE[p, i] "', f" i ".main);\n"
    }
    printf "// Written for one run by the pipeline's test runner, which removes it.\n" > entry
    printf "import 'package:flutter_test/flutter_test.dart';\n\n%s\nvoid main() {\n", imports > entry
    printf "  // Runs last, whatever failed: split-events.jq reads a living process from it.\n" > entry
    printf "  tearDownAll(() {});\n%s}\n", groups > entry
    close(entry)
    return entry
}
