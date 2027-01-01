package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"

	"github.com/rios0rios0/pipelines/internal/testsuites/workflowexpression"
	"github.com/rios0rios0/pipelines/internal/testsuites/yamldoc"
)

// What the contract is made of, as the workflow spells it.
const (
	baseUses      = "rios0rios0/pipelines/.github/workflows/dart.yaml@main"
	actionUses    = "rios0rios0/pipelines/github/dart/stages/30-tests/all@main"
	shardsInput   = "test_shards"
	filesInput    = "test_files_per_process"
	testAllJob    = "tests-test_all"
	shardsJob     = "tests-test_all_shards"
	mergedJob     = "tests-test_all_merged"
	gateJob       = "gate"
	mergedName    = "tests > test:all (merged)"
	defaultGuard  = " && inputs.test_shards <= 1"
	matrixShard   = "${{ matrix.shard }}"
	shardsResult  = "${{ needs.tests-test_all_shards.result }}"
	handoffDir    = "build/reports/shards/"
	readmeHeading = "Running a Large Flutter Suite Faster"
	suiteRow      = "| `dart-test-shards` |"
)

// The files the contract is spread over, from the repository root.
const (
	workflows   = ".github/workflows/"
	baseFile    = workflows + "dart.yaml"
	actionFile  = "github/dart/stages/30-tests/all/action.yaml"
	fixtureFile = ".github/tests/fixtures/dart-test-all.yaml"
	splitFile   = "global/scripts/languages/dart/test/split.sh"
	yarnFile    = workflows + "yarn.yaml"
)

// tablePattern is the shard matrix: a JSON table indexed by the input.
var tablePattern = regexp.MustCompile(`^\$\{\{ fromJSON\('([^']*)'\)\[inputs\.test_shards\] \}\}$`)

// limitPattern is where the runner says how many shards it takes.
var limitPattern = regexp.MustCompile(`(?m)^DART_SPLIT_MAX=(\d+)$`)

// reference is an expression that reads a workflow's input.
func reference(input string) string { return "${{ inputs." + input + " }}" }

type checker struct {
	root     string
	findings []string
}

func (c *checker) emitf(group, format string, arguments ...any) {
	c.findings = append(c.findings, group+"\t"+fmt.Sprintf(format, arguments...))
}

func (c *checker) load(name string) (*yamldoc.Node, error) {
	document, err := yamldoc.Load(filepath.Join(c.root, filepath.FromSlash(name)), yamldoc.Options{})
	if err != nil {
		return nil, fmt.Errorf("%s: %w", name, err)
	}
	return document, nil
}

func (c *checker) read(name string) (string, error) {
	content, err := os.ReadFile(filepath.Join(c.root, filepath.FromSlash(name)))
	return string(content), err
}

// check reads the workflows, the action, the runner and the documentation under root and returns the
// findings.
func check(root string) ([]string, error) {
	c := &checker{root: root}
	base, err := c.load(baseFile)
	if err != nil {
		return nil, err
	}
	fixture, err := c.load(fixtureFile)
	if err != nil {
		return nil, err
	}
	action, err := c.load(actionFile)
	if err != nil {
		return nil, err
	}
	split, err := c.read(splitFile)
	if err != nil {
		return nil, err
	}
	yarn, err := c.load(yarnFile)
	if err != nil {
		return nil, err
	}
	jobs := base.Get("jobs")
	c.checkInputs(baseFile, base)
	if err = c.checkComposed(); err != nil {
		return nil, err
	}
	c.checkDefault(jobs.Get(testAllJob), fixture.Get("jobs").Get(testAllJob))
	c.checkJobs(jobs)
	limit := c.checkMatrix(jobs.Get(shardsJob).Get("strategy"), split)
	c.checkGates(jobs)
	c.checkSteps(jobs)
	c.checkHandoff(jobs, action)
	c.checkArtifactNames(jobs, yarn.Get("jobs"))
	if err = c.checkDocs(base, limit); err != nil {
		return nil, err
	}
	return c.findings, nil
}

