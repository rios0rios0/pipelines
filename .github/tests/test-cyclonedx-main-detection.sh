#!/usr/bin/env bash
# Validation script for the Go CycloneDX generator's entry-point detection.
#
# The script under test picks between `cyclonedx-gomod app` (one binary) and
# `cyclonedx-gomod mod` (the whole module). `app -main` accepts exactly ONE path, so a module
# with two entry points used to hand it a newline-separated list and abort with
# `invalid options: - main: "..." does not exist`, producing no BOM at all.
#
# The same script also normalises the repository state cyclonedx-gomod reads. Azure DevOps'
# checkout leaves `extensions.worktreeConfig=true` with `core.repositoryformatversion=0`, a
# pairing go-git rejects, so `app` produced no BOM and `mod` produced an unversioned one.
#
# `cyclonedx-gomod` itself is not invoked here: the decision, not the tool, is what regressed.
# A stub on PATH records the command line the script would have run.

set -euo pipefail

GO_MAIN_LINE='package main'

echo "=== Testing Go CycloneDX entry-point detection ==="
echo ""

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CYCLONEDX_SCRIPT="$REPO_ROOT/global/scripts/languages/golang/cyclonedx/run.sh"

# The script builds one Go helper from this checkout (the license-id rewrite it runs on the BOM,
# `make test ONLY=cyclonedx-licenses`), so the `go` shim below hands every command it does not fake
# to the real toolchain.
REAL_GO="$(command -v go)" || {
  echo "Go is required: the generator builds its license helper from this checkout" >&2
  exit 1
}

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

TESTS_PASSED=0
TESTS_FAILED=0

print_result() {
  local result=$1
  local message=$2
  if [[ "$result" == 0 ]]; then
    echo -e "${GREEN}  PASS: $message${NC}"
    ((TESTS_PASSED++)) || true
  else
    echo -e "${RED}  FAIL: $message${NC}"
    ((TESTS_FAILED++)) || true
  fi
}

TEST_DIR="$(mktemp -d)" || exit 1
cleanup() { rm -rf "$TEST_DIR"; }
trap cleanup EXIT

# A fake GOPATH whose bin/ holds a cyclonedx-gomod that only records its arguments, plus a `go`
# that answers `go env GOPATH`, swallows `go install` so nothing is downloaded, and passes the
# helper's build to the real Go.
FAKE_GOPATH="$TEST_DIR/gopath"
mkdir -p "$FAKE_GOPATH/bin" "$TEST_DIR/shim"

cat > "$FAKE_GOPATH/bin/cyclonedx-gomod" <<'STUB'
#!/usr/bin/env bash
# Record the invocation and the directory it ran in, one line each per call, then write a
# placeholder BOM at the -output path.
echo "$@" >> "$INVOCATION_LOG"
pwd >> "$INVOCATION_LOG.cwd"
previous=""
for arg in "$@"; do
  if [ "$previous" = "-output" ]; then
    mkdir -p "$(dirname "$arg")"
    echo '{}' > "$arg"
  fi
  previous="$arg"
done
STUB
chmod +x "$FAKE_GOPATH/bin/cyclonedx-gomod"

cat > "$TEST_DIR/shim/go" <<STUB
#!/usr/bin/env bash
case "\$1 \${2:-}" in
  "env GOPATH") echo "$FAKE_GOPATH" ;;
  "install "*) exit 0 ;;
  *) exec "$REAL_GO" "\$@" ;;
esac
STUB
chmod +x "$TEST_DIR/shim/go"

# Run the generator inside a throwaway module laid out by the caller.
# Usage: run_generator <workdir>
run_generator() {
  local workdir="$1"
  export INVOCATION_LOG="$workdir/invocation.log"
  : > "$INVOCATION_LOG"
  : > "$INVOCATION_LOG.cwd"

  (
    cd "$workdir" || exit 1
    PATH="$TEST_DIR/shim:$PATH" \
    GOPATH="$FAKE_GOPATH" \
    SCRIPTS_DIR="$REPO_ROOT" \
    REPORT_PATH="build/reports" \
    PREFIX="" \
      sh "$CYCLONEDX_SCRIPT" > "$workdir/stdout.log" 2>&1
  )
}

new_module() {
  local workdir
  workdir="$(mktemp -d "$TEST_DIR/module-XXXXXX")" || exit 1
  printf 'module example.test\n\ngo 1.24\n' > "$workdir/go.mod"
  echo "$workdir"
}

