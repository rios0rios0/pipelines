package commands_test

import (
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"github.com/rios0rios0/pipelines/global/scripts/languages/terraform/internal/varcatalog"
	"github.com/rios0rios0/pipelines/global/scripts/languages/terraform/order-check/internal/domain/commands"
	"github.com/rios0rios0/pipelines/global/scripts/languages/terraform/order-check/internal/domain/entities"
	"github.com/rios0rios0/pipelines/global/scripts/languages/terraform/order-check/internal/test/doubles"
)

const rootHcl = `dependency "kubernetes" {
  config_path = "${get_path_to_repo_root()}//environments/03_kubernetes/x"
}

dependency "shared" {
  config_path = "${get_path_to_repo_root()}//environments/01_shared/x"
}

terraform {
  source = "${get_path_to_repo_root()}//stacks/04_app"
}

inputs = {
  kube     = dependency.kubernetes.outputs.kube
  registry = dependency.shared.outputs.registry
  orphan   = "nothing declares me"
}
`

const variablesTf = `// SET ON .HCL
variable "kube" {}
variable "registry" {}
`

func repository() *doubles.InMemoryWorkspace {
	return doubles.NewInMemoryWorkspace(map[string]string{
		"environments/04_app/root.hcl":                 rootHcl,
		"environments/04_app/prod/inst/terragrunt.hcl": "include \"root\" {}\ninputs = {\n  ghost = 1\n}\n",
		"stacks/04_app/variables.tf":                   variablesTf,
		"stacks/04_app/main.tf":                        "module \"a\" {}\n",
		"stacks/01_shared/02_common/variables.tf":      "variable \"x\" {}\n",
		".terraform/providers.tf":                      "terraform {\n  required_providers {\n    random = {}\n    azurerm = {}\n  }\n}\n",
	})
}

func defaultConfig() entities.Config {
	return entities.NewConfig(entities.DefaultProviderOrder())
}

func TestCheckOrderCommand(t *testing.T) {
	t.Parallel()

	t.Run("should report every rule a file breaks, in the order the files are checked", func(t *testing.T) {
		t.Parallel()
		// given
		workspace := repository()

		// when
		results, err := commands.NewCheckOrderCommand(workspace, defaultConfig()).Execute(false)

		// then
		require.NoError(t, err)
		require.Len(t, results, 3)
		assert.Equal(t, "environments/04_app/root.hcl", results[0].Path)
		assert.Equal(t, []string{"root-hcl-deps", "root-hcl-inputs", "dead-inputs"},
			[]string{results[0].Findings[0].Rule, results[0].Findings[1].Rule, results[0].Findings[2].Rule})
		assert.Contains(t, results[0].Findings[2].Message, "in stacks/04_app (dead code")
		assert.Equal(t, "stacks/04_app/variables.tf", results[1].Path)
		assert.Equal(t, "environments/04_app/prod/inst/terragrunt.hcl", results[2].Path)
		assert.Contains(t, results[2].Findings[0].Message, ": ghost")
		assert.Empty(t, workspace.Writes)
	})

	t.Run("should rewrite what it can when fixing and keep reporting dead inputs", func(t *testing.T) {
		t.Parallel()
		// given
		workspace := repository()

		// when
		results, err := commands.NewCheckOrderCommand(workspace, defaultConfig()).Execute(true)

		// then
		require.NoError(t, err)
		assert.Equal(
			t,
			[]string{"/repo/environments/04_app/root.hcl", "/repo/stacks/04_app/variables.tf"},
			workspace.Writes,
		)
		assert.True(t, results[0].Fixed)
		require.Len(t, results[0].Findings, 1)
		assert.Equal(t, "dead-inputs", results[0].Findings[0].Rule)
	})

	t.Run("should skip what the config ignores, and the mapping an ignored root.hcl gave", func(t *testing.T) {
		t.Parallel()
		// given
		// With the root ignored, nothing maps the stack's variables to
		// dependency numbers, so rule C has no order to hold them to.
		workspace := repository()
		config, err := entities.ParseConfig([]byte(`{"ignore": ["environments/*"]}`))
		require.NoError(t, err)

		// when
		results, err := commands.NewCheckOrderCommand(workspace, config).Execute(false)

		// then
		require.NoError(t, err)
		assert.Empty(t, results)
	})
}