// checkInputs holds both inputs to being OPTIONAL numbers, 1 by default, or every consumer of the
// workflow becomes a validation error, or a run of another kind, on its next push.
func (c *checker) checkInputs(where string, document *yamldoc.Node) {
	for _, input := range []string{filesInput, shardsInput} {
		spec := document.Get("on").Get("workflow_call").Get("inputs").Get(input)
		if !spec.Get("type").Is("number") || !spec.Get("required").IsFalseOrNull() || spec.Get("default").Str() != "1" {
			c.emitf("input", "%s does not declare `%s` as an optional number defaulting to 1", where, input)
		}
	}
}

// checkComposed holds every workflow composed on dart.yaml to declaring both inputs and handing them
// on: one that drops a value accepts it and changes nothing, which looks exactly like the default.
func (c *checker) checkComposed() error {
	paths, err := filepath.Glob(filepath.Join(c.root, filepath.FromSlash(workflows), "*.yaml"))
	if err != nil {
		return err
	}
	composed := 0
	for _, path := range paths {
		name := workflows + filepath.Base(path)
		document, loadErr := c.load(name)
		if loadErr != nil {
			return loadErr
		}
		for _, job := range document.Get("jobs").Pairs() {
			if !job.Value.Get("uses").Is(baseUses) {
				continue
			}
			composed++
			c.checkInputs(name, document)
			for _, input := range []string{filesInput, shardsInput} {
				if !job.Value.Get("with").Get(input).Is(reference(input)) {
					c.emitf(
						"input",
						"%s does not pass `%s` to dart.yaml, so its consumers' value is dropped",
						name,
						input,
					)
				}
			}
		}
	}
	if composed == 0 {
		c.emitf("input", "no workflow calls dart.yaml -- the scan read nothing")
	}
	return nil
}

// checkDefault holds the default `tests > test:all` to the job the fixture keeps, key for key and step
// for step, but for the condition that skips it for shards and the input handed to its action.
func (c *checker) checkDefault(job, fixture *yamldoc.Node) {
	if fixture.Kind() != yamldoc.Mapping {
		c.emitf("default", "%s holds no %s job", fixtureFile, testAllJob)
		return
	}
	for _, key := range keysOf(fixture, job) {
		got, expected := job.Get(key), fixture.Get(key)
		switch key {
		case "if":
			if !got.Is(expected.Text() + defaultGuard) {
				c.emitf("default", "%s's `if` is not the fixture's with `%s`", testAllJob, defaultGuard)
			}
		case "steps":
			c.checkDefaultSteps(got.Items(), expected.Items())
		default:
			if got.Repr() != expected.Repr() {
				c.emitf("default", "%s's `%s` is not the fixture's", testAllJob, key)
			}
		}
	}
}

func (c *checker) checkDefaultSteps(steps, fixture []*yamldoc.Node) {
	if len(steps) != len(fixture) || len(steps) == 0 {
		c.emitf("default", "%s has %d steps, not the fixture's %d", testAllJob, len(steps), len(fixture))
		return
	}
	for index, step := range steps {
		for _, key := range keysOf(step, fixture[index]) {
			if index == 0 && key == "with" {
				continue
			}
			if step.Get(key).Repr() != fixture[index].Get(key).Repr() {
				c.emitf("default", "%s's step %d differs from the fixture's in `%s`", testAllJob, index, key)
			}
		}
	}
	c.checkDefaultInputs(steps[0].Get("with"), fixture[0].Get("with"))
}

// checkDefaultInputs compares what the default job hands the action with the fixture, `files` aside.
func (c *checker) checkDefaultInputs(inputs, fixture *yamldoc.Node) {
	for _, key := range keysOf(inputs, fixture) {
		got, expected := inputs.Get(key), fixture.Get(key)
		if key == filesInput && got.Is(reference(filesInput)) {
			continue
		}
		if got.Repr() != expected.Repr() {
			c.emitf("default", "%s hands the action another `%s` than the fixture's", testAllJob, key)
		}
	}
}

// keysOf is every key of the mappings, sorted, once.
func keysOf(mappings ...*yamldoc.Node) []string {
	var keys []string
	for _, mapping := range mappings {
		for _, pair := range mapping.Pairs() {
			keys = append(keys, pair.Key.Str())
		}
	}
	slices.Sort(keys)
	return slices.Compact(keys)
}

func needsOf(job *yamldoc.Node) []string {
	var ids []string
	for _, item := range job.Get("needs").Items() {
		ids = append(ids, item.Str())
	}
	return ids
}

