package commands_test

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"github.com/rios0rios0/pipelines/global/scripts/tools/dependency-updates/internal/domain/commands"
	"github.com/rios0rios0/pipelines/global/scripts/tools/dependency-updates/internal/domain/entities"
	"github.com/rios0rios0/pipelines/global/scripts/tools/dependency-updates/internal/test/doubles"
)

func TestCheckUpdatesCommandLockFile(t *testing.T) {
	t.Parallel()

	const origin = `"resolved": "https://registry.npmjs.org/x.tgz", "integrity": "sha512-fixture"`
	files := func(ws string) map[string]string {
		return map[string]string{entities.LockedPath: `{"packages": {
			"node_modules/wrangler": {"version": "4.1.0", ` + origin + `},
			"node_modules/ws": {"version": "` + ws + `", ` + origin + `}}}`}
	}
	advisories := &doubles.StubAdvisories{Advisories: []entities.Advisory{{
		ID: "GHSA-1", Severity: "HIGH", Affected: []entities.AffectedPackage{{
			Package: entities.Package{Ecosystem: entities.EcosystemNpm, Name: "ws"},
			Ranges: []entities.AffectedRange{{Type: entities.RangeEcosystem, Events: []entities.RangeEvent{
				{Introduced: "8.0.0"}, {Fixed: "8.1.0"},
			}}},
		}},
	}}}

	current := &doubles.StubReleases{Latests: map[string]string{entities.LockedPackage: "4.1.0"}}

	t.Run("should report a vulnerable package that is only in the lock file", func(t *testing.T) {
		t.Parallel()
		// given / when
		result := check(files("8.0.5"), current, advisories)

		// then
		require.Len(t, result.Vulnerable(), 1)
		assert.Equal(t, entities.LockedPath, result.Vulnerable()[0].Label)
		assert.Equal(t, []string{"GHSA-1"}, entities.AdvisoryIDs(result.Vulnerable()[0].Security.Current))
	})

	t.Run("should judge every package at its own version and propose nothing", func(t *testing.T) {
		t.Parallel()
		// given / when
		result := check(files("8.1.0"), current, advisories)

		// then
		require.Len(t, result.Tasks, 1)
		assert.True(t, result.Tasks[0].Security.Checked)
		assert.Empty(t, result.Vulnerable())
		assert.Empty(t, result.Failed())
		assert.Empty(t, result.Outdated())
	})

	t.Run("should fail the run when the lock file cannot be read", func(t *testing.T) {
		t.Parallel()
		// given / when
		result := check(map[string]string{entities.LockedPath: "{"}, current, advisories)

		// then
		require.Len(t, result.Failed(), 1)
	})

	t.Run("should name a newer release and propose nothing", func(t *testing.T) {
		t.Parallel()
		// given
		releases := &doubles.StubReleases{
			Latests: map[string]string{entities.LockedPackage: "4.2.0"},
			Lists: map[string][]entities.Release{
				entities.LockedPackage: {{Version: "4.2.0", Published: daysAgo(30)}},
			},
		}

		// when
		result := check(files("8.1.0"), releases, advisories)

		// then
		require.Len(t, result.Outdated(), 1)
		assert.Equal(t, "4.2.0", result.Outdated()[0].Latest)
		assert.Empty(t, result.Proposals())
		assert.Empty(t, result.Failed())
	})

	t.Run("should fail a pull request whose lock file brings in a vulnerable package", func(t *testing.T) {
		t.Parallel()
		// given
		scenario := verifyCase{
			base: files("7.0.0"), head: files("8.0.5"), releases: current, advisories: advisories.Advisories,
		}

		// when
		result := scenario.run()

		// then
		require.Len(t, result.Changes, 1)
		assert.Equal(t, commands.VerdictFail, findingOf(t, result.Changes[0], commands.CheckAdvisories).Verdict)
		assert.Equal(t, 1, result.Exit())
	})

	t.Run("should pass a pull request whose lock file takes the fix", func(t *testing.T) {
		t.Parallel()
		// given
		scenario := verifyCase{
			base: files("8.0.5"), head: files("8.1.0"), releases: current, advisories: advisories.Advisories,
		}

		// when
		result := scenario.run()

		// then
		require.Len(t, result.Changes, 1)
		assert.Contains(t, findingOf(t, result.Changes[0], commands.CheckAdvisories).Detail, "fixes GHSA-1")
		assert.Zero(t, result.Exit())
	})

	t.Run("should fail a pull request whose lock file cannot be read", func(t *testing.T) {
		t.Parallel()
		// given
		scenario := verifyCase{
			base: files("8.1.0"), head: map[string]string{entities.LockedPath: "{"}, releases: current,
		}

		// when
		result := scenario.run()

		// then
		require.Len(t, result.Changes, 1)
		assert.Equal(t, 1, result.Exit())
	})

	t.Run("should verify nothing when the lock file is the same", func(t *testing.T) {
		t.Parallel()
		// given
		scenario := verifyCase{base: files("8.0.5"), head: files("8.0.5"), releases: current}

		// when
		result := scenario.run()

		// then
		assert.Empty(t, result.Changes)
	})

	t.Run("should find the lock file where this repository keeps it", func(t *testing.T) {
		t.Parallel()
		// given
		root := filepath.Join("..", "..", "..", "..", "..", "..", "..")

		// when
		text, err := os.ReadFile(filepath.Join(root, filepath.FromSlash(entities.LockedPath)))
		require.NoError(t, err)
		lock, err := entities.ParseNpmLock(string(text), entities.LockedPackage)

		// then
		require.NoError(t, err)
		assert.Greater(t, len(lock.Packages), 50)
	})
}
