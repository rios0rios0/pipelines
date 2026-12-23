package main

import (
	"maps"
	"strings"
	"testing"

	"github.com/stretchr/testify/assert"
)

// gateScript is a gate script that passes every gateCase, written apart from the one the workflows
// carry so that these tests hold the check rather than that script.
func gateScript(passing string) string {
	return `results="$(printf '%s' "$NEEDS" | jq -r 'to_entries[] | "\(.key) \(.value.result)"')" &&
  [ -n "$results" ] || exit 1
! printf '%s\n' "$results" | grep -Ev ' (` + passing + `)$' > /dev/null
`
}

// gatedWorkflow is a base workflow of two jobs whose gate needs `needs` and runs `script`.
func gatedWorkflow(needs, script string) string {
	indented := "          " + strings.ReplaceAll(strings.TrimSuffix(script, "\n"), "\n", "\n          ") + "\n"
	return `on:
  workflow_call:
jobs:
  lint:
    name: 'code-check > style:lint'
    runs-on: 'ubuntu-latest'
  test:
    name: 'tests > test:all'
    runs-on: 'ubuntu-latest'
    needs: [ 'lint' ]
  gate:
    name: 'gate'
    runs-on: 'ubuntu-latest'
    permissions: {}
    needs: ` + needs + `
    if: ${{ always() }}
    steps:
      - name: 'Verify that every job passed or was skipped'
        run: |
` + indented + `        shell: 'bash'
        env:
          NEEDS: "${{ toJSON(needs) }}"
`
}

// ownWorkflow is gatedWorkflow's workflow, run on this repository's own pull requests instead of
// called.
func ownWorkflow(needs, script string) string {
	return strings.Replace(gatedWorkflow(needs, script), "workflow_call:", "pull_request:", 1)
}

// ungatedWorkflow is a workflow of one job, and no gate, that runs on `event`.
func ungatedWorkflow(event string) string {
	return "on:\n  " + event + ":\njobs:\n  lint:\n    name: 'code-check > style:lint'\n"
}

// gatedTree is a directory of workflows that satisfies the gate rule, with `extra` written over it.
func gatedTree(extra map[string]string) map[string]string {
	return withFiles(map[string]string{
		"go.yaml":             gatedWorkflow("[ 'lint', 'test' ]", gateScript("success|skipped")),
		"go-docker.yaml":      "on:\n  workflow_call:\njobs:\n  go:\n    uses: './.github/workflows/go.yaml'\n",
		"release.yaml":        "on:\n  workflow_call:\njobs:\n  release:\n    name: 'delivery > release'\n",
		"default.yaml":        ownWorkflow("[ 'lint', 'test' ]", gateScript("success|skipped")),
		"claude-mention.yaml": ungatedWorkflow("pull_request_review"),
		"claude-review.yaml":  ungatedWorkflow("pull_request"),
		"nightly.yaml":        ungatedWorkflow("schedule"),
	}, extra)
}

// without is `files` less the one called `name`.
func without(files map[string]string, name string) map[string]string {
	kept := maps.Clone(files)
	delete(kept, name)
	return kept
}