// checkJobs holds each check name to one job -- two check runs of one name, one of them skipped, pass a
// required check whatever the other did -- the merge to waiting for every shard and for every security
// job, and the gate to reading all three.
func (c *checker) checkJobs(jobs *yamldoc.Node) {
	names := map[string][]string{}
	for _, job := range jobs.Pairs() {
		name := job.Value.Get("name").StrOr("")
		names[name] = append(names[name], job.Key.Str())
		id := job.Key.Str()
		if (id == shardsJob || strings.HasPrefix(name, "security > ")) &&
			!slices.Contains(needsOf(jobs.Get(mergedJob)), id) {
			c.emitf("jobs", "%s does not need %s", mergedJob, id)
		}
	}
	for name, job := range map[string]string{
		"tests > test:all": testAllJob,
		mergedName:         mergedJob,
		"tests > test:all (shard " + matrixShard + "/" + reference(shardsInput) + ")": shardsJob,
	} {
		if !slices.Equal(names[name], []string{job}) {
			c.emitf("jobs", "the jobs named '%s' are %v, not %s alone", name, names[name], job)
		}
	}
	for _, job := range []string{testAllJob, shardsJob, mergedJob} {
		if !slices.Contains(needsOf(jobs.Get(gateJob)), job) {
			c.emitf("jobs", "%s does not need %s, so it passes whatever that did", gateJob, job)
		}
		if !jobs.Get(job).Get("timeout-minutes").Is(reference("test_timeout_minutes")) {
			c.emitf("jobs", "%s has no time limit of its own", job)
		}
	}
	slices.Sort(c.findings)
}

// checkMatrix holds the matrix to the shards 1..n, to reporting every one, and to ending where the
// runner does, and returns that end.
func (c *checker) checkMatrix(strategy *yamldoc.Node, split string) int {
	if failFast := strategy.Get("fail-fast"); failFast.Kind() != yamldoc.Bool || failFast.IsTrue() {
		c.emitf("matrix", "`fail-fast` is not false, so the first shard to fail hides the others' failures")
	}
	table := tablePattern.FindStringSubmatch(strategy.Get("matrix").Get("shard").Text())
	if table == nil {
		c.emitf("matrix", "`shard` is not a table indexed by `inputs.test_shards`")
		return 0
	}
	var rows [][]int
	if err := json.Unmarshal([]byte(table[1]), &rows); err != nil {
		c.emitf("matrix", "the shard table is not a list of lists of whole numbers: %v", err)
		return 0
	}
	for index, row := range rows {
		expected := make([]int, index)
		for shard := range expected {
			expected[shard] = shard + 1
		}
		if !slices.Equal(row, expected) {
			c.emitf("matrix", "entry %d of the shard table is %v", index, row)
		}
	}
	limit := len(rows) - 1
	if runner := limitPattern.FindStringSubmatch(split); runner == nil || runner[1] != strconv.Itoa(limit) {
		c.emitf("matrix", "the table ends at %d, and DART_SPLIT_MAX in split.sh does not", limit)
	}
	return limit
}

// The values a gate is evaluated with.
const (
	branchRef  = "refs/heads/main"
	tagRef     = "refs/tags/1.2.3"
	fourShards = 4

	passedResult    = "success"
	failedResult    = "failure"
	cancelledResult = "cancelled"
	skippedResult   = "skipped"
)

// gate is a moment GitHub decides whether the jobs run, and which of them must.
type gate struct {
	moment    string
	shards    float64
	ref       string
	result    string // the shards' result, as the merged job reads it
	failed    bool   // a job before failed
	cancelled bool   // the run was cancelled
	runs      []string
}

