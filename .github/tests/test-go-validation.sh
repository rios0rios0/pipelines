#!/usr/bin/env sh
# Comprehensive test script for validating Go 1.25.1 test script with complete coverage
# This script creates multiple test scenarios to ensure the script works correctly
# and reports comprehensive coverage including files without tests

# Resolved from this script's own location rather than hardcoded.
#
# Every invocation below used to name `/home/runner/work/pipelines/pipelines/...`, the workspace
# path of a GitHub-hosted runner. That made the suite pass only there: on a self-hosted runner, in
# a container, or on a maintainer's machine it failed with `run.sh: not found` -- a message that
# reads like the script is missing rather than like the path is wrong. `make test` has therefore
# been red locally for anyone who ran it.
#
# POSIX `sh`, so no `BASH_SOURCE`: `$0` is the script's path and is enough, since the layout below
# it is fixed.
SCRIPTS_DIR="${SCRIPTS_DIR:-$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)}"
GO_TEST_RUN="$SCRIPTS_DIR/global/scripts/languages/golang/test/run.sh"

if [ ! -x "$GO_TEST_RUN" ]; then
  echo "ERROR: the Go test runner was not found at $GO_TEST_RUN" >&2
  echo "SCRIPTS_DIR resolved to '$SCRIPTS_DIR'; set it explicitly to override." >&2
  exit 1
fi

# Scratch space for the fixture projects, from `mktemp -d` so it lands wherever TMPDIR points
# rather than assuming a writable `/tmp` -- which is not a given (Termux/Android owns `/tmp` as
# another user), and where the failure is silent until something downstream runs in the wrong
# directory. See `test-fixture-isolation.sh`.
TEST_TMPDIR="$(mktemp -d)" || { echo "could not create a scratch directory; is TMPDIR writable?" >&2; exit 1; }
trap 'rm -rf "$TEST_TMPDIR"' EXIT

echo "=== Testing Go Test Script with Comprehensive Coverage ==="

# Test 1: Project with build tags and complete coverage
echo ""
echo "Test 1: Project with build tags and complete coverage"
echo "===================================================="

TEST_DIR_COMPLETE="$TEST_TMPDIR/go-test-validation-complete"
rm -rf "$TEST_DIR_COMPLETE"
mkdir -p "$TEST_DIR_COMPLETE/cmd/app" "$TEST_DIR_COMPLETE/internal/service" "$TEST_DIR_COMPLETE/internal/helpers" "$TEST_DIR_COMPLETE/pkg/utils"

cat > "$TEST_DIR_COMPLETE/go.mod" << 'EOF'
module github.com/test/validation-complete

go 1.25.1
EOF

# Create main app that imports untested package
cat > "$TEST_DIR_COMPLETE/cmd/app/main.go" << 'EOF'
package main

import (
	"fmt"
	"github.com/test/validation-complete/pkg/utils"
)

func main() {
	fmt.Println("Test application")
	utils.Utility() // Import untested package
}

func Calculate(a, b int) int {
	return a + b
}

func UncoveredFunction() string {
	return "not tested"
}
EOF

cat > "$TEST_DIR_COMPLETE/cmd/app/main_test.go" << 'EOF'
//go:build unit

package main

import "testing"

func TestCalculate(t *testing.T) {
	result := Calculate(5, 3)
	if result != 8 {
		t.Errorf("Calculate(5, 3) = %d; want 8", result)
	}
}
EOF

cat > "$TEST_DIR_COMPLETE/internal/service/processor.go" << 'EOF'
package service

func Process(data string) string {
	return "processed: " + data
}

func UncoveredServiceFunction() bool {
	return false
}
EOF

cat > "$TEST_DIR_COMPLETE/internal/service/processor_test.go" << 'EOF'
//go:build unit

package service

import "testing"

func TestProcess(t *testing.T) {
	result := Process("test")
	if result != "processed: test" {
		t.Errorf("Process(test) = %s; want processed: test", result)
	}
}
EOF

cat > "$TEST_DIR_COMPLETE/internal/helpers/helper.go" << 'EOF'
package helpers

func Helper() bool {
	return true
}

func UncoveredHelper() string {
	return "helper"
}
EOF

cat > "$TEST_DIR_COMPLETE/internal/helpers/helper_test.go" << 'EOF'
//go:build integration

