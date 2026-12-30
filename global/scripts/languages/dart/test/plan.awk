# Decides which test files share a process and which shard runs them; plan.sh
# says why each rule is there. Reads `C\t<directory>` for every directory that
# holds a flutter_test_config.dart and `F\t<path>` for every test file, both in
# byte order, and writes `<shard>\t<process>\t<directory>\t<path>` per file.
#
#   LC_ALL=C awk -v per_process=<n> -v shards=<n> -v root=<test dir> \
#     -f ../common.awk -f plan.awk

BEGIN {
    FS = "\t"
    common_init()
    # The most `testWidgets(` one process holds, and a file with as many runs
    # alone. See plan.sh, "MEMORY": a widget test's tree stays in memory.
    WIDGET_TESTS_PER_PROCESS = 60
    CONTROL_PATH = "[" CHR[1] "-" CHR[31] CHR[127] "]"
}

$1 == "C" { CONFIG[$2] = 1; next }
$1 == "F" { plan_file($2); next }

END {
    if (FAILED == "" && FILES == 0) fail(1, "ERROR: no '*_test.dart' file under '" root "'.")
    if (FAILED == "" && GROUPS < shards)
        fail(1, "ERROR: " shards " shards for " GROUPS " test process(es): a shard would run nothing. Ask for fewer shards.")
    if (FAILED != "") exit FAILED
    plan_shards()
    for (f = 1; f <= FILES; f++)
        print SHARD[GROUP_OF[f]] "\t" RANK[GROUP_OF[f]] "\t" GROUP_DIR[GROUP_OF[f]] "\t" PATHS[f]
}

function plan_file(file,    kind, dir, class) {
    # `flutter test` reads its arguments as URIs.
    if (file ~ /[?#%"\\]/ || file ~ CONTROL_PATH) {
        fail(1, "ERROR: '" file "' cannot be named to `flutter test` one file at a time: rename it.")
        return
    }
    PATHS[++FILES] = file
    kind = (per_process > 1) ? plan_kind(file) : "alone"
    if (kind == "alone") {
        plan_open(file, ".")
        plan_add(file)
        return
    }
    dir = plan_config_dir(file)
    class = dir SUBSEP kind
    if (!(class in OPEN) || GROUP_SIZE[OPEN[class]] >= per_process || \
        GROUP_TESTS[OPEN[class]] + TESTS[file] > WIDGET_TESTS_PER_PROCESS || plan_hash(file) % (2 * per_process) == 0) {
        plan_open(file, dir)
        OPEN[class] = GROUPS
    } else CURRENT = OPEN[class]
    plan_add(file)
}

function plan_open(file, dir) {
    CURRENT = ++GROUPS
    GROUP_DIR[CURRENT] = dir
    GROUP_FIRST[CURRENT] = file
    # What starting and closing one process costs, in the bytes of test source
    # that take as long to run.
    GROUP_WEIGHT[CURRENT] = 16384
}

function plan_add(file) {
    GROUP_OF[FILES] = CURRENT
    GROUP_SIZE[CURRENT]++
    GROUP_TESTS[CURRENT] += TESTS[file]
    GROUP_WEIGHT[CURRENT] += (file in BYTES) ? BYTES[file] : plan_bytes(file)
}

function plan_bytes(file,    line, bytes) {
    while ((getline line < file) > 0) bytes += length(line) + 1
    close(file)
    return bytes + 0
}

# plan_kind <file>: `widget`, `server` or `unit`, which never share with each
# other, or `alone` for a file that must not share a process.
function plan_kind(file,    line, bytes, head, alone, main, widget, tests, server, status) {
    if (file ~ /[^A-Za-z0-9_.\/-]/) return "alone"
    head = 1
    while ((status = (getline line < file)) > 0) {
        bytes += length(line) + 1
        if (line ~ /^[ \t]*\/\//) continue
        if (head && line ~ /^[ \t]*@/) alone = 1
        if (line ~ /^(library|import|export|part)[ \t;'"]/ || line ~ /main\(/) head = 0
        if (line ~ /^(void[ \t]+)?main\(\)[ \t]*\{/) main = 1
        if (line ~ /matchesGoldenFile|FontLoader|loadFontFromList/) alone = 1
        if (line ~ /testWidgets|TestWidgetsFlutterBinding/) widget = 1
        if (line ~ /testWidgets\(/) tests++
        if (line ~ /HttpServer|ServerSocket|HttpOverrides/) server = 1
    }
    close(file)
    if (status < 0) {
        fail(1, "ERROR: cannot read '" file "'.")
        return "alone"
    }
    BYTES[file] = bytes + 0
    TESTS[file] = tests + 0
    if (alone || !main || (widget && server) || tests >= WIDGET_TESTS_PER_PROCESS) return "alone"
    return server ? "server" : (widget ? "widget" : "unit")
}

# The directory whose flutter_test_config.dart `flutter test` would load for
# the file, or the test directory itself when none is nearer.
function plan_config_dir(file,    dir) {
    dir = file
    while (sub(/\/[^\/]*$/, "", dir) && length(dir) > length(root))
        if (dir in CONFIG) return dir
    return root
}

# Squared twice at the end, because without it names that count up (`page1`,
# `page2`, ...) hash to values that count up too, and are cut at even intervals
# or not at all. Every product stays below 2^53, where doubles are exact.
function plan_hash(text,    i, n, hash) {
    n = length(text)
    for (i = 1; i <= n; i++) hash = (hash * 8191 + ORD[substr(text, i, 1)]) % 2147483647
    for (i = 1; i <= 2; i++) {
        hash = hash % 94906249 + 1
        hash = (hash * hash) % 2147483647
    }
    return hash
}

# The heaviest process first, each to the lightest shard so far; then the order
# each shard starts them in, which is a process's number (split.sh).
function plan_shards(    keys, g, i, s, best, load, size, heavy, light, beside, number) {
    for (g = 1; g <= GROUPS; g++)
        keys[g] = sprintf("%015.0f %s\t%.0f", 100000000000000 - GROUP_WEIGHT[g], GROUP_FIRST[g], g)
    sort_strings(keys, GROUPS)
    for (i = 1; i <= GROUPS; i++) {
        g = substr(keys[i], index(keys[i], "\t") + 1) + 0
        best = 1
        for (s = 2; s <= shards; s++) if (load[s] + 0 < load[best] + 0) best = s
        load[best] += GROUP_WEIGHT[g]
        SHARD[g] = best
        BY_WEIGHT[best, ++size[best]] = g
    }
    # A heavy process, then light ones until they take as long, then the next
    # heavy one: two heavy ones side by side are the peak of the job's memory.
    # The middle ones come last, so no tester is left with a long one alone.
    for (s = 1; s <= shards; s++) {
        heavy = 1
        light = size[s]
        beside = 0
        while (heavy <= light) {
            if (beside > 0) {
                g = BY_WEIGHT[s, light--]
                beside -= GROUP_WEIGHT[g]
            } else {
                g = BY_WEIGHT[s, heavy++]
                beside = GROUP_WEIGHT[g]
            }
            RANK[g] = ++number
        }
    }
}
