package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"time"
)

// Test 19: every pipeline ends in one required check. Branch protection names a required check by its
// full context, and a pipeline is a dozen checks whose set changes with its inputs and with every
// stage added to it, so each base workflow ends in `gate`: a job that needs every other job of its
// workflow and fails when any of them failed or was cancelled. It is the one check a consumer
// requires -- `<caller job> / gate`, or `<caller job> / <job> / gate` through a composed workflow --
// and the one this repository requires of its own pull requests, as plain `gate`, from ownPipeline.
// It runs on `always()`, because a required check that is SKIPPED counts as passing: a gate that
// skipped itself on a cancelled run would let the pull request merge. A job skipped by design
// passes it.
//
// The check finds the gate every base workflow and ownPipeline owe and the gates no other workflow
// may carry, holds each gate to the shape that makes it one, holds every gate to the same steps, and
// runs that script against the results it must pass and refuse, so a "simplify this" pass that lets a
// cancelled run through fails here instead of in every consumer at once. A gate sees the jobs of its
// own file alone, so the check also finds the workflow that runs on this repository's pull requests
// beside ownPipeline, where a failed job would hold nothing.

const (
	// gateJob is the gate's job key and its display name.
	gateJob = "gate"
	// gateCondition is the gate's `if:`.
	gateCondition = "always()"
	// ownPipeline is the workflow this repository runs on its own pull requests.
	ownPipeline = "default.yaml"
	// gateContext is the environment variable the gate's script reads the `needs` context from.
	gateContext = "NEEDS"
	// gateContextValue is the value that variable is given.
	gateContextValue = "${{ toJSON(needs) }}"
	// gateTimeout bounds one run of the gate's script.
	gateTimeout = 30 * time.Second
	// gateNoPath is a PATH that holds nothing, for the run in which `jq` is missing.
	gateNoPath = "/nonexistent/workflowcomposition-gate"
)

// gateRole is what a workflow owes the rule.
type gateRole int

const (
	gateOptional  gateRole = iota // runs on no pull request, a consumer's or this repository's
	gateRequired                  // a base workflow, which consumers run on theirs, or ownPipeline
	gateForbidden                 // any other workflow that runs on one, or a base gatelessBases names
)

// gatelessBases are the base workflows that end in no gate, each with its reason. An entry naming a
// workflow that no longer exists, or one that is no base, is a finding too.
func gatelessBases() map[string]string {
	return map[string]string{
		"release.yaml": "its consumers call it on a push alone, so no pull request waits for a check of it",
	}
}

// ungatedWorkflows are the workflows this repository runs on its own pull requests beside
// ownPipeline, each with the reason its jobs may fail without holding the merge. An entry naming a
// workflow that no longer exists, or that runs on no pull request, is a finding too.
func ungatedWorkflows() map[string]string {
	return map[string]string{
		"claude-mention.yaml": "it answers whoever mentions Claude, in a review among others, and validates no commit",
		"claude-review.yaml": "it posts a review for a person to read and fails only when Claude could not run, " +
			"so its check says nothing about the change",
	}
}

// gateCanary is a workflow and the number of findings the shape check must report about it.
type gateCanary struct {
	name     string
	text     string
	findings int
}