func gates() []gate {
	sharded := []string{shardsJob, mergedJob}
	return []gate{
		{"one shard is asked for", 1, branchRef, skippedResult, false, false, []string{testAllJob}},
		{"every shard passed", fourShards, branchRef, passedResult, false, false, sharded},
		{"a shard failed", fourShards, branchRef, failedResult, true, false, []string{mergedJob}},
		{"a shard ran out of time", fourShards, branchRef, cancelledResult, false, false, sharded},
		{
			"one shard failed and another ran out of time",
			fourShards,
			branchRef,
			cancelledResult,
			true,
			false,
			[]string{mergedJob},
		},
		{"a security job failed", fourShards, branchRef, skippedResult, true, false, nil},
		{"a security job failed, at one shard", 1, branchRef, skippedResult, true, false, nil},
		{"the run was cancelled", fourShards, branchRef, cancelledResult, false, true, nil},
		{"the run is a tag's", fourShards, tagRef, skippedResult, false, false, nil},
		{"the run is a tag's, at one shard", 1, tagRef, skippedResult, false, false, nil},
	}
}

// checkGates evaluates the three conditions at every moment. A merge skipped after a shard that did not
// pass is the one that costs most: a skipped job passes a required check.
func (c *checker) checkGates(jobs *yamldoc.Node) {
	for _, moment := range gates() {
		for _, job := range []string{testAllJob, shardsJob, mergedJob} {
			properties := map[string]workflowexpression.Value{
				"inputs.test_shards": workflowexpression.Number(moment.shards),
				"github.ref":         workflowexpression.Text(moment.ref),
			}
			if job == mergedJob {
				properties["needs."+shardsJob+".result"] = workflowexpression.Text(moment.result)
			}
			runs, err := workflowexpression.Holds(jobs.Get(job).Get("if").StrOr(""), &workflowexpression.Scenario{
				Properties: properties, Failed: moment.failed, Cancelled: moment.cancelled,
			})
			switch {
			case err != nil:
				c.emitf("gates", "%s: its `if:` %v", job, err)
			case runs != slices.Contains(moment.runs, job):
				c.emitf(
					"gates",
					"%s %s when %s",
					job,
					map[bool]string{true: "runs", false: "is skipped"}[runs],
					moment.moment,
				)
			}
		}
	}
}

// checkSteps holds the three jobs to one action with the same settings, each shard to naming itself, the
// coverage's floor and exclusions to the merge alone, and the merge to the default job's reports.
func (c *checker) checkSteps(jobs *yamldoc.Node) {
	reports := jobs.Get(testAllJob).Get("steps").Items()
	if len(reports) == 0 {
		return
	}
	plain := reports[0].Get("with")
	coverage := []string{"coverage_minimum", "coverage_exclude", "coverage_diff_base"}
	for job, own := range map[string]map[string]string{
		shardsJob: {shardsInput: reference(shardsInput), "test_shard": matrixShard},
		mergedJob: {shardsInput: reference(shardsInput), "test_shard": "merged", "test_shards_result": shardsResult},
	} {
		steps := jobs.Get(job).Get("steps").Items()
		if len(steps) == 0 || !steps[0].Get("uses").Is(actionUses) {
			c.emitf("steps", "%s does not start with the test action", job)
			continue
		}
		with := steps[0].Get("with")
		for _, key := range keysOf(plain, with) {
			expected := plain.Get(key).Text()
			if value, ok := own[key]; ok {
				expected = value
			} else if job == shardsJob && slices.Contains(coverage, key) {
				expected = ""
			}
			if with.Get(key).Text() != expected {
				c.emitf("steps", "%s hands the action `%s` as '%s', not '%s'", job, key, with.Get(key).Text(), expected)
			}
		}
	}
	c.checkReports(reports, jobs.Get(mergedJob).Get("steps").Items())
}

// checkReports holds the merge to the steps the default job publishes its reports with.
func (c *checker) checkReports(reports, merged []*yamldoc.Node) {
	for index := 1; index < max(len(reports), len(merged)); index++ {
		if index >= len(reports) || index >= len(merged) || reports[index].Repr() != merged[index].Repr() {
			c.emitf(
				"steps",
				"%s does not publish the reports as %s does, from step %d on",
				mergedJob,
				testAllJob,
				index,
			)
			return
		}
	}
	slices.Sort(c.findings)
}

// stepUsing is the first step that uses the action, whatever its version, or an empty node.
func stepUsing(steps []*yamldoc.Node, action string) (*yamldoc.Node, int) {
	index := slices.IndexFunc(steps, func(step *yamldoc.Node) bool {
		return strings.HasPrefix(step.Get("uses").StrOr(""), action+"@")
	})
	if index < 0 {
		return nil, index
	}
	return steps[index], index
}

