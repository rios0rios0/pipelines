// Command darttestshards holds the workflow half of `test_files_per_process` and `test_shards` for
// `.github/tests/test-dart-test-shards.sh`, which explains why each property fails quietly when it
// regresses and runs the other half, the scripts.
//
//	darttestshards <repository root>
//
// It prints one `<group>\t<finding>` line per violation, where <group> names the assertion: input,
// default, jobs, matrix, gates, steps, handoff or docs.
package main

import (
	"fmt"
	"io"
	"os"
	"strings"
)

// The exit statuses: a check that could not run is not a check that failed.
const (
	exitFailed = 1
	exitUsage  = 2
)

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(arguments []string, stdout, stderr io.Writer) int {
	if len(arguments) != 1 {
		_, _ = fmt.Fprintln(stderr, "usage: darttestshards <repository root>")
		return exitUsage
	}
	findings, err := check(arguments[0])
	if err == nil && len(findings) > 0 {
		_, err = io.WriteString(stdout, strings.Join(findings, "\n")+"\n")
	}
	if err != nil {
		_, _ = fmt.Fprintf(stderr, "darttestshards: %v\n", err)
		return exitFailed
	}
	return 0
}
