// Package scoped is an ecosystem running its own copy of the affinity graph:
// a graph that may only write scopes starting with "example:", attached to
// the first generation in FOLLOW mode.
//
// It reads every global edge live, including the ones written after it was
// deployed, and owns "example:" outright: the first generation accepts any
// scope, so anybody could write "example:" rows there, and this graph hides
// them rather than mix somebody else's edges under its own matches and
// clusters. Nothing it writes ever reaches the first generation, and it has
// no power over it. If the first generation is frozen, this realm keeps
// reading it; if it is paused and migrated to an heir, the global rows it
// inherited leave with the migration; a graph's parent is fixed when it is
// built, so this private realm would be redeployed over the heir.
package scoped

import (
	"chain/runtime"
	"strings"

	"gno.land/p/moul/affinity/graph/v0"
	"gno.land/p/moul/kit/ui/v0"
	"gno.land/p/moul/md/v0"
	"gno.land/p/moul/realmpath/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

// Scope is the one scope this ecosystem writes.
const Scope = "example:"

// realmPath is this realm's module line, for its own links.
const realmPath = "gno.land/r/moul/affinity/examples/scoped/v0"

var g = followV1()

func followV1() *graph.Graph {
	gr, err := graph.NewChild(Scope, gen1.Reader(), graph.Options{})
	if err != nil {
		panic(err.Error())
	}
	return gr
}

func caller(cur realm) address {
	// audit current_guard: safe, cur is the crossing function's own parameter,
	// which the runtime makes current on entry (gno AGENTS.md, interrealm).
	return cur.Previous().Address()
}

func must(err error) {
	if err != nil {
		panic(err.Error())
	}
}

// Set declares the caller's affinity for to, in this ecosystem only. Zero
// removes it.
func Set(cur realm, to address, weight int) {
	must(g.Set(Scope, caller(cur), to, weight, runtime.ChainHeight()))
}

// Propose asks to match the caller with to, in this ecosystem only.
func Propose(cur realm, to address) {
	_, err := g.Propose(Scope, caller(cur), to, runtime.ChainHeight())
	must(err)
}

// Unmatch dissolves the caller's match with other, in this ecosystem.
func Unmatch(cur realm, other address) {
	must(g.Unmatch(Scope, caller(cur), other))
}

// Mutual reads either the inherited global graph (scope "") or this
// ecosystem's (Scope), through one graph.
func Mutual(scope string, a, b address) int { return g.Mutual(scope, a, b) }

// Matches is a's match list in this ecosystem.
func Matches(a address) []address {
	var out []address
	for _, m := range g.Matches(Scope, a) {
		out = append(out, m.Addr)
	}
	return out
}

// Render is the home page, or ":<address>" for both layers side by side.
func Render(path string) string {
	if path == "" {
		return md.H1("A scoped ecosystem") +
			"This realm runs its own affinity graph, attached to generation 1. It reads every " +
			"global edge live and owns " + md.InlineCode(Scope) + " outright. Append " +
			md.InlineCode(":<address>") + " to compare both layers.\n\n" +
			ui.Action("Declare an affinity here", "Set", "to", "", "weight", "50") + " · " +
			ui.Action("Propose a match here", "Propose", "to", "") + "\n"
	}
	// The address pages link to ":<address>?scope=<scope>"; both layers are
	// shown whatever the scope, so only the address is read.
	req := realmpath.Parse(path)
	a := address(req.Path)
	if !graph.ValidAddress(a) {
		return md.H1("Not found") + "No such address: " + ui.Inline(req.Path) + "\n"
	}
	base := strings.TrimPrefix(realmPath, "gno.land")
	return md.H1("Inherited, global") + gen1.RenderAddress(g.View(), base, "", "", a) +
		md.H1("Our own, "+Scope) + gen1.RenderAddress(g.View(), base, "", Scope, a)
}
