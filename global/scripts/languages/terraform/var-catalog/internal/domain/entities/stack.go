package entities

import (
	"slices"
	"strings"

	"github.com/rios0rios0/pipelines/global/scripts/languages/terraform/internal/varcatalog"
)

// The names are shared with the order-check, which must recognise the same
// generated files and the same catalog: see the varcatalog package for why
// each is what it is.
const (
	// Marker opens every generated file.
	Marker = varcatalog.Marker
	// OutputName is the file generated in each stack.
	OutputName = varcatalog.OutputName
	// CatalogName is the consumer's catalog, at its repository root.
	CatalogName = varcatalog.CatalogName
)

// Plan is what one stack gets: the catalogued names it uses and does not
// declare itself, and the ones it declares by hand -- preserved, never
// generated, because the local body may say something the canonical one does
// not, and a duplicate declaration is a hard Terraform error.
type Plan struct {
	Generate  []string
	Preserved []string
}

// PlanStack decides a stack's declarations from its own `.tf` sources -- the
// generated file left out -- in name order. A comment never counts as a use.
func PlanStack(sources []string, catalog Catalog) Plan {
	used := map[string]bool{}
	declared := map[string]bool{}
	for _, source := range sources {
		for _, name := range UsedVariables(StripComments(source)) {
			used[name] = true
		}
		for _, name := range DeclaredVariables(source) {
			declared[name] = true
		}
	}
	var plan Plan
	for _, name := range slices.Sorted(func(yield func(string) bool) {
		for name := range catalog {
			if used[name] && !yield(name) {
				return
			}
		}
	}) {
		if declared[name] {
			plan.Preserved = append(plan.Preserved, name)
		} else {
			plan.Generate = append(plan.Generate, name)
		}
	}
	return plan
}

// Render is the generated file for `names`: the marker, then each canonical
// body, a blank line between them. Nothing to generate is no file at all.
func Render(names []string, catalog Catalog) string {
	if len(names) == 0 {
		return ""
	}
	bodies := make([]string, len(names))
	for i, name := range names {
		bodies[i] = catalog[name]
	}
	return Marker + "\n\n" + strings.Join(bodies, "\n\n") + "\n"
}
