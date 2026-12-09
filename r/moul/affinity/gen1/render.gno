package affinity

import (
	"strconv"
	"strings"

	"gno.land/p/moul/affinity/graph/v0"
	abi "gno.land/p/moul/affinity/v0"
	"gno.land/p/moul/kit/ui/v0"
	"gno.land/p/moul/md/v0"
	"gno.land/p/moul/realmpath/v0"
)

// PageRows is how many rows each table on an address page shows.
const PageRows = 10

// Render routes two views: the home page, and one address's page at
// ":<address>", optionally "?scope=<scope>".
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
	if !a.IsValid() {
		return md.H1("Not found") + "No such address: " + ui.Inline(req.Path) + "\n"
	}
	return RenderAddress(Reader(), selfURL(), realmPath, scope, a)
}

// realmPath is this realm's module line. tools/onyxbundle rewrites it with
// every other quoted path when the realm is published under another
// namespace.
const realmPath = "gno.land/r/moul/affinity/v1"

// selfURL is this realm's gnoweb path.
func selfURL() string { return strings.TrimPrefix(realmPath, "gno.land") }

// orNone shows a realm path an owner registered, or "none".
func orNone(s string) string {
	if s == "" {
		return "none"
	}
	return md.InlineCode(s)
}

func renderHome() string {
	out := md.H1("Affinity, generation 1")
	out += "A web of affinity, not trust. People declare how they feel about each " +
		"other, from -100 to 100, and only what is mutual counts: a one-sided " +
		"crush moves nothing, a negative weight keeps somebody away.\n\n"

	t := ui.NewTable("state", "rows stored", "successor", "heir")
	t.Row(g.State().String(), strconv.Itoa(g.LocalSize()), orNone(extension), orNone(g.Heir()))
	out += t.String() + "\n"

	out += md.H2("Take part")
	out += ui.Action("Declare an affinity", "Set", "to", "", "scope", "", "weight", "50") +
		" · " + ui.Action("Propose a match", "Propose", "to", "", "scope", "") +
		" · " + ui.Action("Refresh my cluster", "Refresh", "scope", "") + "\n\n"
	out += "Then open your own page: append " + md.InlineCode(":<your address>") +
		" to this one, and " + md.InlineCode("?scope=<scope>") + " for a scope other than the global one.\n\n"

	out += md.H2("Read it from your realm")
	out += md.LanguageCodeBlock("go", `r := affinity.Reader() // affinity.Reader, read-only
r.Suggest("", addr, 5)   // people addr may like
r.Matches("", addr)      // addr's matches`)
	out += md.H2("Build on it")
	out += md.BulletList([]string{
		md.Bold("Follow") + ": `graph.NewChild(\"yours:\", affinity.Reader(), graph.Options{})` reads every other scope live from here and owns yours.",
		md.Bold("Extend") + ": a successor registered by the owner writes base edges here for its users, and adds what this generation lacks.",
	})
	return out
}

// RenderAddress is one address's page, for any Reader: this realm renders its
// own, and a realm attached to it reuses the layout over its own graph. base
// is the gnoweb path every address links to (base + ":" + address).
// actionRealm, when not "", is the realm whose Set(scope, to, weight) and
// Propose(scope, to) the page offers as links; "" offers none. A scope that
// fails abi.ValidateScope renders an error page, whoever calls this.
func RenderAddress(r abi.Reader, base, actionRealm, scope string, a address) string {
	if err := abi.ValidateScope(scope); err != nil {
		return md.H1("Bad scope") + ui.Inline(err.Error()) + "\n"
	}
	scopeName := "global"
	if scope != "" {
		scopeName = scope
	}
	link := func(x address) string {
		q := ""
		if scope != "" {
			q = "?scope=" + scope
		}
		return md.Link(ui.AddrText(x), base+":"+x.String()+q)
	}
	// untrusted-render: a scope is checked against [a-z0-9:_-] by ValidateScope before any page is built
	out := md.H1("Affinity of " + ui.Addr(a))
	out += md.InlineCode(a.String()) + " · scope " + md.InlineCode(scopeName) +
		" · cluster " + link(r.Cluster(scope, a)) + "\n\n"
	declare := func(title string, to address) string {
		if actionRealm == "" {
			return ""
		}
		return ui.ActionIn(actionRealm, title, "Set", "to", to.String(), "scope", scope, "weight", "50")
	}
	if actionRealm != "" {
		out += declare("Declare an affinity for them", a) + " · " +
			ui.ActionIn(actionRealm, "Propose a match", "Propose", "to", a.String(), "scope", scope) + "\n\n"
	}

	out += md.H2("People")
	people := ui.NewTable("who", "mutual affinity", "their cluster")
	for _, m := range r.Mutuals(scope, a, PageRows) {
		people.Row(link(m.Addr), strconv.Itoa(m.Score), link(r.Cluster(scope, m.Addr)))
	}
	out += people.OrEmpty("No mutual tie yet: both sides have to declare a positive weight.") + "\n"

	out += md.H2("People they may like")
	sug := ui.NewTable("who", "score", "via mutual friends", "action")
	for _, s := range r.Suggest(scope, a, PageRows) {
		sug.Row(link(s.Addr), strconv.Itoa(s.Score), strconv.Itoa(s.Via), declare("declare", s.Addr))
	}
	out += sug.OrEmpty("Nobody yet: suggestions come from mutual ties, two hops out.") + "\n"

	out += md.H2("Matches")
	mt := ui.NewTable("with", "mutual affinity")
	for _, m := range r.Matches(scope, a) {
		mt.Row(link(m.Addr), strconv.Itoa(m.Score))
	}
	out += mt.OrEmpty("No match yet. Propose to somebody you share a mutual affinity with.") + "\n"

	out += md.H2("Declared")
	dt := ui.NewTable("for", "weight", "mutual", "since block")
	for _, e := range r.Out(scope, a, PageRows) {
		dt.Row(link(e.To), strconv.Itoa(e.Weight), strconv.Itoa(r.Mutual(scope, a, e.To)),
			strconv.FormatInt(e.Height, 10))
	}
	out += dt.OrEmpty("Nothing declared.") + "\n"

	out += md.H2("Declared about them")
	it := ui.NewTable("by", "weight")
	for _, e := range r.In(scope, a, "", PageRows) {
		it.Row(link(e.From), strconv.Itoa(e.Weight))
	}
	out += it.OrEmpty("Nobody has declared anything about them.") + "\n"
	return out
}

// view is compiled against the ABI so a drift between the two fails here.
var _ abi.Reader = graph.View{}
