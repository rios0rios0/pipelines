package main

import (
	"fmt"
	"strings"

	"github.com/rios0rios0/pipelines/internal/testsuites/yamldoc"
)

// canary is a workflow and the number of findings the check must report about it.
type canary struct {
	name     string
	text     string
	findings int
}

// The step each of the two gates runs in, as every deployment workflow writes it: both take the
// workflow's own rollback input, and the guard its default-branch one too.
const (
	rollbackWiring = "        with: { allow_rollback: '${{ inputs.allow_rollback }}' }\n"
	branchWiring   = ", require_default_branch: '${{ inputs.require_default_branch }}'"
	guardStep      = "        uses: '" + deploymentStage + guardAction + "@main'\n" +
		"        with: { allow_rollback: '${{ inputs.allow_rollback }}'" + branchWiring + " }\n"
	gateStep   = "      - uses: '" + deploymentStage + gateAction + "@main'\n" + rollbackWiring
	deployStep = "      - uses: '" + deploymentStage + "flyio@main'\n"
)

// guardedWorkflow is a deployment workflow wired the way every one here must be. The deployment
// job's `if:` is supplied by each canary.
func guardedWorkflow(condition string) string {
	return strings.Join([]string{
		"on:",
		"  workflow_call:",
		"    inputs:",
		"      allow_rollback: { type: 'boolean', required: false, default: false }",
		"      require_default_branch: { type: 'boolean', required: false, default: false }",
		"jobs:",
		"  base: { uses: 'rios0rios0/pipelines/.github/workflows/go-docker.yaml@main' }",
		"  deployment-release-guard:",
		"    name: 'deployment > release-guard'",
		"    outputs:",
		"      deploy: \"" + guardedOutput("guard") + "\"",
		"    steps:",
		"      - id: 'guard'",
		guardStep + "    needs: [ 'base' ]",
		"  deployment-flyio:",
		"    environment: 'production'",
		"    permissions: { contents: 'read', checks: 'read' }",
		"    steps:",
		gateStep + deployStep + "    needs: [ 'base', 'deployment-release-guard' ]",
		"    if: \"" + condition + "\"",
		"",
	}, "\n")
}

// canaries run the check first, so a parser that stops reading the wiring fails here instead of
// passing with nothing flagged.
func canaries() []canary {
	gate := gateConjunct("deployment-release-guard")
	guarded := guardedWorkflow("!cancelled() && " + gate + " && (a || b)")
	constant := func(step string) string {
		return strings.Replace(guarded, step, strings.Replace(step, "${{ inputs.allow_rollback }}", "true", 1), 1)
	}
	gateWith := func(line string) string {
		return strings.Replace(guarded, gateStep, gateStep+"        "+line+"\n", 1)
	}
	asked := strings.Replace(guarded, gateStep, gateStep+"      - id: 'again'\n"+guardStep, 1)
	return []canary{
		{"wired", guarded, 0},
		{"wired, the deployment asks the guard again", asked, 0},
		{"a deployment that asks the guard itself, behind no guard job",
			strings.Replace(asked, deploymentStage+guardAction+"@main", "actions/checkout@v7", 1), 1},
		{"wired, the gate in parentheses and spread over blanks",
			guardedWorkflow("${{ (!cancelled()) &&   (" + gate + ") }}"), 0},
		{"no guard job", strings.Replace(guarded, deploymentStage+guardAction+"@main", "actions/checkout@v7", 1), 1},
		{"the gate in one clause of two", guardedWorkflow("(" + gate + " && a) || b"), 1},
		{"no gate at all", guardedWorkflow("!cancelled()"), 1},
		{"the guard not needed",
			strings.Replace(guarded, "[ 'base', 'deployment-release-guard' ]", "[ 'base' ]", 1), 1},
		{"a fail-open output", strings.Replace(guarded, guardedOutput("guard"),
			"${{ steps.guard.outputs.deploy || 'true' }}", 1), 1},
		{"the guard in an environment", strings.Replace(guarded, "    name: 'deployment > release-guard'",
			"    name: 'deployment > release-guard'\n    environment: 'production'", 1), 1},
		{"a rollback on by default", strings.Replace(guarded, "default: false", "default: true", 1), 1},
		{"a default branch required of every caller", strings.Replace(guarded,
			"require_default_branch: { type: 'boolean', required: false, default: false",
			"require_default_branch: { type: 'boolean', required: false, default: true", 1), 1},
		{"a guard not told to require the default branch", strings.Replace(guarded, branchWiring, "", 1), 1},
		{"a constant rollback", constant(guardStep), 1},
		{"a constant rollback handed to the check gate", constant(gateStep), 1},
		{"a check gate handed no rollback",
			strings.Replace(guarded, gateStep, strings.TrimSuffix(gateStep, rollbackWiring), 1), 1},
		{"no check gate", strings.Replace(guarded, gateStep, "", 1), 1},
		{"wired, the check gate skipped when no check is listed",
			gateWith("if: \"${{ inputs.deployment_required_checks != '' }}\""), 0},
		{"a check gate a rollback skips",
			gateWith("if: \"inputs.deployment_required_checks != '' && !inputs.allow_rollback\""), 1},
		{"a check gate switched off", gateWith("if: false"), 1},
		{"a check gate allowed to fail", gateWith("continue-on-error: true"), 1},
		{"a check gate after the deployment",
			strings.Replace(guarded, gateStep+deployStep, deployStep+gateStep, 1), 1},
		{"a check gate that cannot read the check runs", strings.Replace(guarded, ", checks: 'read' }", " }", 1), 1},
		{"a check gate that cannot read the release",
			strings.Replace(guarded, "{ contents: 'read', checks", "{ contents: 'none', checks", 1), 1},
	}
}

// canaryFindings are a finding for every canary the check misjudges, and nothing when it judges them
// all as it must.
func canaryFindings() []string {
	var findings []string
	for _, sample := range canaries() {
		document, err := yamldoc.Parse([]byte(sample.text), yamldoc.Options{})
		if err != nil {
			findings = append(findings, fmt.Sprintf("canary %q does not parse: %v", sample.name, err))
			continue
		}
		found, _ := workflowFindings("canary", document)
		if len(found) != sample.findings {
			findings = append(findings, fmt.Sprintf("the check reports %d finding(s) about canary %q, not %d: %s",
				len(found), sample.name, sample.findings, strings.Join(found, "; ")))
		}
	}
	return findings
}