func TestCheckGates(t *testing.T) {
	t.Parallel()

	cases := []struct {
		name     string
		files    map[string]string
		expected []string
	}{
		{
			name:  "should report nothing when every pipeline ends in a gate and no other workflow carries one",
			files: gatedTree(nil),
		},
		{
			name:     "should report a base workflow that ends in no gate",
			files:    gatedTree(map[string]string{"pdm.yaml": ungatedWorkflow("workflow_call")}),
			expected: []string{"pdm.yaml: no `gate` job -- a consumer has no one check to require"},
		},
		{
			name:  "should report this repository's own pipeline when it ends in no gate",
			files: gatedTree(map[string]string{"default.yaml": ungatedWorkflow("pull_request")}),
			expected: []string{
				"default.yaml: no `gate` job -- this repository has no one check to require of its own pull " +
					"requests, so one whose tests failed can merge",
			},
		},
		{
			name: "should report a job this repository's own pipeline runs without its gate needing it",
			files: gatedTree(map[string]string{
				"default.yaml": ownWorkflow("[ 'lint' ]", gateScript("success|skipped")),
			}),
			expected: []string{
				"default.yaml: the gate does not need test, so it can pass before test has finished",
			},
		},
		{
			name: "should report a workflow that runs on this repository's pull requests outside its pipeline",
			files: gatedTree(map[string]string{
				"lint.yaml":      ungatedWorkflow("pull_request_target"),
				"go-verify.yaml": "on: [ workflow_call, pull_request ]\njobs:\n  verify:\n    name: 'security > verify'\n",
			}),
			expected: []string{
				"go-verify.yaml: runs on this repository's pull requests outside default.yaml, whose gate cannot see " +
					"its jobs -- make them jobs of default.yaml, or list the workflow in ungatedWorkflows with the " +
					"reason they may fail",
				"lint.yaml: runs on this repository's pull requests outside default.yaml, whose gate cannot see " +
					"its jobs -- make them jobs of default.yaml, or list the workflow in ungatedWorkflows with the " +
					"reason they may fail",
			},
		},
		{
			name: "should report a second gate on this repository's pull requests",
			files: gatedTree(map[string]string{
				"claude-review.yaml": ownWorkflow("[ 'lint', 'test' ]", gateScript("success|skipped")),
			}),
			expected: []string{
				"claude-review.yaml: declares a gate, which only a base workflow and default.yaml do -- its check " +
					"would be a second one named `gate` beside default.yaml's, and a ruleset matches a required " +
					"check by name alone",
			},
		},
		{
			name:  "should report a gate that can pass before a job it leaves out has finished",
			files: gatedTree(map[string]string{"go.yaml": gatedWorkflow("[ 'test' ]", gateScript("success|skipped"))}),
			expected: []string{
				"go.yaml: the gate does not need lint, so it can pass before lint has finished",
			},
		},
		{
			name: "should report a gate that skips itself on a cancelled run",
			files: gatedTree(map[string]string{"go.yaml": strings.Replace(
				gatedWorkflow("[ 'lint', 'test' ]", gateScript("success|skipped")),
				"if: ${{ always() }}", "if: '!cancelled()'", 1)}),
			expected: []string{
				"go.yaml: the gate runs on `if: !cancelled()`, not `always()` -- a required check that is skipped " +
					"counts as passing, so the gate must run on a cancelled run to fail it",
			},
		},
		{
			name: "should report a composed workflow and release.yaml when they declare a gate",
			files: gatedTree(map[string]string{
				"go-docker.yaml": "on:\n  workflow_call:\njobs:\n  go:\n    uses: './.github/workflows/go.yaml'\n" +
					"  gate:\n    name: 'gate'\n",
				"release.yaml": "on:\n  workflow_call:\njobs:\n  gate:\n    name: 'gate'\n",
			}),
			expected: []string{
				"go-docker.yaml: declares a gate, which only a base workflow and default.yaml do -- a composed " +
					"workflow reports the gate of the base it calls, and a standalone one is no pipeline",
				"release.yaml: declares a gate, which only a base workflow and default.yaml do -- its consumers " +
					"call it on a push alone, so no pull request waits for a check of it",
			},
		},
		{
			name: "should report a gate whose steps differ from another gate's",
			files: gatedTree(map[string]string{
				"pdm.yaml": gatedWorkflow("[ 'lint', 'test' ]", "# the same verdict\n"+gateScript("success|skipped")),
			}),
			expected: []string{
				"pdm.yaml: the gate's steps differ from those of default.yaml -- every gate is one script, held " +
					"identical",
			},
		},
		{
			name: "should report a gate script that lets a cancelled job through",
			files: gatedTree(map[string]string{
				"default.yaml": ownWorkflow("[ 'lint', 'test' ]", gateScript("success|skipped|cancelled")),
				"go.yaml":      gatedWorkflow("[ 'lint', 'test' ]", gateScript("success|skipped|cancelled")),
			}),
			expected: []string{"the gate's script of default.yaml passes a run in which a job was cancelled"},
		},
		{
			name: "should report a gate that holds a token and checks the repository out",
			files: gatedTree(map[string]string{"go.yaml": strings.Replace(strings.Replace(
				gatedWorkflow("[ 'lint', 'test' ]", gateScript("success|skipped")),
				"permissions: {}", "permissions:\n      contents: 'read'", 1),
				"      - name: 'Verify", "      - uses: 'actions/checkout@v7'\n      - name: 'Verify", 1)}),
			expected: []string{
				"go.yaml: the gate declares `permissions: {'contents': 'read'}`, not `{}` -- it reads the needs " +
					"context and has no use for a token",
				"go.yaml: the gate does not run exactly one step -- its whole work is one script",
				"go.yaml: the gate's steps differ from those of default.yaml -- every gate is one script, held " +
					"identical",
			},
		},
		{
			name:  "should report a gateless base that no longer exists",
			files: without(gatedTree(nil), "release.yaml"),
			expected: []string{
				"the gateless base `release.yaml` cannot be read (open WORKFLOWS/release.yaml: no such file or " +
					"directory) -- remove it from gatelessBases",
			},
		},
		{
			name:  "should report an ungated workflow that no longer exists",
			files: without(gatedTree(nil), "claude-review.yaml"),
			expected: []string{
				"the ungated workflow `claude-review.yaml` cannot be read (open WORKFLOWS/claude-review.yaml: no " +
					"such file or directory) -- remove it from ungatedWorkflows",
			},
		},
		{
			name:  "should report an ungated workflow that runs on no pull request any more",
			files: gatedTree(map[string]string{"claude-review.yaml": ungatedWorkflow("push")}),
			expected: []string{
				"the ungated workflow `claude-review.yaml` runs on no pull request of this repository -- remove it " +
					"from ungatedWorkflows",
			},
		},
		{
			name:     "should report a scan that read no base workflow",
			files:    without(gatedTree(nil), "go.yaml"),
			expected: []string{"no base workflow under WORKFLOWS -- the scan read nothing"},
		},
		{
			name:  "should report a scan that did not read this repository's own pipeline",
			files: without(gatedTree(nil), "default.yaml"),
			expected: []string{
				"no default.yaml under WORKFLOWS -- the workflow this repository runs on its own pull requests is " +
					"renamed or gone, and its gate with it",
			},
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			t.Parallel()
			// given
			directory := workflows(t, tc.files)

			// when
			found := findings(t, checkGates, directory)

			// then
			for index, line := range found {
				found[index] = strings.ReplaceAll(line, directory, "WORKFLOWS")
			}
			assert.Equal(t, tc.expected, found)
		})
	}
}

