#!/usr/bin/env bash
# Regression test for the Go runner's unit phase and a module's shared test
# kit (#803).
#
# A Go module may keep its test kit -- builders, in-memory doubles, fixtures --
# under a top-level `test/` directory, with unit tests that pin the kit itself:
# a double that must write what the real store writes. `go test ./...` runs
# them locally, but global/scripts/languages/golang/test/run.sh only ever named
# ./cmd/..., ./pkg/... and ./internal/..., so CI never did, and a broken double
# passed every pipeline.
#
# The cases drive the real run.sh against fixture modules and assert on what is
# observable: the unit phase's exit status, the tests the merged junit.xml
# holds (run.sh's exit trap deletes the per-phase junit-unit.xml, and the
# merged report also shows a test that ran twice),
# and the coverage profile, which must keep measuring the module's own code
# rather than the kit.
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")/../.." && pwd)" || exit 1
RUN_SH="$SCRIPT_DIR/global/scripts/languages/golang/test/run.sh"
EXIT_CODE=0
PASSED=0

echo "[test-go-test-kit] testing the unit phase's test-kit selection..." >&2

if [[ ! -f "$RUN_SH" ]]; then
    echo "[test-go-test-kit] FAIL: runner not found at $RUN_SH" >&2
    exit 1
fi

if ! command -v go > /dev/null 2>&1; then
    echo "[test-go-test-kit] SKIP: go is not on PATH." >&2
    exit 0
fi

SANDBOX="$(mktemp -d)" || exit 1
trap 'rm -rf "$SANDBOX"' EXIT

pass() { PASSED=$((PASSED + 1)); echo "[test-go-test-kit] PASS: $1" >&2; }
fail() { EXIT_CODE=1; echo "[test-go-test-kit] FAIL: $1" >&2; }

check() {
    local description="$1" actual="$2" expected="$3"

    if [[ "$actual" = "$expected" ]]; then
        pass "$description"
    else
        fail "$description"
        echo "    expected: [$expected]" >&2
        echo "    actual:   [$actual]" >&2
    fi
}

# A module with one production package under internal/ and a passing test.
write_module() {
    local dir="$1" module="$2"

    mkdir -p "$dir/internal/store" || return 1
    cat > "$dir/go.mod" << EOF
module $module

go 1.25
EOF
    cat > "$dir/internal/store/store.go" << 'EOF'
package store

func Name() string { return "store" }
EOF
    cat > "$dir/internal/store/store_test.go" << 'EOF'
package store

import "testing"

func TestName(t *testing.T) {
	if Name() != "store" {
		t.Fatal("unexpected name")
	}
}
EOF
}

# Adds a test kit whose double carries an untagged unit test, passing or not.
write_test_kit() {
    local dir="$1" verdict="$2"

    mkdir -p "$dir/test/doubles" || return 1
    cat > "$dir/test/doubles/double.go" << 'EOF'
package doubles

func Written() string { return "double" }
EOF
    if [[ "$verdict" = "pass" ]]; then
        cat > "$dir/test/doubles/double_test.go" << 'EOF'
package doubles

import "testing"

func TestKitDouble(t *testing.T) {
	if Written() != "double" {
		t.Fatal("the double drifted")
	}
}
EOF
    else
        cat > "$dir/test/doubles/double_test.go" << 'EOF'
package doubles

import "testing"

func TestKitDouble(t *testing.T) {
	t.Fatal("the double drifted from the real store")
}
EOF
    fi
}

# Runs the runner in $1, writing its log to $2; prints its exit status.
run_in() {
    local dir="$1" log="$2" status=0

    (cd "$dir" && "$RUN_SH") > "$log" 2>&1 || status=$?
    echo "$status"
}

# ── a failing test in the kit fails the unit phase ────────────────────────────
echo "== a failing untagged test under test/ fails the run ==" >&2
FAILING="$SANDBOX/failing"
write_module "$FAILING" example.com/failing || exit 1
write_test_kit "$FAILING" fail || exit 1
status="$(run_in "$FAILING" "$SANDBOX/failing.log")"
if [ "$status" -ne 0 ]; then
    pass "the runner exits non-zero when the test kit's own test fails"
else
    fail "the runner exits non-zero when the test kit's own test fails"
    tail -20 "$SANDBOX/failing.log" >&2
fi
check "the unit report names the kit's test" \
    "$(grep -c 'name="TestKitDouble"' "$FAILING/junit.xml" 2> /dev/null)" "1"

# ── a passing kit runs, and stays out of the coverage ─────────────────────────
echo "== a passing kit runs and stays out of the coverage profile ==" >&2
PASSING="$SANDBOX/passing"
write_module "$PASSING" example.com/passing || exit 1
write_test_kit "$PASSING" pass || exit 1
status="$(run_in "$PASSING" "$SANDBOX/passing.log")"
check "the runner passes when every test passes" "$status" "0"
check "the unit report names the kit's test" \
    "$(grep -c 'name="TestKitDouble"' "$PASSING/junit.xml" 2> /dev/null)" "1"
check "the unit report still names the module's own test" \
    "$(grep -c 'name="TestName"' "$PASSING/junit.xml" 2> /dev/null)" "1"
check "the coverage profile measures no file of the kit" \
    "$(grep -c '/test/doubles/' "$PASSING/coverage.txt" 2> /dev/null)" "0"
check "the coverage profile still measures the module's own code" \
    "$( (grep -q '/internal/store/store.go' "$PASSING/coverage.txt" 2> /dev/null && echo yes) || echo no)" "yes"

# ── a module without test/ is unchanged ───────────────────────────────────────
echo "== a module without test/ is tested as before ==" >&2
PLAIN="$SANDBOX/plain"
write_module "$PLAIN" example.com/plain || exit 1
status="$(run_in "$PLAIN" "$SANDBOX/plain.log")"
check "the runner passes" "$status" "0"
check "the runner announces no test kit" \
    "$(grep -c 'shared test kit' "$SANDBOX/plain.log")" "0"

# ── the ./... fall-back already holds the kit, so it is not named twice ───────
echo "== a module with only test/ falls back to ./... as before ==" >&2
KITONLY="$SANDBOX/kitonly"
mkdir -p "$KITONLY" || exit 1
cat > "$KITONLY/go.mod" << 'EOF'
module example.com/kitonly

go 1.25
EOF
cat > "$KITONLY/root.go" << 'EOF'
package kitonly

func Root() int { return 1 }
EOF
write_test_kit "$KITONLY" pass || exit 1
status="$(run_in "$KITONLY" "$SANDBOX/kitonly.log")"
check "the runner passes" "$status" "0"
check "the runner falls back to ./..." \
    "$(grep -c 'falling back to ./...' "$SANDBOX/kitonly.log")" "1"
check "the runner does not add ./test/... on top of ./..." \
    "$(grep -c 'shared test kit' "$SANDBOX/kitonly.log")" "0"
check "the kit's test runs once" \
    "$(grep -c 'name="TestKitDouble"' "$KITONLY/junit.xml" 2> /dev/null)" "1"

echo "" >&2
if [[ "$EXIT_CODE" -eq 0 ]]; then
    echo "[test-go-test-kit] all $PASSED checks passed" >&2
else
    echo "[test-go-test-kit] failures detected ($PASSED checks passed)" >&2
fi

exit "$EXIT_CODE"
