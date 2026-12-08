package entities

import (
	"regexp"
	"sort"
	"strconv"
	"strings"

	"github.com/rios0rios0/pipelines/global/scripts/languages/terraform/internal/text"
)

// ruleArgumentOrder is rule G's name in every finding it reports.
const ruleArgumentOrder = "argument-order"

var (
	// topLevelDeclaration is a `variable` or `output` block's opening line at
	// column 0, where `terraform fmt` anchors every top-level block.
	topLevelDeclaration = regexp.MustCompile(`(?m)^(variable|output)` + text.Space + `+"([^"]+)"[^\n{]*\{`)
	// indentedVariable is a `variable` block's opening line at any
	// indentation: the catalog's declarations sit indented in heredocs.
	indentedVariable = regexp.MustCompile(`(?m)^[ \t]*(variable)` + text.Space + `+"([^"]+)"[^\n{]*\{`)
)

// VariableArgumentOrder is the order rule G holds a `variable` block's
// arguments to. `type`, `description`, `default`, `sensitive` and the
// `validation` blocks are the order the Terraform style guide gives
// (https://developer.hashicorp.com/terraform/language/style#variables). The
// guide leaves `nullable`, `ephemeral`, `const` and `deprecated` out, so they
// follow `sensitive` in the order the block's reference lists them, and the
// nested blocks come last, below every argument, where the guide's code
// formatting section places them.
func VariableArgumentOrder() []string {
	return []string{
		"type", "description", "default", "sensitive",
		"nullable", "ephemeral", "const", "deprecated",
		"validation",
	}
}

// OutputArgumentOrder is the order rule G holds an `output` block's
// arguments to: the style guide's `type`, `description`, `value`, `sensitive`
// (https://developer.hashicorp.com/terraform/language/style#outputs), then
// the ones it leaves out -- `ephemeral`, `depends_on`, `deprecated` -- in the
// order the block's reference lists them, and the `precondition` blocks last.
func OutputArgumentOrder() []string {
	return []string{
		"type", "description", "value", "sensitive",
		"ephemeral", "depends_on", "deprecated",
		"precondition",
	}
}

// argumentRule is how one kind of block is held to rule G: the keyword that
// opens it and where each argument it knows goes. An argument it does not
// know is never reported and never moved.
type argumentRule struct {
	keyword string
	ranks   map[string]int
}

// argumentRules maps each block keyword rule G reads to its rule.
func argumentRules() map[string]argumentRule {
	rules := map[string]argumentRule{}
	for keyword, order := range map[string][]string{
		"variable": VariableArgumentOrder(),
		"output":   OutputArgumentOrder(),
	} {
		ranks := make(map[string]int, len(order))
		for rank, name := range order {
			ranks[name] = rank
		}
		rules[keyword] = argumentRule{keyword: keyword, ranks: ranks}
	}
	return rules
}

// CheckArguments holds every `variable` and `output` block of a `.tf` file to
// rule G: its arguments in the order of [VariableArgumentOrder] or
// [OutputArgumentOrder]. Only a block that starts in code counts -- a line
// inside a string, a comment or a heredoc that reads like a declaration is
// text, and rewriting it would change what the text says. With `fix` it
// returns the rewritten text and true when it rewrote it.
func CheckArguments(source, path string, fix bool) ([]Finding, string, bool) {
	spans := noncodeSpans(source)
	return checkDeclarations(source, path, topLevelDeclaration, func(offset int) bool {
		_, inside := spanAt(spans, offset)
		return !inside
	}, fix)
}

// CheckCatalogArguments is rule G for the var-catalog catalog, whose
// `variable` declarations each stack's generated `variables-shared.tf` is
// rendered from: they are read at any indentation, in code or in the heredocs
// that hold them, never in a comment or a string.
func CheckCatalogArguments(source, path string, fix bool) ([]Finding, string, bool) {
	spans := noncodeSpans(source)
	return checkDeclarations(source, path, indentedVariable, func(offset int) bool {
		span, inside := spanAt(spans, offset)
		return !inside || span.heredoc
	}, fix)
}

// declaration is one block rule G reads, and where its braces are.
type declaration struct {
	rule    argumentRule
	name    string
	start   int
	open    int
	closing int
}