// checkHandoff holds what a shard uploads to what the merge downloads, neither allowed to pass when it
// failed, and the download to coming after the checkout, which would clean it away.
func (c *checker) checkHandoff(jobs, action *yamldoc.Node) {
	upload, _ := stepUsing(jobs.Get(shardsJob).Get("steps").Items(), "actions/upload-artifact")
	steps := action.Get("runs").Get("steps").Items()
	download, position := stepUsing(steps, "actions/download-artifact")
	if upload == nil || download == nil {
		c.emitf("handoff", "the shards do not hand over through upload-artifact and download-artifact")
		return
	}
	if _, checkout := stepUsing(steps, "actions/checkout"); checkout < 0 || checkout > position {
		c.emitf("handoff", "the download comes before the checkout, which cleans it away")
	}
	sent, received := upload.Get("with"), download.Get("with")
	if prefix, perShard := strings.CutSuffix(sent.Get("name").Text(), matrixShard); !perShard ||
		received.Get("pattern").Text() != prefix+"*" || !received.Get("merge-multiple").IsTrue() {
		c.emitf("handoff", "the artifacts are not one per shard, all unpacked into one directory")
	}
	if !sent.Get("path").Is(handoffDir) || !received.Get("path").Is(handoffDir) {
		c.emitf("handoff", "the hand-off is not %s on both sides", handoffDir)
	}
	if !sent.Get("if-no-files-found").Is("error") {
		c.emitf("handoff", "a shard that left nothing uploads nothing and passes")
	}
	if !upload.Get("if").Is("!cancelled()") {
		c.emitf("handoff", "a shard that failed does not hand over what failed")
	}
	if !download.Get("if").Is("inputs.test_shard == 'merged'") {
		c.emitf("handoff", "the download does not run in the merge, and there alone")
	}
	if upload.Get("continue-on-error").Truthy() || download.Get("continue-on-error").Truthy() {
		c.emitf("handoff", "a hand-off that failed passes its job")
	}
}

// checkArtifactNames holds the shards of a Flutter suite and those of a Yarn suite to names that
// neither merge takes for its own. An artifact belongs to the whole run, and one run can hold both.
func (c *checker) checkArtifactNames(jobs, yarnJobs *yamldoc.Node) {
	prefix := func(of *yamldoc.Node) string {
		upload, _ := stepUsing(of.Get(shardsJob).Get("steps").Items(), "actions/upload-artifact")
		return strings.TrimSuffix(upload.Get("with").Get("name").Text(), matrixShard)
	}
	ours, theirs := prefix(jobs), prefix(yarnJobs)
	if strings.HasPrefix(ours, theirs) || strings.HasPrefix(theirs, ours) {
		c.emitf("handoff", "a merge would take the shards of the other ecosystem: %s* and %s*", ours, theirs)
	}
}

// checkDocs holds the documentation to the workflow: the range the table ends at, the check to require
// instead, and the suite's row.
func (c *checker) checkDocs(base *yamldoc.Node, limit int) error {
	readme, err := c.read("README.md")
	if err != nil {
		return err
	}
	agents, err := c.read("AGENTS.md")
	if err != nil {
		return err
	}
	bound := fmt.Sprintf("from 1 to %d", limit)
	description := base.Get("on").Get("workflow_call").Get("inputs").Get(shardsInput).Get("description").Text()
	_, section, found := strings.Cut(readme, "# "+readmeHeading+"\n")
	if !found {
		c.emitf("docs", "README.md has no section headed '%s'", readmeHeading)
	}
	section, _, _ = strings.Cut(section, "\n#### ")
	for _, term := range []string{bound, mergedName, "deployment_required_checks"} {
		if !strings.Contains(strings.Join(strings.Fields(description), " "), term) {
			c.emitf("docs", "the description of `%s` does not say '%s'", shardsInput, term)
		}
		if found && !strings.Contains(strings.Join(strings.Fields(section), " "), term) {
			c.emitf("docs", "README.md's '%s' does not say '%s'", readmeHeading, term)
		}
	}
	if !strings.Contains(agents, suiteRow) {
		c.emitf("docs", "AGENTS.md's suite table has no %s row", suiteRow)
	}
	return nil
}
