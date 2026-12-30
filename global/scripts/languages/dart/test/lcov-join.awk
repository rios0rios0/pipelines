# Join LCOV tracefiles into one, with one record per source file and the hits
# of every run added up:
#
#   LC_ALL=C awk -f lcov-join.awk <lcov.info>...
#
# The converters beside this file merge repeated records themselves; whatever
# else reads `coverage/lcov.info` may not, and would take the last one.

function count(text) { return (text == "-") ? 0 : text + 0 }

/^SF:/ {
    f = substr($0, 4)
    if (!(f in SEEN)) {
        SEEN[f] = 1
        ORDER[++FILES] = f
    }
    next
}
/^DA:/ {
    split(substr($0, 4), part, ",")
    if (!((f, part[1]) in HITS)) LINE[f, ++LINES[f]] = part[1]
    HITS[f, part[1]] += part[2]
    next
}
/^BRDA:/ {
    split(substr($0, 6), part, ",")
    key = part[1] "," part[2] "," part[3]
    if (!((f, key) in TAKEN)) BRANCH[f, ++BRANCHES[f]] = key
    TAKEN[f, key] += count(part[4])
    next
}

END {
    for (i = 1; i <= FILES; i++) {
        f = ORDER[i]
        print "SF:" f
        covered = 0
        for (j = 1; j <= LINES[f]; j++) {
            hits = HITS[f, LINE[f, j]]
            if (hits > 0) covered++
            printf "DA:%s,%.0f\n", LINE[f, j], hits
        }
        printf "LF:%d\nLH:%d\n", LINES[f], covered
        if (BRANCHES[f]) {
            covered = 0
            for (j = 1; j <= BRANCHES[f]; j++) {
                hits = TAKEN[f, BRANCH[f, j]]
                if (hits > 0) covered++
                printf "BRDA:%s,%.0f\n", BRANCH[f, j], hits
            }
            printf "BRF:%d\nBRH:%d\n", BRANCHES[f], covered
        }
        print "end_of_record"
    }
}
