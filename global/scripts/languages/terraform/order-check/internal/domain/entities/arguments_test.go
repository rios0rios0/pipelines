package entities_test

import (
	"strings"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"github.com/rios0rios0/pipelines/global/scripts/languages/terraform/order-check/internal/domain/entities"
)

func TestArgumentOrders(t *testing.T) {
	t.Parallel()

	t.Run("should put the style guide's arguments first and the nested blocks last", func(t *testing.T) {
		t.Parallel()
		// given
		variable, output := entities.VariableArgumentOrder(), entities.OutputArgumentOrder()

		// when
		variableGuide, outputGuide := variable[:4], output[:4]

		// then
		assert.Equal(t, []string{"type", "description", "default", "sensitive"}, variableGuide)
		assert.Equal(t, []string{"type", "description", "value", "sensitive"}, outputGuide)
		assert.Equal(t, "validation", variable[len(variable)-1])
		assert.Equal(t, "precondition", output[len(output)-1])
	})
}

func TestCheckArguments(t *testing.T) {
	t.Parallel()

	t.Run("should name the block, its line and both orders when checking", func(t *testing.T) {
		t.Parallel()
		// given
		source := "locals {}\n\nvariable \"image_tag\" {\n  type        = string\n  default     = \"v1.0.0\"\n" +
			"  description = \"Pinned image tag.\"\n}\n\noutput \"endpoint\" {\n  value       = local.url\n" +
			"  description = \"The endpoint.\"\n}\n"

		// when
		findings, rewritten, changed := entities.CheckArguments(source, "variables.tf", false)

		// then
		assert.False(t, changed)
		assert.Equal(t, source, rewritten)
		require.Len(t, findings, 2)
		assert.Equal(t, entities.SeverityError, findings[0].Severity)
		assert.Equal(t, "argument-order", findings[0].Rule)
		assert.Equal(t, `variable "image_tag" (line 3): arguments ordered type, default, description; `+
			"Terraform's style guide orders them type, description, default", findings[0].Message)
		assert.Equal(t, `output "endpoint" (line 9): arguments ordered value, description; `+
			"Terraform's style guide orders them description, value", findings[1].Message)
	})

	t.Run("should move each argument with the comments above it and keep blank lines in place when fixing",
		func(t *testing.T) {
			t.Parallel()
			// given
			source := "variable \"settings\" {\n" +
				"  # The settings every environment shares.\n" +
				"  default = {\n    region = \"eu\" # a { brace in a comment\n  }\n" +
				"  sensitive = true\n" +
				"  mystery   = 1\n" +
				"  description = <<-EOT\n    Settings } with a stray brace.\n  EOT\n" +
				"\n" +
				"  validation {\n    condition     = var.settings != null\n    error_message = \"Required.\"\n  }\n" +
				"  type = map(string)\n" +
				"}\n"

			// when
			findings, rewritten, changed := entities.CheckArguments(source, "variables.tf", true)

			// then
			assert.Empty(t, findings)
			assert.True(t, changed)
			assert.Equal(t, "variable \"settings\" {\n"+
				"  type = map(string)\n"+
				"  description = <<-EOT\n    Settings } with a stray brace.\n  EOT\n"+
				"  mystery   = 1\n"+
				"  # The settings every environment shares.\n"+
				"  default = {\n    region = \"eu\" # a { brace in a comment\n  }\n"+
				"\n"+
				"  sensitive = true\n"+
				"  validation {\n    condition     = var.settings != null\n    error_message = \"Required.\"\n  }\n"+
				"}\n", rewritten)
		})

	t.Run("should leave a file whose blocks are in order exactly as it is", func(t *testing.T) {
		t.Parallel()
		// given
		source := "variable \"a\" {\n  type        = string\n  description = \"A.\"\n  default     = \"a\"\n" +
			"  sensitive   = true\n  nullable    = false\n\n  validation {\n    condition     = true\n" +
			"    error_message = \"Never.\"\n  }\n}\n\nvariable \"b\" { type = string }\n\nvariable \"c\" {}\n\n" +
			"output \"d\" {\n  description = \"D.\"\n  value       = var.a\n  sensitive   = true\n" +
			"  depends_on  = [var.b]\n}\n"

		// when
		findings, rewritten, changed := entities.CheckArguments(source, "main.tf", true)

		// then
		assert.Empty(t, findings)
		assert.False(t, changed)
		assert.Equal(t, source, rewritten)
	})

	t.Run("should not read a declaration inside a heredoc, a string or a comment", func(t *testing.T) {
		t.Parallel()
		// given
		source := "resource \"local_file\" \"generated\" {\n  content = <<-EOT\nvariable \"fake\" {\n" +
			"  default = 1\n  type    = number\n}\n  EOT\n}\n\n/*\nvariable \"old\" {\n  description = \"x\"\n" +
			"  type = string\n}\n*/\n"

		// when
		findings, rewritten, changed := entities.CheckArguments(source, "main.tf", true)

		// then
		assert.Empty(t, findings)
		assert.False(t, changed)
		assert.Equal(t, source, rewritten)
	})

	t.Run("should warn rather than guess when a body's arguments sit at different indentations", func(t *testing.T) {
		t.Parallel()
		// given
		source := "variable \"a\" {\n  default = 1\n    type = number\n}\n"

		// when
		findings, rewritten, changed := entities.CheckArguments(source, "variables.tf", true)

		// then
		assert.False(t, changed)
		assert.Equal(t, source, rewritten)
		require.Len(t, findings, 1)
		assert.Equal(t, entities.SeverityWarning, findings[0].Severity)
		assert.Equal(t, `variable "a" (line 1): could not read its arguments; their order was not checked`,
			findings[0].Message)
	})

	t.Run("should warn and check nothing in a file whose block never closes", func(t *testing.T) {
		t.Parallel()
		// given
		source := "variable \"a\" {\n  default = 1\n  type    = number\n"

		// when
		findings, _, changed := entities.CheckArguments(source, "variables.tf", false)

		// then
		assert.False(t, changed)
		require.Len(t, findings, 1)
		assert.Equal(t, entities.SeverityWarning, findings[0].Severity)
		assert.True(t, strings.HasPrefix(findings[0].Message, "could not read its variable and output blocks"))
	})
}

