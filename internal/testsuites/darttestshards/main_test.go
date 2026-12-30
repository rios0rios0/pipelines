package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// repositoryRoot is where this repository's own files are: every case below is one of them, broken.
const repositoryRoot = "../../.."

const (
	libraryFile = workflows + "dart-library.yaml"
	readmeFile  = "README.md"
	agentsFile  = "AGENTS.md"
)

// change is one replacement in one file, made the first time `old` occurs at or after `from`.
type change struct{ file, from, old, new string }

// broken copies what the checker reads into a tree of its own and makes the changes there. A change
// whose text is not found fails the test: one that changes nothing would pass for the wrong reason.
func broken(t *testing.T, changes ...change) string {
	t.Helper()
	root := t.TempDir()
	files := []string{
		baseFile, libraryFile, actionFile, fixtureFile, splitFile, yarnFile, readmeFile, agentsFile,
	}
	for _, name := range files {
		content, err := os.ReadFile(filepath.Join(repositoryRoot, filepath.FromSlash(name)))
		require.NoError(t, err)
		text := string(content)
		for _, edit := range changes {
			if edit.file != name {
				continue
			}
			start := strings.Index(text, edit.from)
			require.GreaterOrEqual(t, start, 0, "no %q in %s", edit.from, name)
			require.Contains(t, text[start:], edit.old)
			text = text[:start] + strings.Replace(text[start:], edit.old, edit.new, 1)
		}
		path := filepath.Join(root, filepath.FromSlash(name))
		require.NoError(t, os.MkdirAll(filepath.Dir(path), 0o750))
		require.NoError(t, os.WriteFile(path, []byte(text), 0o600))
	}
	return root
}