// gateCanaries run the shape check first, so a parser that stops reading gates fails here instead of
// passing with nothing flagged.
func gateCanaries() []gateCanary {
	const (
		base     = "go.yaml"
		composed = "go-docker.yaml"
		every    = "[a, b]"
		always   = "${{ always() }}"
		none     = "{}"
		step     = "{run: 'exit 0', shell: bash, env: {NEEDS: '${{ toJSON(needs) }}'}}"
	)
	workflow := func(gate string) string {
		return "on: {workflow_call: {}}\njobs:\n  a: {name: 'code-check > a'}\n  b: {name: 'tests > b', needs: [a]}\n" +
			gate
	}
	// own is the same workflow run on this repository's pull requests instead of called.
	own := func(text string) string { return strings.Replace(text, "workflow_call", "pull_request", 1) }
	gate := func(needs, condition, permissions, steps string) string {
		return workflow("  gate: {name: gate, needs: " + needs + ", if: '" + condition + "', permissions: " +
			permissions + ", steps: [" + steps + "]}\n")
	}
	return []gateCanary{
		// a gate: nothing to report
		{base, gate(every, always, none, step), 0},
		// a job left out of `needs:`, so the gate can pass before it finishes
		{base, gate("[b]", always, none, step), 1},
		// skipped on a cancelled run, which a required check counts as passing
		{base, gate(every, "!cancelled()", none, step), 1},
		// a token the gate has no use for
		{base, gate(every, always, "{contents: read}", step), 1},
		// a checkout
		{base, gate(every, always, none, "{uses: 'actions/checkout@v7', run: 'exit 0', shell: bash, "+
			"env: {NEEDS: '${{ toJSON(needs) }}'}}"), 1},
		// a base workflow with no gate
		{base, workflow(""), 1},
		// a composed workflow with a gate of its own
		{composed, gate(every, always, none, step), 1},
		// this repository's own pipeline: with a gate, with a job the gate leaves out, and with none
		{ownPipeline, own(gate(every, always, none, step)), 0},
		{ownPipeline, own(gate("[b]", always, none, step)), 1},
		{ownPipeline, own(workflow("")), 1},
		// a workflow beside it, whose jobs its gate cannot see
		{"lint.yaml", own(workflow("")), 1},
	}
}

// gateCase is a `needs` context, as `toJSON(needs)` writes one, and whether the gate passes it.
type gateCase struct {
	run    string // the run, in a finding's words
	needs  string
	passes bool
	path   string // the PATH the script runs with, or "" for the suite's own
}

// needsContext is a `needs` context holding one job per result, laid out as `toJSON(needs)` lays it.
func needsContext(results ...string) string {
	entries := make([]string, 0, len(results))
	for index, result := range results {
		entries = append(entries, fmt.Sprintf("  \"job-%d\": {\n    \"result\": %q,\n    \"outputs\": {}\n  }",
			index+1, result))
	}
	return "{\n" + strings.Join(entries, ",\n") + "\n}"
}

// gateCases are the runs the gate's script must pass and refuse.
func gateCases() []gateCase {
	return []gateCase{
		{run: "every job passed", needs: needsContext("success", "success"), passes: true},
		{run: "a job was skipped by design", needs: needsContext("skipped", "success"), passes: true},
		{run: "every job was skipped, as on a tag", needs: needsContext("skipped", "skipped"), passes: true},
		{run: "a job's outputs mention a failure", needs: "{\n  \"job-1\": {\n    \"result\": \"success\",\n" +
			"    \"outputs\": {\n      \"log\": \"\\\"result\\\": \\\"failure\\\"\"\n    }\n  }\n}", passes: true},
		{run: "a job failed", needs: needsContext("success", "failure", "skipped")},
		{run: "a job was cancelled", needs: needsContext("cancelled", "skipped")},
		{run: "a job reports a result GitHub does not define", needs: needsContext("success", "neutral")},
		{run: "a job reports no result", needs: "{\n  \"job-1\": {\n    \"outputs\": {}\n  }\n}"},
		{run: "the context names no job", needs: "{}"},
		{run: "the context is a list", needs: `["success"]`},
		{run: "the context is not JSON", needs: "success"},
		{run: "jq is not installed", needs: needsContext("success"), path: gateNoPath},
	}
}

func checkGates(directory string, out *printer) error {
	checkGateCanaries(out)
	scan := gateScan{out: out}
	for _, name := range globFiles(directory, "*.yaml") {
		scan.read(directory, name)
	}
	for _, stale := range append(staleGatelessBases(directory), staleUngatedWorkflows(directory)...) {
		out.line(stale)
	}
	if scan.bases == 0 {
		out.line(fmt.Sprintf("no base workflow under %s -- the scan read nothing", directory))
	}
	if !scan.own {
		out.line(fmt.Sprintf("no %s under %s -- the workflow this repository runs on its own pull requests "+
			"is renamed or gone, and its gate with it", ownPipeline, directory))
	}
	if scan.steps != nil {
		for _, finding := range gateBehaviour(scan.reference, scan.steps) {
			out.line(finding)
		}
	}
	return nil
}

