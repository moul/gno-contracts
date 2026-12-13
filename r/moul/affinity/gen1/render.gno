package gen1

import (
	"strconv"
	"strings"

	"gno.land/p/moul/affinity/graph/v0"
	"gno.land/p/moul/affinity/page/v0"
	abi "gno.land/p/moul/affinity/v0"
	"gno.land/p/moul/kit/ui/v0"
	"gno.land/p/moul/md/v0"
	"gno.land/p/moul/realmpath/v0"
)

// Render routes two views: the home page, and one address's page at
// ":<address>", optionally "?scope=<scope>". The address page is the page
// package's layout, which any realm reading this graph can reuse.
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
	o := page.Options{Base: selfURL(), Actions: realmPath, Scope: scope}
	if in := req.Query.Get("in"); in != "" {
		after := address(in)
		if !graph.ValidAddress(after) {
			return md.H1("Not found") + "No such address: " + ui.Inline(in) + "\n"
		}
		return md.H1("Declared about "+ui.Addr(a)) + page.DeclaredAbout(Reader(), o, a, after)
	}
	return page.Address(Reader(), o, a)
}

// realmPath is this realm's module line. tools/onyxbundle rewrites it with
// every other quoted path when the realm is published under another
// namespace.
const realmPath = "gno.land/r/moul/affinity/gen1/v0"

// selfURL is this realm's gnoweb path.
func selfURL() string { return strings.TrimPrefix(realmPath, "gno.land") }

// realmLink links a realm path an owner registered, by the part after its
// namespace, or says "none". A path on another chain's namespace (onyx's is
// an address) would make the cell wider than a phone.
func realmLink(path string) string {
	if path == "" {
		return "none"
	}
	rel := strings.TrimPrefix(path, "gno.land")
	name := strings.TrimPrefix(rel, "/r/")
	if i := strings.IndexByte(name, '/'); i >= 0 {
		name = name[i+1:]
	}
	return md.Link(name, rel)
}

func renderHome() string {
	out := md.H1("Affinity, generation 1")
	out += "Say who you would like to build with: rate anyone from -100 (keep away) to 100. " +
		"Only what is mutual counts, and the graph turns it into clusters, suggestions and " +
		"matches. A declaration is public; a private one is further down.\n\n"

	out += md.H2("Take part")
	out += md.OrderedList([]string{
		ui.Action("Declare an affinity", "Set", "to", "", "scope", "", "weight", "50") +
			": their address and a weight. An empty scope is the global web; 0 removes it.",
		ui.Action("Propose a match", "Propose", "to", "", "scope", "") +
			" once it is mutual. It holds until one of you unmatches or rates the other 0 or below, " +
			"or a stronger match bumps it.",
		"Open your page: this one followed by " + md.InlineCode(":<your address>") +
			" shows your ties, who you might like and your matches; add " + md.InlineCode("?scope=<scope>") +
			" for another scope.",
	})
	out += "\nYour cluster moves when you write. " + ui.Action("Refresh my cluster", "Refresh", "scope", "") +
		" catches it up without a write.\n"
	if extension != "" {
		out += "\n" + md.Bold("Want tags and a profile?") + " Declare in " + realmLink(extension) +
			" instead: it writes every edge here too.\n"
	}
	out += "\n"

	t := ui.NewTable("state", "rows stored", "extended by", "heir")
	t.Row(g.State().String(), strconv.Itoa(g.LocalSize()), realmLink(extension), realmLink(g.Heir()))
	out += t.String() + "\n"

	out += md.H2("Keep it private")
	out += "A private declaration names nobody: you commit a hash only the person it is for " +
		"can recognize, and when they answer it with Reveal, both edges appear. Everyone sees " +
		"that you committed, nobody else can tell toward whom. Compute the hash locally with " +
		md.InlineCode("graph.CommitTag") + " after publishing your X25519 key, never through a node.\n\n"
	out += ui.Action("Publish my key", "SetPublicKey", "key", "") +
		" · " + ui.Action("Commit", "Commit", "scope", "", "tag", "") +
		" · " + ui.Action("Answer a commitment", "Reveal", "scope", "", "to", "", "dir", "", "theirWeight", "", "myWeight", "", "myTag", "") + "\n\n"

	out += md.H2("Read it from your realm")
	out += md.LanguageCodeBlock("go", `r := gen1.Reader() // affinity.Reader, read-only
r.Suggest("", addr, 5)   // people addr may like
r.Matches("", addr, 0)   // addr's matches`)
	out += md.H2("Build on it")
	out += md.BulletList([]string{
		md.Bold("Follow") + ": `graph.NewChild(\"yours:\", gen1.Reader(), graph.Options{})` reads every other scope live from here and owns yours.",
		md.Bold("Extend") + ": a successor registered by the owner writes base edges here for its users, and adds what this generation lacks.",
	})
	return out
}

// view is compiled against the ABI so a drift between the two fails here.
var _ abi.Reader = graph.View{}