func TestCheck(t *testing.T) {
	t.Parallel()

	t.Run("should report nothing when the files are this repository's own", func(t *testing.T) {
		t.Parallel()
		// given
		root := repositoryRoot

		// when
		findings, err := check(root)

		// then
		require.NoError(t, err)
		assert.Empty(t, findings)
	})

	const (
		plain  = "\n  tests-test_all:\n"
		shards = "\n  tests-test_all_shards:\n"
		merged = "\n  tests-test_all_merged:\n"
		gated  = "\n  gate:\n"
	)
	cases := []struct {
		when     string
		change   change
		expected string
	}{
		{"an input has another default",
			change{baseFile, "      test_files_per_process:\n", "default: 1", "default: 8"},
			"input\t" + baseFile + " does not declare `test_files_per_process` as an optional number defaulting to 1"},
		{"a composed workflow drops an input",
			change{libraryFile, "jobs:", "test_shards: ${{ inputs.test_shards }}", "unused: 1"},
			"input\t" + libraryFile + " does not pass `test_shards` to dart.yaml, so its consumers' value is dropped"},
		{"the default job runs beside the shards",
			change{baseFile, plain, " && inputs.test_shards <= 1", ""},
			"default\ttests-test_all's `if` is not the fixture's with ` && inputs.test_shards <= 1`"},
		{"the default job changes",
			change{baseFile, plain, "timeout-minutes: ${{ inputs.test_timeout_minutes }}", "timeout-minutes: 60"},
			"default\ttests-test_all's `timeout-minutes` is not the fixture's"},
		{"the default job hands its action something else",
			change{baseFile, plain, "coverage_minimum: ${{ inputs.coverage_minimum }}", "coverage_minimum: 0"},
			"default\ttests-test_all hands the action another `coverage_minimum` than the fixture's"},
		{"a step of the default job changes",
			change{baseFile, plain, "continue-on-error: true", "continue-on-error: false"},
			"default\ttests-test_all's step 1 differs from the fixture's in `continue-on-error`"},
		{
			"the merge takes the default job's name",
			change{baseFile, merged, "tests > test:all (merged)", "tests > test:all"},
			"jobs\tthe jobs named 'tests > test:all' are [tests-test_all tests-test_all_merged], not tests-test_all alone",
		},
		{"the merge does not wait for the shards",
			change{baseFile, merged, ", 'tests-test_all_shards' ]", " ]"},
			"jobs\ttests-test_all_merged does not need tests-test_all_shards"},
		{"the gate does not read the merge",
			change{baseFile, gated, " 'tests-test_all_merged',", ""},
			"jobs\tgate does not need tests-test_all_merged, so it passes whatever that did"},
		{"a shard has no time limit",
			change{baseFile, shards, "    timeout-minutes: ${{ inputs.test_timeout_minutes }}\n", ""},
			"jobs\ttests-test_all_shards has no time limit of its own"},
		{"the first shard to fail stops the others",
			change{baseFile, shards, "fail-fast: false", "fail-fast: true"},
			"matrix\t`fail-fast` is not false, so the first shard to fail hides the others' failures"},
		{"an entry of the table is wrong",
			change{baseFile, shards, "[1,2,3,4],", "[1,2,3,3],"},
			"matrix\tentry 4 of the shard table is [1 2 3 3]"},
		{"the runner takes more shards than the table holds",
			change{splitFile, "DART_SPLIT_MAX=", "16", "32"},
			"matrix\tthe table ends at 16, and DART_SPLIT_MAX in split.sh does not"},
		{"the merge is skipped after a failed shard",
			change{baseFile, merged, "needs.tests-test_all_shards.result == 'failure' || ", ""},
			"gates\ttests-test_all_merged is skipped when a shard failed"},
		{"the merge is skipped after a shard ran out of time beside one that failed",
			change{baseFile, merged, " || needs.tests-test_all_shards.result == 'cancelled'", ""},
			"gates\ttests-test_all_merged is skipped when one shard failed and another ran out of time"},
		{"the merge runs in a cancelled run",
			change{baseFile, merged, "!cancelled() && (", "always() && ("},
			"gates\ttests-test_all_merged runs when the run was cancelled"},
		{
			"a shard judges the floor",
			change{baseFile, shards, "test_shard: ${{ matrix.shard }}",
				"test_shard: ${{ matrix.shard }}\n          coverage_minimum: ${{ inputs.coverage_minimum }}"},
			"steps\ttests-test_all_shards hands the action `coverage_minimum` as '${{ inputs.coverage_minimum }}', not ''",
		},
		{
			"the merge does not know how the shards ended",
			change{
				baseFile,
				merged,
				"test_shards_result: ${{ needs.tests-test_all_shards.result }}",
				"test_shards_result: success",
			},
			"steps\ttests-test_all_merged hands the action `test_shards_result` as 'success', not " +
				"'${{ needs.tests-test_all_shards.result }}'",
		},
		{"the merge publishes other reports",
			change{baseFile, merged, "header: 'coverage'", "header: 'merged'"},
			"steps\ttests-test_all_merged does not publish the reports as tests-test_all does, from step 3 on"},
		{"a shard that left nothing passes",
			change{baseFile, shards, "if-no-files-found: 'error'", "if-no-files-found: 'warn'"},
			"handoff\ta shard that left nothing uploads nothing and passes"},
		{
			"a refused upload passes",
			change{
				baseFile,
				shards,
				"        if: '!cancelled()'\n",
				"        if: '!cancelled()'\n        continue-on-error: true\n",
			},
			"handoff\ta hand-off that failed passes its job",
		},
		{"the artifacts have another name",
			change{baseFile, shards, "dart-shard-${{ matrix.shard }}", "shard-${{ matrix.shard }}"},
			"handoff\tthe artifacts are not one per shard, all unpacked into one directory"},
		{"the shards of a Yarn suite have the same name",
			change{yarnFile, shards, "coverage-shard-${{ matrix.shard }}", "dart-shard-${{ matrix.shard }}"},
			"handoff\ta merge would take the shards of the other ecosystem: dart-shard-* and dart-shard-*"},
		{"the name of the shards of a Yarn suite begins as theirs",
			change{yarnFile, shards, "coverage-shard-${{ matrix.shard }}", "dart-shard-js-${{ matrix.shard }}"},
			"handoff\ta merge would take the shards of the other ecosystem: dart-shard-* and dart-shard-js-*"},
		{"the default job downloads too",
			change{actionFile, "Download the results", "if: \"inputs.test_shard == 'merged'\"", "if: 'always()'"},
			"handoff\tthe download does not run in the merge, and there alone"},
		{"the documentation gives another range",
			change{readmeFile, "# " + readmeHeading, "from 1 to 16", "from 1 to 8"},
			"docs\tREADME.md's 'Running a Large Flutter Suite Faster' does not say 'from 1 to 16'"},
		{"the suite has no row",
			change{agentsFile, suiteRow, suiteRow, "| `other` |"},
			"docs\tAGENTS.md's suite table has no | `dart-test-shards` | row"},
	}
	for _, testCase := range cases {
		t.Run("should report it when "+testCase.when, func(t *testing.T) {
			t.Parallel()
			// given
			root := broken(t, testCase.change)

			// when
			findings, err := check(root)

			// then
			require.NoError(t, err)
			assert.Contains(t, findings, testCase.expected)
		})
	}

	t.Run("should fail when a file it reads is not there", func(t *testing.T) {
		t.Parallel()
		// given
		root := t.TempDir()

		// when
		_, err := check(root)

		// then
		require.ErrorIs(t, err, os.ErrNotExist)
	})
}

func TestRun(t *testing.T) {
	t.Parallel()

	cases := []struct {
		when      string
		arguments []string
		status    int
		stderr    string
	}{
		{"should pass when the repository keeps the contract", []string{repositoryRoot}, 0, ""},
		{"should refuse to run when no root is given", nil, exitUsage, "usage: darttestshards"},
		{
			"should fail when the root holds no workflow",
			[]string{"testdata-of-nothing"},
			exitFailed,
			"darttestshards: ",
		},
	}
	for _, testCase := range cases {
		t.Run(testCase.when, func(t *testing.T) {
			t.Parallel()
			// given
			var stdout, stderr bytes.Buffer

			// when
			status := run(testCase.arguments, &stdout, &stderr)

			// then
			assert.Equal(t, testCase.status, status)
			assert.Empty(t, stdout.String())
			assert.Contains(t, stderr.String(), testCase.stderr)
		})
	}
}