// checkDeclarations is rule G over every block `pattern` finds where `allowed`
// says one may start. A file whose blocks cannot be read is a warning, never
// a stopped run: the rule reads every `.tf` of the repository, and a file
// Terraform itself cannot parse fails the formatter and the plan anyway.
func checkDeclarations(
	source, path string, pattern *regexp.Regexp, allowed func(int) bool, fix bool,
) ([]Finding, string, bool) {
	declarations, err := findDeclarations(source, pattern, allowed)
	if err != nil {
		unread := warningFinding(ruleArgumentOrder, path,
			"could not read its variable and output blocks ("+err.Error()+"); their arguments were not checked")
		return []Finding{unread}, source, false
	}
	var findings []Finding
	var rewritten strings.Builder
	cursor, changed := 0, false
	for _, found := range declarations {
		if found.start < cursor {
			continue
		}
		label := found.rule.keyword + ` "` + found.name + `" (line ` + strconv.Itoa(lineOf(source, found.start)) + ")"
		body, ok := splitBody(source[found.open+1 : found.closing])
		if !ok {
			findings = append(findings, warningFinding(ruleArgumentOrder, path,
				label+": could not read its arguments; their order was not checked"))
			continue
		}
		reordered, sorted := body.arranged(found.rule.ranks)
		if sorted {
			continue
		}
		if !fix {
			findings = append(findings, errorFinding(ruleArgumentOrder, path, label+": arguments ordered "+
				strings.Join(argumentNames(body.parts), ", ")+"; Terraform's style guide orders them "+
				strings.Join(argumentNames(reordered), ", ")))
			continue
		}
		rewritten.WriteString(source[cursor : found.open+1])
		rewritten.WriteString(body.joined(reordered))
		cursor, changed = found.closing, true
	}
	if !changed {
		return findings, source, false
	}
	rewritten.WriteString(source[cursor:])
	return findings, rewritten.String(), true
}

// findDeclarations are the blocks `pattern` finds where `allowed` says one
// may start, in file order, and an error when one never closes.
func findDeclarations(source string, pattern *regexp.Regexp, allowed func(int) bool) ([]declaration, error) {
	rules := argumentRules()
	var found []declaration
	for _, match := range pattern.FindAllStringSubmatchIndex(source, -1) {
		if !allowed(match[2]) {
			continue
		}
		open := match[1] - 1
		closing, err := MatchingBrace(source, open)
		if err != nil {
			return nil, err
		}
		found = append(found, declaration{
			rule:    rules[source[match[2]:match[3]]],
			name:    source[match[4]:match[5]],
			start:   match[2],
			open:    open,
			closing: closing,
		})
	}
	return found, nil
}

// lineOf is the line an offset is on, counted from one.
func lineOf(source string, offset int) int {
	return 1 + strings.Count(source[:offset], "\n")
}

// noncodeSpan is a string, a comment or a heredoc of a file, and whether it
// is a heredoc.
type noncodeSpan struct {
	start   int
	end     int
	heredoc bool
}

// noncodeSpans are the strings, comments and heredocs of a file, in order.
func noncodeSpans(source string) []noncodeSpan {
	var spans []noncodeSpan
	for at := 0; at < len(source); {
		next := SkipNoncode(source, at)
		if next == at {
			at++
			continue
		}
		spans = append(spans, noncodeSpan{start: at, end: next, heredoc: strings.HasPrefix(source[at:], "<<")})
		at = next
	}
	return spans
}

// spanAt is the string, comment or heredoc holding `offset`, and false when
// the offset is in code.
func spanAt(spans []noncodeSpan, offset int) (noncodeSpan, bool) {
	index := sort.Search(len(spans), func(i int) bool { return spans[i].end > offset })
	if index < len(spans) && spans[index].start <= offset {
		return spans[index], true
	}
	return noncodeSpan{}, false
}

// bodyPart is one piece of a block body, as an exact slice of it: an
// argument -- an attribute or a nested block -- with the comment lines
// directly above it, which move with it; or a blank line, or comment lines a
// blank line parts from the argument below them, which stay where they are.
// An attribute's `value` is the expression after its `=`.
type bodyPart struct {
	name   string
	text   string
	indent string
	value  string
}

// blockBody is the text between a block's braces: the rest of the line the
// block opens on, its parts, and the indentation of the line it closes on.
type blockBody struct {
	head  string
	parts []bodyPart
	tail  string
}

