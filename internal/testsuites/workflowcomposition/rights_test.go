package main

import (
	"strings"
	"testing"

	"github.com/stretchr/testify/assert"
)

// rightsTree is a directory in which every entry of both lists excuses a job, with `extra` over it.
func rightsTree(extra map[string]string) map[string]string {
	jobs := map[string]string{"go.yaml": "  test:\n    permissions: {contents: read}\n"}
	for entry := range callerRights() {
		file, job, one := strings.Cut(entry, " ")
		if !one {
			file, job = "go-docker.yaml", entry
		}
		jobs[file] += "  " + job + ":\n    runs-on: 'x'\n"
	}
	for entry := range writingJobs() {
		file, job, _ := strings.Cut(entry, " ")
		jobs[file] += "  " + job + ":\n    permissions: {contents: write}\n"
	}
	files := map[string]string{}
	for file, text := range jobs {
		files[file] = "on:\n  workflow_call:\njobs:\n" + text
	}
	return withFiles(files, extra)
}

func TestCheckRights(t *testing.T) {
	t.Parallel()

	t.Run("should report nothing when only the listed jobs can write", func(t *testing.T) {
		t.Parallel()
		// given
		directory := workflows(t, rightsTree(nil))

		// when
		found := findings(t, checkRights, directory)

		// then
		assert.Empty(t, found)
	})

	t.Run("should report a job when it can write and no list names it", func(t *testing.T) {
		t.Parallel()
		// given
		directory := workflows(t, rightsTree(map[string]string{
			"new.yml": "jobs:\n  silent: {runs-on: x}\n  loud: {permissions: {actions: write}}\n",
		}))

		// when
		found := findings(t, checkRights, directory)

		// then
		assert.Equal(t, []string{
			"new.yml silent: names no `permissions:`, so it holds every right the caller grants -- give it " +
				"`contents: 'read'`, or list it in callerRights with the reason it writes",
			"new.yml loud: may write, and writingJobs does not name it",
		}, found)
	})

	t.Run("should report an entry when it excuses no job", func(t *testing.T) {
		t.Parallel()
		// given
		directory := workflows(t, without(rightsTree(nil), "go-binary.yaml"))

		// when
		found := findings(t, checkRights, directory)

		// then
		assert.Equal(t, []string{
			"`go-binary.yaml delivery-binary` excuses no job -- remove it from its list in rights.go",
		}, found)
	})
}