// checkGateCanaries reports every canary the shape check gets wrong.
func checkGateCanaries(out *printer) {
	for index, canary := range gateCanaries() {
		document, err := parseDocument([]byte(canary.text), standardYAML)
		if err != nil {
			out.line(fmt.Sprintf("gate canary %d does not parse: %v", index+1, err))
			continue
		}
		found, _, err := gateFindings(canary.name, document)
		if err != nil || len(found) != canary.findings {
			out.line(fmt.Sprintf("the gate check reports %d finding(s) about canary %d, not %d",
				len(found), index+1, canary.findings))
		}
	}
}

// gateScan is the scan of a directory of workflows: how many base workflows it read, whether it read
// ownPipeline, and the steps of the first gate it found, which every later gate must equal.
type gateScan struct {
	out       *printer
	bases     int
	own       bool
	reference string
	steps     *value
}

// read reports the findings about the gate of the workflow `name`.
func (s *gateScan) read(directory, name string) {
	document, err := loadFile(filepath.Join(directory, name), standardYAML)
	if err != nil {
		s.out.line(fmt.Sprintf("%s: unreadable (%v)", name, err))
		return
	}
	if name == ownPipeline {
		s.own = true
	} else if role, _, roleErr := gateRoleOf(name, document); roleErr == nil && role == gateRequired {
		s.bases++
	}
	found, steps, err := gateFindings(name, document)
	for _, finding := range found {
		s.out.line(finding)
	}
	if err != nil {
		s.out.line(name + ": " + err.Error())
	}
	switch {
	case steps == nil:
	case s.steps == nil:
		s.reference, s.steps = name, steps
	case steps.repr() != s.steps.repr():
		s.out.line(fmt.Sprintf("%s: the gate's steps differ from those of %s -- every gate is one script, "+
			"held identical", name, s.reference))
	}
}

// gateRoleOf is what the workflow `name` owes the rule, with what a finding says of it: what is lost
// without a gate it owes, or why it carries none.
func gateRoleOf(name string, document *value) (gateRole, string, error) {
	if name == ownPipeline {
		return gateRequired, "this repository has no one check to require of its own pull requests, so one whose " +
			"tests failed can merge", nil
	}
	reusable, err := triggers(document, "workflow_call")
	if err != nil {
		return gateOptional, "", err
	}
	if !reusable {
		var own bool
		if own, err = runsOnPullRequests(document); err != nil || !own {
			return gateOptional, "", err
		}
		return gateForbidden, "its check would be a second one named `gate` beside " + ownPipeline + "'s, and a " +
			"ruleset matches a required check by name alone", nil
	}
	if strings.Contains(strings.TrimSuffix(name, ".yaml"), "-") {
		return gateForbidden, "a composed workflow reports the gate of the base it calls, and a standalone one " +
			"is no pipeline", nil
	}
	if reason := gatelessBases()[name]; reason != "" {
		return gateForbidden, reason, nil
	}
	return gateRequired, "a consumer has no one check to require", nil
}

// runsOnPullRequests reports whether a workflow runs on this repository's own pull requests: on one of
// the pull request events whose checks GitHub counts there, not because a workflow that does calls it.
func runsOnPullRequests(document *value) (bool, error) {
	for _, event := range []string{"pull_request", "pull_request_target", "pull_request_review"} {
		if runs, err := triggers(document, event); err != nil || runs {
			return runs, err
		}
	}
	return false, nil
}

// outsideGate is the finding about a workflow that runs on this repository's pull requests beside
// ownPipeline, or "" for one that does not or that ungatedWorkflows names. The gate reads the results
// of its own file's jobs, so a job that fails anywhere else holds nothing.
func outsideGate(name string, document *value) (string, error) {
	own, err := runsOnPullRequests(document)
	if err != nil || !own || name == ownPipeline || ungatedWorkflows()[name] != "" {
		return "", err
	}
	return fmt.Sprintf("%s: runs on this repository's pull requests outside %s, whose gate cannot see its jobs -- "+
		"make them jobs of %s, or list the workflow in ungatedWorkflows with the reason they may fail", name,
		ownPipeline, ownPipeline), nil
}

