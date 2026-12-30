package workflowexpression_test

import (
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"github.com/rios0rios0/pipelines/internal/testsuites/workflowexpression"
)

func TestHolds(t *testing.T) {
	t.Parallel()

	properties := map[string]workflowexpression.Value{
		"inputs.shards": workflowexpression.Number(4),
		"inputs.empty":  workflowexpression.Text(""),
		"github.ref":    workflowexpression.Text("refs/tags/1.2.3"),
		"needs.a-b.out": workflowexpression.Text("failure"),
	}
	cases := []struct {
		condition string
		failed    bool
		want      bool
	}{
		{"inputs.shards > 1", false, true},
		{"inputs.shards > 1", true, false},                      // no status function: `success() &&` it
		{"failure() && needs.a-b.out == 'FAILURE'", true, true}, // strings compare ignoring case
		{"!cancelled() && (!failure() || inputs.shards <= 1)", true, false},
		{"${{ inputs.shards >= 4 && inputs.shards < 5 }}", false, true},
		{"!false == true", false, true}, // `!` binds tighter than `==`
		{"inputs.shards == '4'", false, true},
		{"null == 0", false, true},
		{"'a' < 'B'", false, true},
		{"'x' > 1 || 'x' <= 1", false, false}, // NaN orders nothing
		{"startsWith(github.ref, 'REFS/TAGS/')", false, true},
		{"inputs.empty || 'it''s'", false, true},
		{"", true, false},
		{"always()", true, true},
	}
	for _, testCase := range cases {
		t.Run("should read "+testCase.condition+" as GitHub does", func(t *testing.T) {
			t.Parallel()
			// given
			context := &workflowexpression.Scenario{Properties: properties, Failed: testCase.failed}

			// when
			got, err := workflowexpression.Holds(testCase.condition, context)

			// then
			require.NoError(t, err)
			assert.Equal(t, testCase.want, got)
		})
	}

	for _, condition := range []string{"github.event_name == 'push'", "fromJSON('1')", "inputs.list[0]",
		"'open", "inputs.shards >", "(inputs.shards", "inputs.shards = 1", "success(1)", "contains('a')"} {
		t.Run("should refuse rather than guess at "+condition, func(t *testing.T) {
			t.Parallel()
			// given
			context := &workflowexpression.Scenario{Properties: properties}

			// when
			_, err := workflowexpression.Holds(condition, context)

			// then
			require.Error(t, err)
		})
	}
}