// arranged is the body's parts in the order `ranks` gives: the arguments it
// ranks sorted, stably, among their own places, and every other part -- an
// argument it does not know, a blank line, a loose comment -- left where it
// is; and true when they already were in that order.
func (b blockBody) arranged(ranks map[string]int) ([]bodyPart, bool) {
	items := make([]item, len(b.parts))
	var current []int
	for i, part := range b.parts {
		items[i] = item{block: Block{Name: part.name}, text: part.text}
		if rank, ranked := ranks[part.name]; ranked {
			current = append(current, rank)
		}
	}
	if Sorted(current, compareInts) {
		return b.parts, true
	}
	ordered := pinned(items,
		func(block Block) bool { _, ranked := ranks[block.Name]; return ranked },
		func(a, z Block) int { return ranks[a.Name] - ranks[z.Name] })
	parts := make([]bodyPart, len(ordered))
	for i, piece := range ordered {
		parts[i] = bodyPart{name: piece.block.Name, text: piece.text}
	}
	return parts, false
}

// joined is the body's text with its parts in the order given.
func (b blockBody) joined(parts []bodyPart) string {
	var joined strings.Builder
	joined.WriteString(b.head)
	for _, part := range parts {
		joined.WriteString(part.text)
	}
	joined.WriteString(b.tail)
	return joined.String()
}

// argumentNames are the names of the arguments among `parts`, in order.
func argumentNames(parts []bodyPart) []string {
	var names []string
	for _, part := range parts {
		if part.name != "" {
			names = append(names, part.name)
		}
	}
	return names
}

// splitBody splits the text between a block's braces into parts, and answers
// false when it cannot do so safely: code on the line the block opens on, a
// line that is neither blank, a comment nor the start of an argument, an
// argument that does not end its line, arguments at different indentations
// -- `terraform fmt` gives the arguments of one body one indentation, and a
// value read short would leave a line of it looking like an argument at
// another -- or parts that do not rebuild the text byte for byte. A body on
// one line holds at most one argument, so it has none to order.
func splitBody(source string) (blockBody, bool) {
	if !strings.Contains(source, "\n") {
		return blockBody{head: source}, true
	}
	head, ok := lineEnd(source, 0)
	if !ok {
		return blockBody{}, false
	}
	splitter := &bodySplitter{source: source, at: head, comments: -1, body: blockBody{head: source[:head]}}
	if !splitter.readParts() || !splitter.consistent() {
		return blockBody{}, false
	}
	return splitter.body, true
}

// bodySplitter reads a block body a line at a time.
type bodySplitter struct {
	source string
	at     int
	// comments is where the comment lines waiting for the argument below them
	// start, or -1 when none wait.
	comments int
	body     blockBody
}

// readParts reads every line after the head into parts, and the indentation
// of the line the block closes on into the tail.
func (s *bodySplitter) readParts() bool {
	for s.at < len(s.source) {
		lineStart := s.at
		first := skipBlanks(s.source, lineStart)
		switch {
		case first == len(s.source):
			s.flushComments(lineStart)
			s.body.tail = s.source[lineStart:]
			s.at = first
		case s.source[first] == '\n':
			s.flushComments(lineStart)
			s.body.parts = append(s.body.parts, bodyPart{text: s.source[lineStart : first+1]})
			s.at = first + 1
		case isComment(s.source, first):
			end, ok := lineEnd(s.source, first)
			if !ok {
				return false
			}
			if s.comments < 0 {
				s.comments = lineStart
			}
			s.at = end
		default:
			if !s.readArgument(lineStart, first) {
				return false
			}
		}
	}
	s.flushComments(s.at)
	return true
}

// flushComments makes the comment lines still waiting, when a blank line or
// the end of the body parts them from any argument, a part of their own.
func (s *bodySplitter) flushComments(end int) {
	if s.comments < 0 {
		return
	}
	s.body.parts = append(s.body.parts, bodyPart{text: s.source[s.comments:end]})
	s.comments = -1
}

// readArgument reads the argument whose name starts at `first` into a part,
// with the comment lines waiting above it.
func (s *bodySplitter) readArgument(lineStart, first int) bool {
	nameEnd := identifierEnd(s.source, first)
	if nameEnd == first {
		return false
	}
	at := skipBlanks(s.source, nameEnd)
	end, ok := argumentEnd(s.source, lineStart, at)
	if !ok {
		return false
	}
	start := lineStart
	if s.comments >= 0 {
		start, s.comments = s.comments, -1
	}
	part := bodyPart{name: s.source[first:nameEnd], text: s.source[start:end], indent: s.source[lineStart:first]}
	if isAssignment(s.source, at) {
		part.value = s.source[at+1 : end]
	}
	s.body.parts = append(s.body.parts, part)
	s.at = end
	return true
}