func TestIsGateCondition(t *testing.T) {
	t.Parallel()

	for expression, expected := range map[string]bool{
		"always()":                 true,
		"${{ always() }}":          true,
		"${{ Always( ) }}":         true,
		"(always())":               true,
		"always() && inputs.gate":  false,
		"!cancelled()":             false,
		"${{ !cancelled() }}":      false,
		"success() || always()":    false,
		"'always()'":               false,
		"github.event_name == 'x'": false,
	} {
		t.Run("should read "+expression+" by what it runs on", func(t *testing.T) {
			t.Parallel()
			// given
			condition := expression

			// when
			gated := isGateCondition(condition)

			// then
			assert.Equal(t, expected, gated)
		})
	}
}

func TestNeedsContext(t *testing.T) {
	t.Parallel()

	t.Run("should lay a needs context out as toJSON(needs) does", func(t *testing.T) {
		t.Parallel()
		// given
		results := []string{"success", "skipped"}

		// when
		context := needsContext(results...)

		// then
		assert.JSONEq(t, `{"job-1": {"result": "success", "outputs": {}}, `+
			`"job-2": {"result": "skipped", "outputs": {}}}`, context)
		assert.True(t, strings.HasPrefix(context, "{\n  \"job-1\": {\n    \"result\": \"success\",\n"))
	})
}