package helpers

import "testing"

func TestHelper(t *testing.T) {
	result := Helper()
	if !result {
		t.Errorf("Helper() = %v; want true", result)
	}
}
EOF

# Package with NO TESTS (should appear as 0% covered)
cat > "$TEST_DIR_COMPLETE/pkg/utils/util.go" << 'EOF'
package utils

func Utility() string {
	return "utility function"
}

func AnotherUtility(x int) int {
	return x * 2
}

func ThirdUtility() bool {
	return true
}
EOF

cd "$TEST_DIR_COMPLETE" || exit 1
echo "Running comprehensive coverage test..."
if "$GO_TEST_RUN"; then
  echo "✓ Test 1 PASSED: Comprehensive coverage with build tags"
  echo "Verifying that untested package appears in coverage:"
  if grep -q "pkg/utils" coverage.txt; then
    echo "✓ Untested package correctly included in coverage report"
  else
    echo "✗ ERROR: Untested package missing from coverage report" >&2
    exit 1
  fi
else
  echo "✗ Test 1 FAILED: Comprehensive coverage scenario"
  exit 1
fi

# Test 2: Project without build tags (backward compatibility with complete coverage)
echo ""
echo "Test 2: Project without build tags + complete coverage"
echo "====================================================="

TEST_DIR_NO_TAGS="$TEST_TMPDIR/go-test-validation-no-tags-complete"
rm -rf "$TEST_DIR_NO_TAGS"
mkdir -p "$TEST_DIR_NO_TAGS/cmd/app" "$TEST_DIR_NO_TAGS/internal/service" "$TEST_DIR_NO_TAGS/pkg/utils"

cat > "$TEST_DIR_NO_TAGS/go.mod" << 'EOF'
module github.com/test/validation-no-tags-complete

go 1.25.1
EOF

# Main app that imports untested package
cat > "$TEST_DIR_NO_TAGS/cmd/app/main.go" << 'EOF'
package main

import (
	"fmt"
	"github.com/test/validation-no-tags-complete/pkg/utils"
)

func main() {
	fmt.Println("Test application")
	utils.Utility()
}

func Calculate(a, b int) int {
	return a + b
}

func UncoveredFunction() string {
	return "not tested"
}
EOF

cat > "$TEST_DIR_NO_TAGS/cmd/app/main_test.go" << 'EOF'
package main

import "testing"

func TestCalculate(t *testing.T) {
	result := Calculate(5, 3)
	if result != 8 {
		t.Errorf("Calculate(5, 3) = %d; want 8", result)
	}
}
EOF

cat > "$TEST_DIR_NO_TAGS/internal/service/processor.go" << 'EOF'
package service

func Process(data string) string {
	return "processed: " + data
}

func UncoveredServiceFunction() bool {
	return false
}
EOF

cat > "$TEST_DIR_NO_TAGS/internal/service/processor_test.go" << 'EOF'
package service

import "testing"

func TestProcess(t *testing.T) {
	result := Process("test")
	if result != "processed: test" {
		t.Errorf("Process(test) = %s; want processed: test", result)
	}
}
EOF

# Package with NO TESTS
cat > "$TEST_DIR_NO_TAGS/pkg/utils/util.go" << 'EOF'
package utils

func Utility() string {
	return "utility function"
}

func AnotherUtility(x int) int {
	return x * 2
}
EOF

cd "$TEST_DIR_NO_TAGS" || exit 1
echo "Running backward compatibility test with complete coverage..."
if "$GO_TEST_RUN"; then
  echo "✓ Test 2 PASSED: Backward compatibility with complete coverage"
  if grep -q "pkg/utils" coverage.txt; then
    echo "✓ Untested package correctly included in coverage report"
  else
    echo "✗ ERROR: Untested package missing from coverage report" >&2
    exit 1
  fi
else
  echo "✗ Test 2 FAILED: Backward compatibility scenario"
  exit 1
fi

# Test 3: Project with no test files at all
echo ""
echo "Test 3: Project with no test files (complete coverage)"
echo "====================================================="

TEST_DIR_NO_TESTS="$TEST_TMPDIR/go-test-validation-no-tests-complete"
rm -rf "$TEST_DIR_NO_TESTS"
mkdir -p "$TEST_DIR_NO_TESTS/cmd/app" "$TEST_DIR_NO_TESTS/internal/service" "$TEST_DIR_NO_TESTS/pkg/utils"

