package affinity

import (
	"strconv"
	"strings"

	"gno.land/p/moul/affinity/graph/v0"
	abi "gno.land/p/moul/affinity/v0"
	"gno.land/p/moul/kit/ui/v0"
	"gno.land/p/moul/md/v0"
	"gno.land/p/moul/realmpath/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

// Render routes the home page and ":<address>[?scope=<scope>]".
func Render(path string) string {
	req := realmpath.Parse(path)
	scope := req.Query.Get("scope")
	if err := abi.ValidateScope(scope); err != nil {
		return md.H1("Bad scope") + ui.Inline(err.Error()) + "\n"
	}
	if req.Path == "" {
		return renderHome()
	}
	a := address(req.Path)
	if !graph.ValidAddress(a) {
		return md.H1("Not found") + "No such address: " + ui.Inline(req.Path) + "\n"
	}
	return renderAddress(scope, a)
}

func renderHome() string {
	out := md.H1("Affinity, generation 2")
	out += "The richer successor. Every edge you declare here is written through to " +
		"generation 1, attributed to you, so everything reading generation 1 sees it at " +
		"once. This realm keeps only what generation 1 lacks: tags on an edge, and a profile.\n\n"

	t := ui.NewTable("rows stored here", "generation 1", "generation 1 rows", "this realm registered there")
	registered := "no"
	if gen1.Extension() == realmPath {
		registered = "yes"
	} else if gen1.Extension() != "" {
		registered = "no, another realm is"
	}
	t.Row(strconv.Itoa(Rows()), gen1.State(), strconv.Itoa(gen1.Rows()), registered)
	out += t.String() + "\n"

	out += md.H2("Read it from your realm")
	out += md.LanguageCodeBlock("go", `r := affinity.Reader()      // affinity.Rich: a Reader, plus
r.Tags("", from, to)        // the context on an edge
r.Profile(addr)             // a self-description`)
	out += md.H2("Take part")
	out += ui.Action("Declare an affinity, with tags", "Set", "to", "", "scope", "", "weight", "50", "tags", "") +
		" · " + ui.Action("Write my profile", "SetProfile", "interests", "", "bio", "") +
		" · " + ui.Action("Propose a match", "Propose", "to", "", "scope", "") + "\n\n"
	out += "Look somebody up by appending " + md.InlineCode(":<address>") + " to this page.\n"
	return out
}

// realmPath is this realm's module line: the extension v1 must have
// registered, and the base of its own links.
const realmPath = "gno.land/r/moul/affinity/gen2/v0"

// untrusted-render: tags and interests are checked against [a-z0-9-] by graph.ParseWords at write time; the bio goes through ui.Inline
func renderAddress(scope string, a address) string {
	r := rich()
	out := ""
	if p, ok := r.Profile(a); ok {
		out += md.H2("Profile")
		if len(p.Interests) > 0 {
			words := make([]string, 0, len(p.Interests))
			for _, w := range p.Interests {
				words = append(words, md.InlineCode(w))
			}
			out += "Interests: " + strings.Join(words, " ") + "\n\n"
		}
		if p.Bio != "" {
			out += md.Blockquote(ui.Inline(p.Bio))
		}
	}
	out += md.H2("Declared, with context")
	t := ui.NewTable("for", "weight", "tags")
	for _, e := range r.OutTagged(scope, a, gen1.PageRows) {
		tags := make([]string, 0, len(e.Tags))
		for _, tg := range e.Tags {
			tags = append(tags, md.InlineCode(tg))
		}
		t.Row(ui.Addr(e.To), strconv.Itoa(e.Weight), strings.Join(tags, " "))
	}
	out += t.OrEmpty("Nothing declared.") + "\n"
	base := strings.TrimPrefix(realmPath, "gno.land")
	return gen1.RenderAddress(r, base, realmPath, scope, a) + "\n" + out
}
