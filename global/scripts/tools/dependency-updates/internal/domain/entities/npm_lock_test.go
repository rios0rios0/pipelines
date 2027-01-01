package entities_test

import (
	"strings"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"github.com/rios0rios0/pipelines/global/scripts/tools/dependency-updates/internal/domain/entities"
)

// origin is where a locked package comes from, and its checksum.
const origin = `"resolved": "https://registry.npmjs.org/x.tgz", "integrity": "sha512-fixture"`

func TestParseNpmLock(t *testing.T) {
	t.Parallel()

	locked := func(name, version string) entities.AdvisoryQuery {
		return entities.AdvisoryQuery{
			Package: entities.Package{Ecosystem: entities.EcosystemNpm, Name: name}, Version: version,
		}
	}

	t.Run("should list every package once, scoped, nested and renamed ones too", func(t *testing.T) {
		t.Parallel()
		// given
		text := `{"packages": {
			"": {"name": "project", "version": "1.0.0"},
			"node_modules/wrangler": {"version": "4.1.0", ORIGIN},
			"node_modules/ws": {"version": "8.0.0", ORIGIN},
			"node_modules/wrangler/node_modules/ws": {"version": "7.0.0", ORIGIN},
			"node_modules/other/node_modules/ws": {"version": "7.0.0", ORIGIN},
			"node_modules/@scope/part": {"version": "2.0.0", ORIGIN},
			"node_modules/alias": {"name": "real", "version": "3.0.0", ORIGIN}
		}}`

		// when
		lock, err := entities.ParseNpmLock(strings.ReplaceAll(text, "ORIGIN", origin), "wrangler")

		// then
		require.NoError(t, err)
		assert.Equal(t, "4.1.0", lock.Version)
		assert.Equal(t, []entities.AdvisoryQuery{
			locked("@scope/part", "2.0.0"), locked("real", "3.0.0"), locked("wrangler", "4.1.0"),
			locked("ws", "7.0.0"), locked("ws", "8.0.0"),
		}, lock.Packages)
	})

	for name, text := range map[string]string{
		"should fail when it is no JSON":                 "{",
		"should fail when it is empty":                   "",
		"should fail when it does not name the package":  `{"packages": {"node_modules/ws": {"version": "8.0.0", ORIGIN}}}`,
		"should fail when it has the shape of version 1": `{"dependencies": {"wrangler": {"version": "4.1.0", ORIGIN}}}`,
		"should fail when a package comes from elsewhere": `{"packages": {"node_modules/wrangler": {"version": "4.1.0", ORIGIN},
			"node_modules/ws": {"version": "8.0.0", "resolved": "https://example.com/ws.tgz", "integrity": "sha512-fixture"}}}`,
		"should fail when a package has no checksum": `{"packages": {"node_modules/wrangler": {"version": "4.1.0", ORIGIN},
			"node_modules/ws": {"version": "8.0.0", "resolved": "https://registry.npmjs.org/ws.tgz"}}}`,
	} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			// given / when
			_, err := entities.ParseNpmLock(strings.ReplaceAll(text, "ORIGIN", origin), "wrangler")

			// then
			require.Error(t, err)
		})
	}
}