// staleGatelessBases are the gatelessBases entries that excuse nothing: no such workflow, or one that
// is not a reusable base.
func staleGatelessBases(directory string) []string {
	var stale []string
	for name := range gatelessBases() {
		document, err := loadFile(filepath.Join(directory, name), standardYAML)
		if err != nil {
			stale = append(stale, fmt.Sprintf("the gateless base `%s` cannot be read (%v) -- remove it from "+
				"gatelessBases", name, err))
			continue
		}
		reusable, err := triggers(document, "workflow_call")
		if err != nil || !reusable || strings.Contains(strings.TrimSuffix(name, ".yaml"), "-") {
			stale = append(stale, fmt.Sprintf("the gateless base `%s` is no reusable base workflow -- remove it "+
				"from gatelessBases", name))
		}
	}
	slices.Sort(stale)
	return stale
}

// staleUngatedWorkflows are the ungatedWorkflows entries that excuse nothing: no such workflow, or one
// that runs on no pull request of this repository.
func staleUngatedWorkflows(directory string) []string {
	var stale []string
	for name := range ungatedWorkflows() {
		document, err := loadFile(filepath.Join(directory, name), standardYAML)
		if err != nil {
			stale = append(stale, fmt.Sprintf("the ungated workflow `%s` cannot be read (%v) -- remove it from "+
				"ungatedWorkflows", name, err))
			continue
		}
		if own, ownErr := runsOnPullRequests(document); ownErr != nil || !own {
			stale = append(stale, fmt.Sprintf("the ungated workflow `%s` runs on no pull request of this "+
				"repository -- remove it from ungatedWorkflows", name))
		}
	}
	slices.Sort(stale)
	return stale
}

// gateFindings is every finding about the gate of one workflow, and that gate's steps, or nil when the
// workflow has no gate.
func gateFindings(name string, document *value) ([]string, *value, error) {
	role, reason, err := gateRoleOf(name, document)
	if err != nil {
		return nil, nil, err
	}
	var problems, others []string
	var gate *value
	outside, err := outsideGate(name, document)
	if err != nil {
		return nil, nil, err
	}
	if outside != "" {
		problems = append(problems, outside)
	}
	err = eachJob(document, func(id string, body *value) error {
		named := body.get("name").isString(gateJob)
		switch {
		case id == gateJob:
			gate = body
			if !named {
				problems = append(problems, fmt.Sprintf("%s: job gate is named %s, not 'gate' -- the check to "+
					"require ends in the job's name, `gate`", name, body.get("name").repr()))
			}
		case named:
			others = append(others, id)
			problems = append(problems, fmt.Sprintf("%s: job %s is named 'gate' -- the name belongs to the job "+
				"keyed `gate`, and a second check of that name passes a required check whatever the gate did",
				name, id))
		default:
			others = append(others, id)
		}
		return nil
	})
	if err != nil {
		return nil, nil, err
	}
	switch {
	case role == gateRequired && gate == nil:
		return append(problems, name+": no `gate` job -- "+reason), nil, nil
	case role == gateForbidden && gate != nil:
		return append(problems, fmt.Sprintf("%s: declares a gate, which only a base workflow and %s do -- %s",
			name, ownPipeline, reason)), nil, nil
	case gate == nil:
		return problems, nil, nil
	}
	problems = append(problems, gateShape(name, gate, others)...)
	return problems, gate.get("steps"), nil
}

// gateShape is every way the gate of `name` falls short of being one. `others` is every other job of
// the workflow.
func gateShape(name string, gate *value, others []string) []string {
	var problems []string
	report := func(format string, arguments ...any) {
		problems = append(problems, name+": the gate "+fmt.Sprintf(format, arguments...))
	}
	if condition := gate.get("if"); !isGateCondition(condition.str()) {
		report("runs on `if: %s`, not `always()` -- a required check that is skipped counts as passing, so "+
			"the gate must run on a cancelled run to fail it", condition.str())
	}
	needs, err := jobNeeds(gate)
	if err != nil {
		report("has unreadable needs: %v", err)
	}
	for _, id := range others {
		if err == nil && !slices.Contains(needs, id) {
			report("does not need %s, so it can pass before %s has finished", id, id)
		}
	}
	for _, id := range needs {
		if !slices.Contains(others, id) {
			report("needs %s, which is no other job of this workflow", id)
		}
	}
	if permissions := gate.get("permissions"); !permissions.is(mappingKind) || len(permissions.pairs) > 0 {
		report("declares `permissions: %s`, not `{}` -- it reads the needs context and has no use for a "+
			"token", permissions.str())
	}
	for _, key := range []string{"uses", "continue-on-error"} {
		if gate.has(key) {
			report("declares `%s:` -- it is one job that runs its own script and fails the run", key)
		}
	}
	return append(problems, gateStepProblems(name, gate.get("steps"))...)
}