# =============================================================================
# Test 1: one entry point -> `app` mode, with that single path
# =============================================================================
echo "TEST 1: a module with ONE main package uses 'app' mode"
workdir="$(new_module)"
mkdir -p "$workdir/cmd"
echo "$GO_MAIN_LINE" > "$workdir/cmd/main.go"
run_generator "$workdir"
invocation="$(cat "$workdir/invocation.log")"
if [[ "$invocation" == app\ * ]] && [[ "$invocation" == *"-main ./cmd"* ]]; then
  print_result 0 "single main package resolves to 'app -main ./cmd'"
else
  print_result 1 "expected 'app ... -main ./cmd', got: $invocation"
fi

# =============================================================================
# Test 2: two entry points -> `mod` mode, and never a multi-line -main
# =============================================================================
echo "TEST 2: a module with TWO main packages falls back to 'mod' mode"
workdir="$(new_module)"
mkdir -p "$workdir/cmd" "$workdir/cmd/worker"
echo "$GO_MAIN_LINE" > "$workdir/cmd/main.go"
echo "$GO_MAIN_LINE" > "$workdir/cmd/worker/main.go"
run_generator "$workdir"
invocation="$(cat "$workdir/invocation.log")"
if [[ "$invocation" == mod\ * ]]; then
  print_result 0 "two main packages resolve to 'mod' mode"
else
  print_result 1 "expected 'mod ...', got: $invocation"
fi

if [[ "$invocation" != *"-main"* ]]; then
  print_result 0 "'mod' mode passes no -main flag"
else
  print_result 1 "-main must not be passed in 'mod' mode: $invocation"
fi

# The regression itself: a newline-separated list reaching -main.
if [[ "$(wc -l < "$workdir/invocation.log")" -eq 1 ]]; then
  print_result 0 "the invocation is a single line (no multi-line -main value)"
else
  print_result 1 "the invocation spans several lines: $invocation"
fi

# =============================================================================
# Test 3: two entry points still produce a BOM
# =============================================================================
echo "TEST 3: a module with two main packages still writes a BOM"
if [[ -f "$workdir/build/reports/bom.json" ]]; then
  print_result 0 "bom.json exists for a multi-entry-point module"
else
  print_result 1 "no bom.json was written: $(cat "$workdir/stdout.log")"
fi

# =============================================================================
# Test 4: a pkg/ directory keeps taking `mod` mode, unchanged
# =============================================================================
echo "TEST 4: a module with a pkg/ directory uses 'mod' mode"
workdir="$(new_module)"
mkdir -p "$workdir/pkg" "$workdir/cmd"
echo 'package example' > "$workdir/pkg/example.go"
echo "$GO_MAIN_LINE" > "$workdir/cmd/main.go"
run_generator "$workdir"
invocation="$(cat "$workdir/invocation.log")"
if [[ "$invocation" == mod\ * ]]; then
  print_result 0 "pkg/ takes precedence and resolves to 'mod' mode"
else
  print_result 1 "expected 'mod ...', got: $invocation"
fi

# =============================================================================
# Test 5: no entry point at all -> a clear failure, not a silent empty BOM
# =============================================================================
echo "TEST 5: a module with NO main package fails loudly"
workdir="$(new_module)"
mkdir -p "$workdir/internal"
echo 'package internal' > "$workdir/internal/example.go"
if run_generator "$workdir"; then
  print_result 1 "expected a non-zero exit when no main package exists"
else
  print_result 0 "a module with no main package exits non-zero"
fi

if grep -q "Could not find a main package in the Go module" "$workdir/stdout.log"; then
  print_result 0 "the failure names the missing entry point"
else
  print_result 1 "the failure message is missing: $(cat "$workdir/stdout.log")"
fi

# =============================================================================
# Test 6: the Azure DevOps checkout leftover is cleared before the tool runs
# =============================================================================
echo "TEST 6: a non-sparse repo carrying extensions.worktreeConfig has it cleared"
workdir="$(new_module)"
mkdir -p "$workdir/cmd"
echo "$GO_MAIN_LINE" > "$workdir/cmd/main.go"
(
  cd "$workdir" || exit 1
  git init -q .
  # Exactly the state `git sparse-checkout disable` leaves on an Azure DevOps
  # agent: the extension declared while core.repositoryformatversion stays 0.
  git config extensions.worktreeConfig true
)
run_generator "$workdir"
leftover="$(cd "$workdir" && git config --local --get extensions.worktreeConfig 2>/dev/null || true)"
if [[ -z "$leftover" ]]; then
  print_result 0 "extensions.worktreeConfig is cleared for a non-sparse worktree"
else
  print_result 1 "extensions.worktreeConfig survived as '$leftover'"
fi

if [[ -f "$workdir/build/reports/bom.json" ]]; then
  print_result 0 "a BOM is still written once the config is normalised"
