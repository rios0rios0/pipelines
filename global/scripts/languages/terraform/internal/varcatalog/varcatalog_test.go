package varcatalog_test

import (
	"testing"

	"github.com/stretchr/testify/assert"

	"github.com/rios0rios0/pipelines/global/scripts/languages/terraform/internal/varcatalog"
)

func TestIsGenerated(t *testing.T) {
	t.Parallel()

	t.Run("should recognise a file that opens with the marker", func(t *testing.T) {
		t.Parallel()
		// given
		source := varcatalog.Marker + "\n\nvariable \"a\" {}\n"

		// when
		generated := varcatalog.IsGenerated(source)

		// then
		assert.True(t, generated)
	})

	t.Run("should not recognise the marker anywhere but at the start of the file", func(t *testing.T) {
		t.Parallel()
		// given
		source := "variable \"a\" {}\n" + varcatalog.Marker + "\n"

		// when
		generated := varcatalog.IsGenerated(source)

		// then
		assert.False(t, generated)
	})
}