// gateStepProblems is how the gate's steps fall short of its one script: a bash step that reads the
// needs context from the environment and runs no action, a checkout included.
func gateStepProblems(name string, steps *value) []string {
	list, err := sequenceOr(steps, "steps")
	if err != nil || len(list.items) != 1 {
		return []string{name + ": the gate does not run exactly one step -- its whole work is one script"}
	}
	step := list.items[0]
	var problems []string
	report := func(text string) { problems = append(problems, name+": the gate's step "+text) }
	if step.has("uses") {
		report("uses " + step.get("uses").str() + " -- the gate checks nothing out and runs no action")
	}
	switch run := step.get("run"); {
	case !run.is(stringKind):
		report("runs no script")
	case strings.Contains(run.text, "${{"):
		report("interpolates an expression into its script -- hand it the value through `env:` instead")
	}
	if !step.get("shell").isString("bash") {
		report("does not run its script with `shell: 'bash'`")
	}
	env, err := mappingOr(step.get("env"), "env")
	if err != nil || !normalized(env.get(gateContext)).isString(gateContextValue) {
		report(fmt.Sprintf("does not hand its script %s: %q", gateContext, gateContextValue))
	}
	return problems
}

// isGateCondition reports whether a job's `if:` is `always()`, however it is wrapped, spaced or cased.
func isGateCondition(expression string) bool {
	expression = collapse(expression)
	if wrapped := wrappedCondition.FindStringSubmatch(expression); wrapped != nil {
		expression = strip(wrapped[1])
	}
	return canonical(expression) == gateCondition
}

// gateBehaviour runs the script of the gate `reference` holds against every gateCase and reports each
// verdict it gets wrong.
func gateBehaviour(reference string, steps *value) []string {
	list, err := sequenceOr(steps, "steps")
	if err != nil || len(list.items) == 0 || !list.items[0].get("run").is(stringKind) {
		return nil // reported by the shape check
	}
	script := list.items[0].get("run").text
	bash, err := exec.LookPath("bash")
	if err == nil {
		_, err = exec.LookPath("jq")
	}
	if err != nil {
		return []string{fmt.Sprintf("cannot run the gate's script of %s: %v -- bash and jq are needed", reference, err)}
	}
	var problems []string
	for _, run := range gateCases() {
		passed, output, runErr := runGate(bash, script, run)
		switch {
		case runErr != nil:
			problems = append(problems, fmt.Sprintf("the gate's script of %s did not finish when %s: %v",
				reference, run.run, runErr))
		case passed && !run.passes:
			problems = append(problems, fmt.Sprintf("the gate's script of %s passes a run in which %s", reference,
				run.run))
		case !passed && run.passes:
			problems = append(problems, fmt.Sprintf("the gate's script of %s fails a run in which %s (%s)",
				reference, run.run, strings.TrimSpace(output)))
		}
	}
	return problems
}

// runGate runs the gate's script as the runner runs a `bash` step, with `run.needs` as its context,
// and reports whether it passed and what it printed. An error is a script that could not be run or
// did not finish, never a verdict.
func runGate(bash, script string, run gateCase) (bool, string, error) {
	path := run.path
	if path == "" {
		path = os.Getenv("PATH")
	}
	ctx, cancel := context.WithTimeout(context.Background(), gateTimeout)
	defer cancel()
	// The script is the one every gate carries, read from the checkout under test.
	arguments := []string{"--noprofile", "--norc", "-eo", "pipefail", "-c", script}
	command := exec.CommandContext(ctx, bash, arguments...)
	command.Env = []string{"PATH=" + path, gateContext + "=" + run.needs, "LC_ALL=C"}
	output, err := command.CombinedOutput()
	if err == nil {
		return true, string(output), nil
	}
	var exit *exec.ExitError
	if errors.As(err, &exit) && ctx.Err() == nil {
		return false, string(output), nil
	}
	return false, string(output), fmt.Errorf("running bash: %w", err)
}