// unorderedArguments breaks rule C -- `kube` (03) before `registry` (01) --
// and rule G -- `kube`'s default before its description.
const unorderedArguments = `// SET ON .HCL
variable "kube" {
  default     = "k"
  description = "Kube."
}
variable "registry" {}
`

// argumentsRepository is the repository with a stack file two rules break, a
// module output out of the argument order, and a generated file out of it too.
func argumentsRepository() *doubles.InMemoryWorkspace {
	workspace := repository()
	workspace.Files["/repo/stacks/04_app/variables.tf"] = unorderedArguments
	workspace.Files["/repo/modules/foo/outputs.tf"] = "output \"x\" {\n  value       = 1\n  description = \"X.\"\n}\n"
	workspace.Files["/repo/stacks/04_app/variables-shared.tf"] = varcatalog.Marker +
		"\n\nvariable \"y\" {\n  default = 1\n  type    = number\n}\n"
	return workspace
}

func TestCheckOrderCommandArguments(t *testing.T) {
	t.Parallel()

	t.Run("should report a file two rules break as one result and leave a generated file alone", func(t *testing.T) {
		t.Parallel()
		// given
		workspace := argumentsRepository()

		// when
		results, err := commands.NewCheckOrderCommand(workspace, defaultConfig()).Execute(false)

		// then
		require.NoError(t, err)
		require.Len(t, results, 4)
		assert.Equal(t, "stacks/04_app/variables.tf", results[1].Path)
		require.Len(t, results[1].Findings, 2)
		assert.Equal(t, []string{"variables-order", "argument-order"},
			[]string{results[1].Findings[0].Rule, results[1].Findings[1].Rule})
		assert.Equal(t, "modules/foo/outputs.tf", results[3].Path)
		assert.Equal(t, `output "x" (line 1): arguments ordered value, description; `+
			"Terraform's style guide orders them description, value", results[3].Findings[0].Message)
		for _, result := range results {
			assert.NotEqual(t, "stacks/04_app/variables-shared.tf", result.Path)
		}
	})

	t.Run("should order a file's arguments after its blocks and count the file once when fixing", func(t *testing.T) {
		t.Parallel()
		// given
		workspace := argumentsRepository()

		// when
		results, err := commands.NewCheckOrderCommand(workspace, defaultConfig()).Execute(true)

		// then
		require.NoError(t, err)
		assert.Equal(t, "// SET ON .HCL\nvariable \"registry\" {}\nvariable \"kube\" {\n  description = \"Kube.\"\n"+
			"  default     = \"k\"\n}\n", workspace.Files["/repo/stacks/04_app/variables.tf"])
		assert.Equal(t, "output \"x\" {\n  description = \"X.\"\n  value       = 1\n}\n",
			workspace.Files["/repo/modules/foo/outputs.tf"])
		assert.NotContains(t, workspace.Writes, "/repo/stacks/04_app/variables-shared.tf")
		var paths []string
		for _, result := range results {
			if result.Fixed {
				paths = append(paths, result.Path)
			}
		}
		assert.Equal(t, []string{
			"environments/04_app/root.hcl", "stacks/04_app/variables.tf", "modules/foo/outputs.tf",
		}, paths)
	})

	t.Run("should fix the catalog the generated files are rendered from", func(t *testing.T) {
		t.Parallel()
		// given
		workspace := argumentsRepository()
		workspace.Files["/repo/"+varcatalog.CatalogName] = "locals {\n  declarations = {\n    y = <<-EOT\n" +
			"      variable \"y\" {\n        default = 1\n        type    = number\n      }\n    EOT\n  }\n}\n"

		// when
		results, err := commands.NewCheckOrderCommand(workspace, defaultConfig()).Execute(true)

		// then
		require.NoError(t, err)
		assert.Contains(t, workspace.Files["/repo/"+varcatalog.CatalogName],
			"      variable \"y\" {\n        type    = number\n        default = 1\n      }\n")
		assert.Equal(t, varcatalog.CatalogName, results[len(results)-1].Path)
		assert.True(t, results[len(results)-1].Fixed)
	})
}