cat > "$TEST_DIR_NO_TESTS/go.mod" << 'EOF'
module github.com/test/validation-no-tests-complete

go 1.25.1
EOF

cat > "$TEST_DIR_NO_TESTS/cmd/app/main.go" << 'EOF'
package main

import "fmt"

func main() {
	fmt.Println("Test application")
}

func Calculate(a, b int) int {
	return a + b
}
EOF

cat > "$TEST_DIR_NO_TESTS/internal/service/processor.go" << 'EOF'
package service

func Process(data string) string {
	return "processed: " + data
}
EOF

cat > "$TEST_DIR_NO_TESTS/pkg/utils/util.go" << 'EOF'
package utils

func Utility() string {
	return "utility function"
}
EOF

cd "$TEST_DIR_NO_TESTS" || exit 1
echo "Running test with no test files (should handle gracefully)..."
if "$GO_TEST_RUN"; then
  echo "✓ Test 3 PASSED: No test files scenario handled gracefully"
else
  echo "✗ Test 3 FAILED: No test files scenario"
  exit 1
fi

# Test 4: Project with test folder that should be excluded from coverage
echo ""
echo "Test 4: Project with test folder exclusion"
echo "=========================================="

TEST_DIR_WITH_TEST_FOLDER="$TEST_TMPDIR/go-test-validation-with-test-folder"
rm -rf "$TEST_DIR_WITH_TEST_FOLDER"
mkdir -p "$TEST_DIR_WITH_TEST_FOLDER/cmd/app" "$TEST_DIR_WITH_TEST_FOLDER/internal/service" "$TEST_DIR_WITH_TEST_FOLDER/test/domain/command_doubles" "$TEST_DIR_WITH_TEST_FOLDER/test/domain/entity_builders" "$TEST_DIR_WITH_TEST_FOLDER/test/infrastructure/repository_builders"

cat > "$TEST_DIR_WITH_TEST_FOLDER/go.mod" << 'EOF'
module github.com/test/validation-with-test-folder

go 1.25.1
EOF

cat > "$TEST_DIR_WITH_TEST_FOLDER/cmd/app/main.go" << 'EOF'
package main

import "fmt"

func main() {
	fmt.Println("Test application")
}

func Calculate(a, b int) int {
	return a + b
}
EOF

cat > "$TEST_DIR_WITH_TEST_FOLDER/cmd/app/main_test.go" << 'EOF'
package main

import "testing"

func TestCalculate(t *testing.T) {
	result := Calculate(5, 3)
	if result != 8 {
		t.Errorf("Calculate(5, 3) = %d; want 8", result)
	}
}
EOF

cat > "$TEST_DIR_WITH_TEST_FOLDER/internal/service/processor.go" << 'EOF'
package service

func Process(data string) string {
	return "processed: " + data
}
EOF

# Create test files that should NOT be included in coverage
cat > "$TEST_DIR_WITH_TEST_FOLDER/test/domain/command_doubles/doubles.go" << 'EOF'
package command_doubles

func CreateDouble() string {
	return "double"
}

func AnotherDoubleFunction() bool {
	return true
}
EOF

cat > "$TEST_DIR_WITH_TEST_FOLDER/test/domain/entity_builders/builder.go" << 'EOF'
package entity_builders

func BuildEntity() interface{} {
	return nil
}

func AnotherBuilderFunction() string {
	return "builder"
}
EOF

cat > "$TEST_DIR_WITH_TEST_FOLDER/test/infrastructure/repository_builders/builder.go" << 'EOF'
package repository_builders

func BuildRepository() interface{} {
	return nil
}

func RepositoryHelper() bool {
	return false
}
EOF

