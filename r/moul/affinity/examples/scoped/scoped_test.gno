package scoped

import (
	"strings"
	"testing"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

var (
	alice = testutils.TestAddress("alice")
	bob   = testutils.TestAddress("bob")
)

// Follow across realms: an edge written to generation 1 AFTER this realm
// attached is visible here at once, and this realm's own edge never reaches
// generation 1.
func TestFollowAcrossRealms(cur realm, t *testing.T) {
	testing.SetRealm(testing.NewUserRealm(alice))
	gen1.Set(cross(cur), "", bob, 80)
	testing.SetRealm(testing.NewUserRealm(bob))
	gen1.Set(cross(cur), "", alice, 60)
	uassert.Equal(t, 60, Mutual("", alice, bob), "a post-attach write of the parent is visible")

	testing.SetRealm(testing.NewUserRealm(alice))
	Set(cross(cur), bob, 90)
	testing.SetRealm(testing.NewUserRealm(bob))
	Set(cross(cur), alice, 70)
	uassert.Equal(t, 70, Mutual(Scope, alice, bob))
	uassert.Equal(t, 0, gen1.Reader().Mutual(Scope, alice, bob), "nothing reaches the parent")

	testing.SetRealm(testing.NewUserRealm(alice))
	Propose(cross(cur), bob)
	uassert.Equal(t, 1, len(Matches(bob)))
	uassert.Equal(t, 0, len(gen1.Reader().Matches(Scope, bob, 0)))

	// Somebody writing "example:" in generation 1, which accepts any scope,
	// reaches nothing here: this realm owns its scope outright.
	carol := carolAddr()
	testing.SetRealm(testing.NewUserRealm(carol))
	gen1.Set(cross(cur), Scope, alice, 100)
	testing.SetRealm(testing.NewUserRealm(alice))
	gen1.Set(cross(cur), Scope, carol, 100)
	uassert.Equal(t, 100, gen1.Reader().Mutual(Scope, alice, carol))
	uassert.Equal(t, 0, Mutual(Scope, alice, carol), "generation 1's rows under our prefix are hidden")

	Unmatch(cross(cur), bob)
	uassert.Equal(t, 0, len(Matches(bob)))

	_, err := g.Set("", alice, bob, 1, 1)
	uassert.True(t, err != nil && strings.Contains(err.Error(), "writes only scopes"), "the global scope is the parent's")
	uassert.True(t, strings.Contains(Render(alice.String()), "## People"), "the address page renders both layers")
	// The links the own-scope section builds land on a page, not "Not found"
	// (round-2 review: the query string was read as part of the address).
	uassert.True(t, strings.Contains(Render(alice.String()+"?scope="+Scope), "Our own"), "a scoped link resolves")
}

// Reparent before generation 1 has an heir reader is refused. The move
// itself is filetests/z_reparent_filetest.gno: the heir has to be a realm of
// its own, and a public one, since generation 1 stores a reference to its
// graph.
func TestReparentNeedsARegisteredHeir(cur realm, t *testing.T) {
	testing.SetRealm(testing.NewUserRealm(carolAddr()))
	uassert.AbortsContains(t, cur, "no registered heir", func() { Reparent(cross(cur)) })
}

func carolAddr() address { return testutils.TestAddress("carol") }

func ExampleRender() {
	print(Render(""))
	// Output:
	// # A scoped ecosystem
	// This realm runs its own affinity graph, attached to generation 1. It reads every global edge live and owns `example:` outright. Append `:<address>` to compare both layers.
	//
	// [Declare an affinity here](/r/moul/affinity/examples/scoped/v0$help&func=Set&to=&weight=50) · [Propose a match here](/r/moul/affinity/examples/scoped/v0$help&func=Propose&to=)
}
