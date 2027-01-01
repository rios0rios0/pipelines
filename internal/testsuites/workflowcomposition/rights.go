package main

import (
	"fmt"
	"path/filepath"
	"slices"
	"strings"
)

// Test 20: a job that checks something holds a token that can only read. A job without a
// `permissions:` block of its own gets everything the caller grants, and a caller that cuts releases
// grants the right to push to `main` and to start workflows. A check runs the project's code and the
// code of every package it installs, so that right was in the hands of all of them.
//
// A called workflow can only lower what its caller gives. A job that NAMES a right the caller does not
// grant stops the whole run before it starts, so a job that has to write in a reusable workflow names
// none and takes the caller's. Those jobs are in callerRights, each with its reason; the jobs that name a
// right to write are in writingJobs. Nothing else may write, in any workflow.

// callerRights are the jobs that name no rights and take the caller's. The key is the job, or
// `<file> <job>` for a job of one workflow alone.
func callerRights() map[string]string {
	return map[string]string{
		"delivery-release":                        "it pushes the tag and cuts the release",
		"delivery-docker":                         "it pushes the image",
		"management-report_results":               "it writes the checks, comments and alerts of the jobs that only read",
		"go-binary.yaml delivery-binary":          "it attaches the archives to the release and attests them",
		"dart-library.yaml delivery-publish_prod": "it signs in to the registry as the workflow",
	}
}

// writingJobs are the jobs that name a right to write, keyed `<file> <job>`.
func writingJobs() map[string]string {
	return map[string]string{
		"aws-ecs.yaml deployment-ecs":                              "it asks for the identity the cloud role trusts, and writes nothing at GitHub",
		"claude-mention.yaml claude-mention":                       "it answers in the discussion and may push a fix",
		"claude-review.yaml claude-review":                         "it posts the review",
		"reusable-claude-mention.yaml claude":                      "it answers in the discussion and may push a fix",
		"reusable-claude-review.yaml claude-review":                "it posts the review",
		"default.yaml management-report_results":                   "it uploads the alerts of this repository",
		"default.yaml dependency-updates":                          "it posts the proof of a dependency update",
		"default.yaml release":                                     "it cuts this repository's release",
		"default.yaml delivery-containers":                         "it pushes this repository's images",
		"dependency-updates-verify.yaml verify-dependency-updates": "it posts the proof of a dependency update",
		"dependency-updates.yaml check-dependency-updates":         "it opens the pull request with the updates",
		"release.yaml delivery-release":                            "it cuts the release",
		"release.yaml update-major-tag":                            "it moves the major tag",
		"update-major-version-tag.yaml update-tag":                 "it moves the major tag",
	}
}

// rightsCanary is a workflow called `canary.yaml` and the number of findings about it.
type rightsCanary struct {
	text     string
	findings int
}

// rightsCanaries run first, so a parser that stops reading rights fails here instead of passing.
func rightsCanaries() []rightsCanary {
	job := func(rights string) string { return "on: {workflow_call: {}}\njobs:\n  a: {" + rights + "runs-on: x}\n" }
	return []rightsCanary{
		{job("permissions: {contents: read}, "), 0},
		{job("permissions: {}, "), 0},
		{job("permissions: read-all, "), 0},
		{job(""), 1},
		{job("permissions: {contents: write}, "), 1},
		{job("permissions: {contents: read, id-token: write}, "), 1},
		{job("permissions: write-all, "), 1},
		// the rights at the top count for a job without its own, and only for that one
		{"permissions: {contents: read}\n" + job(""), 0},
		{"permissions: {contents: write}\n" + job(""), 1},
		{"permissions: {contents: write}\n" + job("permissions: {contents: read}, "), 0},
		// a job that calls a workflow of this repository hands the caller's rights on; that one is read too
		{"jobs:\n  a: {uses: 'rios0rios0/pipelines/.github/workflows/go.yaml@main'}\n", 0},
		{"jobs:\n  a: {uses: 'somebody/else/.github/workflows/go.yaml@main'}\n", 1},
		// a writing job is known by its name, and stays known only without rights of its own
		{"jobs:\n  delivery-release: {runs-on: x}\n", 0},
		{"jobs:\n  delivery-release: {permissions: {contents: write}, runs-on: x}\n", 1},
	}
}

func checkRights(directory string, out *printer) error {
	for index, canary := range rightsCanaries() {
		document, err := parseDocument([]byte(canary.text), standardYAML)
		if err != nil {
			out.line(fmt.Sprintf("rights canary %d does not parse: %v", index+1, err))
			continue
		}
		if found := rightsFindings("canary.yaml", document, map[string]bool{}); len(found) != canary.findings {
			out.line(fmt.Sprintf("the rights check reports %d finding(s) about canary %d, not %d",
				len(found), index+1, canary.findings))
		}
	}
	used := map[string]bool{}
	files := append(globFiles(directory, "*.yaml"), globFiles(directory, "*.yml")...)
	if len(files) == 0 {
		out.line("no workflow under " + directory + " -- the scan read nothing")
	}
	for _, name := range files {
		document, err := loadFile(filepath.Join(directory, name), standardYAML)
		if err != nil {
			out.line(fmt.Sprintf("%s: unreadable (%v)", name, err))
			continue
		}
		for _, finding := range rightsFindings(name, document, used) {
			out.line(finding)
		}
	}
	for _, entry := range staleRights(used) {
		out.line(entry)
	}
	return nil
}

// rightsFindings are the jobs of the workflow `name` that may write and are not listed. Each list entry
// that excuses a job is marked in `used`.
func rightsFindings(name string, document *value, used map[string]bool) []string {
	var findings []string
	for _, job := range document.get("jobs").pairs {
		id := job.key.str()
		rights := job.value.get("permissions")
		if rights == nil {
			rights = document.get("permissions")
		}
		where := name + " " + id
		switch {
		case rights == nil && callsOwnWorkflow(job.value):
		case rights == nil && listed(callerRights(), used, where, id):
		case rights == nil:
			findings = append(findings, where+": names no `permissions:`, so it holds every right the caller grants "+
				"-- give it `contents: 'read'`, or list it in callerRights with the reason it writes")
		case canWrite(rights) && !listed(writingJobs(), used, where):
			findings = append(findings, where+": may write, and writingJobs does not name it")
		}
	}
	return findings
}

// callsOwnWorkflow reports whether a job calls a workflow of this repository, which is read as well.
func callsOwnWorkflow(job *value) bool {
	uses := job.get("uses")
	if uses == nil {
		return false
	}
	return strings.HasPrefix(uses.str(), "rios0rios0/pipelines/") || strings.HasPrefix(uses.str(), "./")
}

// canWrite reports whether a `permissions:` value grants any right to write.
func canWrite(rights *value) bool {
	if len(rights.pairs) == 0 {
		return strings.Contains(rights.str(), "write")
	}
	return slices.ContainsFunc(rights.pairs, func(right pair) bool { return right.value.str() == "write" })
}

func listed(list map[string]string, used map[string]bool, keys ...string) bool {
	for _, key := range keys {
		if list[key] != "" {
			used[key] = true
			return true
		}
	}
	return false
}

// staleRights are the entries that excuse no job, so the lists cannot outlive what they excuse.
func staleRights(used map[string]bool) []string {
	var stale []string
	for _, list := range []map[string]string{callerRights(), writingJobs()} {
		for key := range list {
			if !used[key] {
				stale = append(stale, fmt.Sprintf("`%s` excuses no job -- remove it from its list in rights.go", key))
			}
		}
	}
	slices.Sort(stale)
	return stale
}