// consistent is true when every argument starts at one indentation and the
// parts rebuild the body byte for byte.
func (s *bodySplitter) consistent() bool {
	indent, seen := "", false
	for _, part := range s.body.parts {
		if part.name == "" {
			continue
		}
		if seen && part.indent != indent {
			return false
		}
		indent, seen = part.indent, true
	}
	return s.body.joined(s.body.parts) == s.source
}

// argumentEnd is the offset just past the line break that ends the argument
// on the line starting at `lineStart`, whose name is followed, from `at`, by
// an attribute's `=` and its value -- read balanced -- or by a nested block's
// labels and braces.
func argumentEnd(source string, lineStart, at int) (int, bool) {
	if isAssignment(source, at) {
		return valueEnd(source, at+1)
	}
	open, ok := blockOpen(source, at)
	if !ok || strings.Contains(source[lineStart:open], "\n") {
		return 0, false
	}
	closing, err := MatchingBrace(source, open)
	if err != nil {
		return 0, false
	}
	return lineEnd(source, closing+1)
}

// valueEnd is the offset just past the line break ending the value that
// starts at `from`, and false when its brackets never balance before one: a
// bracket, line break or `#` inside a string, a comment or a heredoc never
// counts.
func valueEnd(source string, from int) (int, bool) {
	depth := 0
	for at := from; at < len(source); {
		if next := SkipNoncode(source, at); next != at {
			at = next
			continue
		}
		switch current := source[at]; {
		case strings.IndexByte("([{", current) >= 0:
			depth++
		case strings.IndexByte(")]}", current) >= 0:
			depth--
			if depth < 0 {
				return 0, false
			}
		case current == '\n' && depth == 0:
			return at + 1, true
		}
		at++
	}
	return 0, false
}

// blockOpen is the offset of the `{` a nested block's labels lead to from
// `at`, and false when anything but a label stands between.
func blockOpen(source string, at int) (int, bool) {
	for at < len(source) {
		switch {
		case source[at] == '{':
			return at, true
		case source[at] == '"':
			at = skipBlanks(source, SkipNoncode(source, at))
		case identifierEnd(source, at) > at:
			at = skipBlanks(source, identifierEnd(source, at))
		default:
			return 0, false
		}
	}
	return 0, false
}

// lineEnd is the offset just past the line break ending the line `from` is
// on, when only blanks and comments stand between them.
func lineEnd(source string, from int) (int, bool) {
	at := skipBlanks(source, from)
	for at < len(source) && isComment(source, at) {
		at = skipBlanks(source, SkipNoncode(source, at))
	}
	if at >= len(source) || source[at] != '\n' {
		return 0, false
	}
	return at + 1, true
}

// isAssignment is true when an attribute's `=` stands at `at`.
func isAssignment(source string, at int) bool {
	return strings.HasPrefix(source[at:], "=") && !strings.HasPrefix(source[at:], "==")
}

// outputValue is the expression an `output` block's `value` holds -- what
// rule E anchors the output by -- or the whole block when no value can be
// read from it. A description or a comment that names a resource is prose:
// it must not decide where an output goes, and it moves above the value when
// rule G orders the arguments, which would make the two rules disagree.
func outputValue(block string) string {
	open := strings.IndexByte(block, '{')
	if open < 0 {
		return block
	}
	closing, err := MatchingBrace(block, open)
	if err != nil {
		return block
	}
	body, ok := splitBody(block[open+1 : closing])
	if !ok {
		return block
	}
	for _, part := range body.parts {
		if part.name == "value" && part.value != "" {
			return part.value
		}
	}
	return block
}

// isComment is true when a comment starts at `at`.
func isComment(source string, at int) bool {
	return source[at] == '#' || strings.HasPrefix(source[at:], "//") || strings.HasPrefix(source[at:], "/*")
}

// skipBlanks is the offset past the spaces and tabs starting at `at`.
func skipBlanks(source string, at int) int {
	for at < len(source) && (source[at] == ' ' || source[at] == '\t') {
		at++
	}
	return at
}

// identifierEnd is the offset past the argument name starting at `at`: a
// letter or `_`, then letters, digits, `_` and `-`; `at` itself when none
// starts there.
func identifierEnd(source string, at int) int {
	if at >= len(source) || !isLetter(source[at]) && source[at] != '_' {
		return at
	}
	end := at + 1
	for end < len(source) && (isLetter(source[end]) || isDigit(source[end]) || strings.IndexByte("_-", source[end]) >= 0) {
		end++
	}
	return end
}

func isLetter(b byte) bool {
	return isLower(b) || b >= 'A' && b <= 'Z'
}
