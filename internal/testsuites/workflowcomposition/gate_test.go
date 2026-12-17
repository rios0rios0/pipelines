package main

import (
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

// gatedTree is a directory of workflows that satisfies the gate rule, with `extra` written over it.
func gatedTree(extra map[string]string) map[string]string {
	return withFiles(map[string]string{
		"go.yaml":        gatedWorkflow("[ 'lint', 'test' ]", gateScript("success|skipped")),
		"go-docker.yaml": "on:\n  workflow_call:\njobs:\n  go:\n    uses: './.github/workflows/go.yaml'\n",
		"release.yaml":   "on:\n  workflow_call:\njobs:\n  release:\n    name: 'delivery > release'\n",
		"ci.yaml":        "on: push\njobs:\n  go:\n    uses: './.github/workflows/go.yaml'\n",
	}, extra)
}

func TestCheckGates(t *testing.T) {
	t.Parallel()

	cases := []struct {
		name     string
		files    map[string]string
		expected []string
	}{
		{
			name:  "should report nothing when every base workflow ends in a gate and no other carries one",
			files: gatedTree(nil),
		},
		{
			name: "should report a base workflow that ends in no gate",
			files: gatedTree(map[string]string{
				"pdm.yaml": "on:\n  workflow_call:\njobs:\n  lint:\n    name: 'code-check > style:lint'\n",
			}),
			expected: []string{"pdm.yaml: no `gate` job -- a consumer has no one check to require"},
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
				"go-docker.yaml: declares a gate, which only a base workflow does -- a composed workflow reports " +
					"the gate of the base it calls, and a standalone one is no pipeline",
				"release.yaml: declares a gate, which only a base workflow does -- its consumers call it on a push " +
					"alone, so no pull request waits for a check of it",
			},
		},
		{
			name: "should report a gate whose steps differ from another gate's",
			files: gatedTree(map[string]string{
				"pdm.yaml": gatedWorkflow("[ 'lint', 'test' ]", "# the same verdict\n"+gateScript("success|skipped")),
			}),
			expected: []string{
				"pdm.yaml: the gate's steps differ from those of go.yaml -- every gate is one script, held identical",
			},
		},
		{
			name: "should report a gate script that lets a cancelled job through",
			files: gatedTree(map[string]string{
				"go.yaml": gatedWorkflow("[ 'lint', 'test' ]", gateScript("success|skipped|cancelled")),
			}),
			expected: []string{"the gate's script of go.yaml passes a run in which a job was cancelled"},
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
			},
		},
		{
			name: "should report a gateless base that no longer exists",
			files: map[string]string{
				"go.yaml": gatedWorkflow("[ 'lint', 'test' ]", gateScript("success|skipped")),
			},
			expected: []string{
				"the gateless base `release.yaml` cannot be read (open RELEASE: no such file or directory) -- " +
					"remove it from gatelessBases",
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
				found[index] = strings.ReplaceAll(line, directory+"/release.yaml", "RELEASE")
			}
			assert.Equal(t, tc.expected, found)
		})
	}

	t.Run("should report a scan that read no base workflow", func(t *testing.T) {
		t.Parallel()
		// given
		directory := workflows(t, map[string]string{
			"release.yaml": "on:\n  workflow_call:\njobs:\n  release:\n    name: 'delivery > release'\n",
		})

		// when
		found := findings(t, checkGates, directory)

		// then
		assert.Equal(t, []string{"no base workflow under " + directory + " -- the scan read nothing"}, found)
	})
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