else
  print_result 1 "no bom.json was written: $(cat "$workdir/stdout.log")"
fi

# =============================================================================
# Test 7: a genuinely sparse worktree keeps the extension it depends on
# =============================================================================
echo "TEST 7: a sparse worktree keeps extensions.worktreeConfig"
workdir="$(new_module)"
mkdir -p "$workdir/cmd"
echo "$GO_MAIN_LINE" > "$workdir/cmd/main.go"
(
  cd "$workdir" || exit 1
  git init -q .
  git add -A
  git -c user.email=test@example.test -c user.name=test -c commit.gpgsign=false commit -qm init
  git sparse-checkout init --cone
  git sparse-checkout set cmd
)
run_generator "$workdir"
kept="$(cd "$workdir" && git config --local --get extensions.worktreeConfig 2>/dev/null || true)"
if [[ "$kept" = "true" ]]; then
  print_result 0 "a sparse worktree keeps its load-bearing extension"
else
  print_result 1 "the extension the sparse worktree depends on was removed"
fi

# =============================================================================
# Test 8: outside a git repository the generator still runs
# =============================================================================
echo "TEST 8: a non-git working directory still produces a BOM"
workdir="$(new_module)"
mkdir -p "$workdir/cmd"
echo "$GO_MAIN_LINE" > "$workdir/cmd/main.go"
run_generator "$workdir"
if [[ -f "$workdir/build/reports/bom.json" ]]; then
  print_result 0 "the absence of a git repository is not an error"
else
  print_result 1 "no bom.json was written: $(cat "$workdir/stdout.log")"
fi

# =============================================================================
# Test 9: an entry point whose `func main` is not in a file called main.go (KI-07)
# =============================================================================
echo "TEST 9: a main package in main/bootstrap.go is found"
workdir="$(new_module)"
mkdir -p "$workdir/main" "$workdir/internal"
printf 'package main\n\nfunc main() {}\n' > "$workdir/main/bootstrap.go"
echo 'package internal' > "$workdir/internal/example.go"
run_generator "$workdir" || true
invocation="$(cat "$workdir/invocation.log")"
if [[ "$invocation" == app\ * ]] && [[ "$invocation" == *"-main ./main" ]]; then
  print_result 0 "the AWS SAM layout resolves to 'app -main ./main'"
else
  print_result 1 "expected 'app ... -main ./main', got: $invocation $(cat "$workdir/stdout.log")"
fi

# =============================================================================
# Test 10: what the build skips is not an entry point
# =============================================================================
echo "TEST 10: a //go:build ignore generator and a nested module's main.go are not entry points"
workdir="$(new_module)"
mkdir -p "$workdir/cmd" "$workdir/internal/gen" "$workdir/tools"
echo "$GO_MAIN_LINE" > "$workdir/cmd/main.go"
echo 'package gen' > "$workdir/internal/gen/doc.go"
printf '//go:build ignore\n\npackage main\n' > "$workdir/internal/gen/generate.go"
printf 'module example.test/tools\n\ngo 1.24\n' > "$workdir/tools/go.mod"
echo "$GO_MAIN_LINE" > "$workdir/tools/main.go"
run_generator "$workdir" || true
invocation="$(cat "$workdir/invocation.log")"
if [[ "$invocation" == app\ * ]] && [[ "$invocation" == *"-main ./cmd" ]]; then
  print_result 0 "only the module's own main package counts: 'app -main ./cmd'"
else
  print_result 1 "expected 'app ... -main ./cmd', got: $invocation $(cat "$workdir/stdout.log")"
fi

# =============================================================================
# Test 11: a main package at the module root
# =============================================================================
echo "TEST 11: a main package at the module root resolves to '-main .'"
workdir="$(new_module)"
echo "$GO_MAIN_LINE" > "$workdir/main.go"
run_generator "$workdir" || true
invocation="$(cat "$workdir/invocation.log")"
if [[ "$invocation" == app\ * ]] && [[ "$invocation" == *"-main ." ]]; then
  print_result 0 "the root package resolves to 'app -main .'"
else
  print_result 1 "expected 'app ... -main .', got: $invocation $(cat "$workdir/stdout.log")"
fi

# =============================================================================
# Test 12: no go.mod at the root -- one BOM per module (KI-08)
# =============================================================================
echo "TEST 12: a repository of several modules and none at the root gets one BOM per module"
workdir="$(mktemp -d "$TEST_DIR/modules-XXXXXX")" || exit 1
mkdir -p "$workdir/api/cmd" "$workdir/lib" "$workdir/lib/tools/cmd/a" "$workdir/lib/tools/cmd/b" \
  "$workdir/vendor/example.test/dep" "$workdir/testdata/fixture" "$workdir/.go/pkg/mod/example.test/cached"