func TestCheckCatalogArguments(t *testing.T) {
	t.Parallel()

	catalog := "# Canonical declarations.\n/*\n  variable \"commented\" {\n    default = 1\n    type = number\n  }\n*/\n" +
		"locals {\n  declarations = {\n    region = <<-EOT\n      variable \"region\" {\n" +
		"        type        = string\n        default     = \"eu\"\n        description = \"The region.\"\n" +
		"      }\n    EOT\n  }\n}\n"

	t.Run("should report a declaration a heredoc holds, and none a comment holds, when checking", func(t *testing.T) {
		t.Parallel()
		// given
		path := ".terraform-var-catalog.hcl"

		// when
		findings, _, changed := entities.CheckCatalogArguments(catalog, path, false)

		// then
		assert.False(t, changed)
		require.Len(t, findings, 1)
		assert.Equal(t, `variable "region" (line 11): arguments ordered type, default, description; `+
			"Terraform's style guide orders them type, description, default", findings[0].Message)
	})

	t.Run("should reorder the declaration at its own indentation when fixing", func(t *testing.T) {
		t.Parallel()
		// given
		path := ".terraform-var-catalog.hcl"

		// when
		_, rewritten, changed := entities.CheckCatalogArguments(catalog, path, true)

		// then
		assert.True(t, changed)
		assert.Contains(t, rewritten, "      variable \"region\" {\n        type        = string\n"+
			"        description = \"The region.\"\n        default     = \"eu\"\n      }\n    EOT\n")
		assert.Contains(t, rewritten, "  variable \"commented\" {\n    default = 1\n    type = number\n  }\n")
	})
}