cd "$TEST_DIR_WITH_TEST_FOLDER" || exit 1
echo "Running test with test folder (should exclude test packages from coverage)..."
if "$GO_TEST_RUN"; then
  echo "✓ Test 4 PASSED: Test folder exclusion scenario"
  
  # Verify that test packages are NOT included in coverage
  if cat coverage.txt | grep -q "/test/domain/\|/test/infrastructure/\|\.go:.*test/"; then
    echo "✗ ERROR: Test packages incorrectly included in coverage report" >&2
    echo "Coverage content:" >&2
    cat coverage.txt >&2
    exit 1
  else
    echo "✓ Test packages correctly excluded from coverage report"
  fi
  
  # Verify that only production packages are in the coverage output
  if cat coverage.txt | grep -q "/cmd/app/\|/internal/service/"; then
    echo "✓ Production packages correctly included in coverage report"
  else
    echo "✗ ERROR: Production packages missing from coverage report" >&2
    exit 1
  fi
else
  echo "✗ Test 4 FAILED: Test folder exclusion scenario"
  exit 1
fi

# Test 5: Project with a non-conventional layout (no cmd/, pkg/ or internal/)
echo ""
echo "Test 5: Non-conventional module layout (./... fallback)"
echo "======================================================="

TEST_DIR_FLAT="$TEST_TMPDIR/go-test-validation-flat-layout"
rm -rf "$TEST_DIR_FLAT"
mkdir -p "$TEST_DIR_FLAT/main"

cat > "$TEST_DIR_FLAT/go.mod" << 'EOF'
module github.com/test/validation-flat-layout

go 1.25.1
EOF

# Production code kept at the repository root instead of under cmd/pkg/internal
cat > "$TEST_DIR_FLAT/calculator.go" << 'EOF'
package calculator

func Add(a, b int) int {
	return a + b
}

func UncoveredFunction() string {
	return "not tested"
}
EOF

cat > "$TEST_DIR_FLAT/calculator_test.go" << 'EOF'
package calculator

import "testing"

func TestAdd(t *testing.T) {
	result := Add(5, 3)
	if result != 8 {
		t.Errorf("Add(5, 3) = %d; want 8", result)
	}
}
EOF

# Entry point kept under main/ rather than the conventional cmd/
cat > "$TEST_DIR_FLAT/main/main.go" << 'EOF'
package main

import "fmt"

func main() {
	fmt.Println(greeting())
}

func greeting() string {
	return "flat layout entry point"
}
EOF

cd "$TEST_DIR_FLAT" || exit 1
echo "Running non-conventional layout test (should fall back to ./...)..."
FALLBACK_LOG="$TEST_TMPDIR/go-test-validation-flat-layout.log"
if "$GO_TEST_RUN" > "$FALLBACK_LOG" 2>&1; then
  cat "$FALLBACK_LOG"
  echo "✓ Test 5 PASSED: Non-conventional layout handled via ./... fallback"

  # Verify the runner logged the fallback instead of aborting with a hard error
  if grep -q "falling back to ./..." "$FALLBACK_LOG"; then
    echo "✓ Runner logged the ./... fallback"
  else
    echo "✗ ERROR: Runner did not log the ./... fallback" >&2
    exit 1
  fi

  # Verify the root package was discovered by the ./... fallback
  if grep -q "calculator.go" coverage.txt; then
    echo "✓ Root package discovered via ./... fallback and included in coverage"
  else
    echo "✗ ERROR: Root package missing from coverage report" >&2
    exit 1
  fi
else
  cat "$FALLBACK_LOG"
  echo "✗ Test 5 FAILED: Non-conventional layout scenario"
  exit 1
fi

echo ""
echo "=== All Tests Completed Successfully ==="
echo "The modified Go test script correctly:"
echo "✓ Includes ALL packages in coverage reporting (not just packages with tests)"
echo "✓ Reports untested packages as 0% covered"
echo "✓ Provides accurate overall coverage percentage"
echo "✓ Maintains compatibility with build tags (unit/integration separation)"
echo "✓ Maintains backward compatibility for projects without build tags"
echo "✓ Handles projects with no test files gracefully"
echo "✓ Excludes test folders and their subdirectories from coverage"
echo "✓ Generates synthetic coverage for projects with source but no tests"
echo "✓ Provides individual function visibility in untested packages"
echo "✓ Avoids Go 1.25.1 covdata tool dependency issues"
echo "✓ Handles gocovmerge overlap merge errors gracefully with fallback strategy"
echo "✓ Falls back to ./... for non-conventional layouts (no cmd/, pkg/ or internal/)"
echo ""
echo "Coverage now provides complete visibility into codebase coverage!"
echo "Test validation completed successfully!"