printf 'module example.test/api\n\ngo 1.24\n' > "$workdir/api/go.mod"
echo "$GO_MAIN_LINE" > "$workdir/api/cmd/main.go"
printf 'module example.test/lib\n\ngo 1.24\n' > "$workdir/lib/go.mod"
echo 'package lib' > "$workdir/lib/lib.go"
printf 'module example.test/lib/tools\n\ngo 1.24\n' > "$workdir/lib/tools/go.mod"
echo "$GO_MAIN_LINE" > "$workdir/lib/tools/cmd/a/main.go"
echo "$GO_MAIN_LINE" > "$workdir/lib/tools/cmd/b/main.go"
for skipped in vendor/example.test/dep testdata/fixture .go/pkg/mod/example.test/cached; do
  printf 'module example.test/skipped\n\ngo 1.24\n' > "$workdir/$skipped/go.mod"
done
if run_generator "$workdir"; then
  print_result 0 "the generator exits 0"
else
  print_result 1 "the generator failed: $(cat "$workdir/stdout.log")"
fi
written="$(cd "$workdir/build/reports" && find . -name bom.json | sort | tr '\n' ' ')"
if [[ "$written" = "./modules/api/bom.json ./modules/lib/bom.json ./modules/lib/tools/bom.json " ]]; then
  print_result 0 "one BOM per module, nested module included, under build/reports/modules"
else
  print_result 1 "expected the three module BOMs, got: $written $(cat "$workdir/stdout.log")"
fi
cwds="$(sed "s|^$workdir/||" "$workdir/invocation.log.cwd" | tr '\n' ' ')"
if [[ "$cwds" = "api lib lib/tools " ]]; then
  print_result 0 "each module is described from its own directory, and vendor/, testdata/ and .go/ are skipped"
else
  print_result 1 "expected the runs in api, lib and lib/tools, got: $cwds"
fi
invocations="$(cat "$workdir/invocation.log")"
if [[ "$(sed -n 1p "$workdir/invocation.log")" == app\ *"-main ./cmd" ]] \
  && [[ "$(sed -n 2p "$workdir/invocation.log")" == mod\ * ]] \
  && [[ "$(sed -n 3p "$workdir/invocation.log")" == mod\ * ]]; then
  print_result 0 "a module takes 'app' for one main, 'mod' for several, and 'mod' as a library"
else
  print_result 1 "unexpected modes: $invocations"
fi
if [[ ! -e "$workdir/build/reports/bom.json" ]]; then
  print_result 0 "no repository-wide bom.json is written beside the module BOMs"
else
  print_result 1 "a bom.json was written at the root of the reports"
fi

# =============================================================================
# Test 13: no go.mod anywhere fails loudly
# =============================================================================
echo "TEST 13: a repository with no Go module at all fails loudly"
workdir="$(mktemp -d "$TEST_DIR/nomodule-XXXXXX")" || exit 1
mkdir -p "$workdir/cmd"
echo "$GO_MAIN_LINE" > "$workdir/cmd/main.go"
if run_generator "$workdir"; then
  print_result 1 "expected a non-zero exit when no go.mod exists"
else
  print_result 0 "a repository without a go.mod exits non-zero"
fi
if grep -q "Could not find a go.mod in" "$workdir/stdout.log"; then
  print_result 0 "the failure names the missing module"
else
  print_result 1 "the failure message is missing: $(cat "$workdir/stdout.log")"
fi

# =============================================================================
# Test 14: a layout change never leaves the other layout's BOMs behind
# =============================================================================
echo "TEST 14: each layout removes the BOMs the other one wrote"
workdir="$(new_module)"
mkdir -p "$workdir/cmd" "$workdir/build/reports/modules/old"
echo "$GO_MAIN_LINE" > "$workdir/cmd/main.go"
echo '{}' > "$workdir/build/reports/modules/old/bom.json"
run_generator "$workdir" || true
if [[ -f "$workdir/build/reports/bom.json" ]] && [[ ! -e "$workdir/build/reports/modules" ]]; then
  print_result 0 "a root module's run removes stale module BOMs"
else
  print_result 1 "stale module BOMs survived a root module's run: $(cd "$workdir" && find build -type f)"
fi

# =============================================================================
# Summary
# =============================================================================
echo ""
echo "=============================="
echo "Results: $TESTS_PASSED passed, $TESTS_FAILED failed"
echo "=============================="
[[ "$TESTS_FAILED" -eq 0 ]]
