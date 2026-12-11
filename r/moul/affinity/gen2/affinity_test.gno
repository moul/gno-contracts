package gen2

import (
	"strings"
	"testing"

	"gno.land/p/moul/lineage/v0"
	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

var (
	alice = testutils.TestAddress("alice")
	bob   = testutils.TestAddress("bob")
)

// The write-through path with a registered v1 is a filetest
// (filetests/z_extend_filetest.gno), and so is generation 1 retiring under
// this realm (filetests/z_gen1_retires_filetest.gno): pausing generation 1
// here would leak into every later test and example of this package.

func TestRefusesRealmCallers(cur realm, t *testing.T) {
	testing.SetRealm(testing.NewCodeRealm("gno.land/r/moul/affinity/phisher"))
	uassert.AbortsContains(t, cur, "straight from a wallet", func() { Set(cross(cur), "", bob, 50, "") })
	testing.SetRealm(testing.NewCodeRealm("gno.land/r/moul/affinity/phisher"))
	uassert.AbortsContains(t, cur, "straight from a wallet", func() { SetProfile(cross(cur), "go", "hi") })
}

func TestUnregisteredIsRefusedByV1(cur realm, t *testing.T) {
	testing.SetOriginCaller(alice)
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "not the registered extension", func() { Set(cross(cur), "", bob, 50, "go") })
	uassert.Equal(t, 0, Rows(), "a refused write leaves no tag behind")
}

func TestProfile(cur realm, t *testing.T) {
	testing.SetRealm(testing.NewUserRealm(alice))
	SetProfile(cross(cur), "climbing, go,  gno", "I like [links](javascript:alert(1)) and *stars*")
	p, ok := Reader().Profile(alice)
	uassert.True(t, ok)
	uassert.Equal(t, "climbing,go,gno", strings.Join(p.Interests, ","))

	out := Render(alice.String())
	uassert.True(t, strings.Contains(out, `\[links\]`), "the bio is escaped: "+out)
	uassert.False(t, strings.Contains(out, "](javascript"), "no live link survives")

	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "words may only use", func() { SetProfile(cross(cur), "Go!", "") })
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "bio is", func() { SetProfile(cross(cur), "", strings.Repeat("x", 281)) })

	testing.SetRealm(testing.NewUserRealm(alice))
	ClearProfile(cross(cur))
	_, ok = Reader().Profile(alice)
	uassert.False(t, ok)
}

// This realm's own exit: the owner pauses it naming an heir, writes to its
// rows stop, only that heir migrates them, and no other heir can be named
// once it has taken any.
func TestOwnLifecycle(cur realm, t *testing.T) {
	const heir = "gno.land/r/moul/affinity/gen3test"
	testing.SetRealm(testing.NewUserRealm(alice))
	SetProfile(cross(cur), "go", "hi")
	testing.SetRealm(testing.NewUserRealm(bob))
	SetProfile(cross(cur), "gno", "")
	uassert.Equal(t, 2, Rows())

	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "unauthorized", func() { Pause(cross(cur), heir) })
	testing.SetRealm(testing.NewUserRealm(Owner()))
	Pause(cross(cur), heir)
	uassert.Equal(t, "paused", State())
	uassert.Equal(t, heir, Heir())

	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "generation 2 is paused and hands over to "+heir, func() { SetProfile(cross(cur), "go", "") })
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "read-only", func() { ClearProfile(cross(cur)) })
	testing.SetRealm(testing.NewCodeRealm("gno.land/r/moul/affinity/other"))
	uassert.AbortsContains(t, cur, "is not the heir", func() { Migrate(cross(cur), 1) })
	_, ok := Reader().Profile(alice)
	uassert.True(t, ok, "reads keep working while paused")

	testing.SetRealm(testing.NewCodeRealm(heir))
	got := Migrate(cross(cur), 64)
	uassert.Equal(t, 2, len(got))
	uassert.Equal(t, 0, Rows())
	testing.SetRealm(testing.NewUserRealm(Owner()))
	uassert.AbortsContains(t, cur, "already acted", func() { Pause(cross(cur), "gno.land/r/moul/affinity/other") })
	testing.SetRealm(testing.NewCodeRealm("gno.land/r/moul/affinity/other"))
	uassert.AbortsContains(t, cur, "unauthorized", func() { SetHeirExt(cross(cur), lineage.New().View()) })
	testing.SetRealm(testing.NewUserRealm(Owner()))
	uassert.AbortsContains(t, cur, "only a live map can be frozen", func() { Freeze(cross(cur)) })

	// Back to a fresh deploy state for the examples that run after.
	ext = lineage.New()
}

func ExampleRender() {
	print(Render(""))
	// Output:
	// # Affinity, generation 2
	// The richer successor. Every edge you declare here is written through to generation 1, attributed to you, so everything reading generation 1 sees it at once. This realm keeps only what generation 1 lacks: tags on an edge, and a profile.
	//
	// | state | rows stored here | generation 1 | generation 1 rows | this realm registered there |
	// | --- | --- | --- | --- | --- |
	// | live | 0 | live | 0 | no |
	//
	// ## Read it from your realm
	// ```go
	// r := gen2.Reader()      // rich.Reader: an affinity.Reader, plus
	// r.Tags("", from, to)        // the context on an edge
	// r.Profile(addr)             // a self-description
	// ```
	// ## Take part
	// [Declare an affinity, with tags](/r/moul/affinity/gen2/v0$help&func=Set&scope=&tags=&to=&weight=50) · [Write my profile](/r/moul/affinity/gen2/v0$help&func=SetProfile&bio=&interests=) · [Propose a match](/r/moul/affinity/gen2/v0$help&func=Propose&scope=&to=)
	//
	// Look somebody up by appending `:<address>` to this page.
}
