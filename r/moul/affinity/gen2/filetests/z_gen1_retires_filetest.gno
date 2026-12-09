// PKGPATH: gno.land/r/moul/main
package main

import (
	"strings"
	"testing"

	"gno.land/p/moul/affinity/graph/v0"
	"gno.land/p/moul/lineage/v0"
	"gno.land/p/nt/testutils/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
	gen2 "gno.land/r/moul/affinity/gen2/v0"
)

// Generation 1 retires under generation 2, then generation 2 retires too.
//
//  1. Generation 1 paused: generation 2 refuses base writes and names the heir
//     to go to, keeps profile writes (its own rows), and keeps serving reads.
//  2. This realm, generation 1's heir, migrates every row and registers its
//     reader: generation 2 reads edges from it, so tags still show.
//  3. Generation 2 paused naming this realm: its tag and profile rows migrate
//     here too, and once this realm registers its map there, generation 2's
//     own Reader shows them again: nothing is stranded.
var (
	heir *graph.Graph
	ext  = lineage.New()
)

func main(cur realm) {
	alice := testutils.TestAddress("alice")
	bob := testutils.TestAddress("bob")
	const me = "gno.land/r/moul/main"

	testing.SetRealm(testing.NewUserRealm(gen1.Owner()))
	gen1.AllowExtension(cross(cur), "gno.land/r/moul/affinity/gen2/v0")
	testing.SetOriginCaller(alice)
	testing.SetRealm(testing.NewUserRealm(alice))
	gen2.Set(cross(cur), "", bob, 80, "climbing")
	testing.SetOriginCaller(bob)
	testing.SetRealm(testing.NewUserRealm(bob))
	gen2.Set(cross(cur), "", alice, 70, "")
	testing.SetOriginCaller(alice)
	testing.SetRealm(testing.NewUserRealm(alice))
	gen2.SetProfile(cross(cur), "go", "hi")

	var err error
	heir, err = graph.NewChild("", gen1.Reader(), graph.Options{Heir: true})
	if err != nil {
		panic(err.Error())
	}
	testing.SetRealm(testing.NewUserRealm(gen1.Owner()))
	gen1.Pause(cross(cur), me)

	// 1. Base writes refused with the heir's name; profile writes still fine.
	testing.SetOriginCaller(alice)
	testing.SetRealm(testing.NewUserRealm(alice))
	r := revive(func() { gen2.Set(cross(cur), "", bob, 10, "") })
	println("set:", r)
	testing.SetRealm(testing.NewUserRealm(alice))
	r = revive(func() { gen2.Propose(cross(cur), "", bob) })
	println("propose refused:", r != nil)
	testing.SetRealm(testing.NewUserRealm(alice))
	gen2.SetProfile(cross(cur), "go,gno", "still here")

	// 2. Migrate generation 1 into the heir, register it: reads follow.
	for {
		testing.SetRealm(testing.NewCodeRealm(me))
		rows := gen1.Migrate(cross(cur), 64)
		if len(rows) == 0 {
			break
		}
		if _, err := heir.Absorb(rows); err != nil {
			panic(err.Error())
		}
	}
	println("gen1 rows:", gen1.Rows(), "| gen2 tags before register:", strings.Join(gen2.Reader().Tags("", alice, bob), ","))
	testing.SetRealm(testing.NewCodeRealm(me))
	gen1.SetHeirReader(cross(cur), heir.View())
	println("gen2 after register: mutual", gen2.Reader().Mutual("", alice, bob), "| tags", strings.Join(gen2.Reader().Tags("", alice, bob), ","))
	testing.SetOriginCaller(alice)
	testing.SetRealm(testing.NewUserRealm(alice))
	println("set:", revive(func() { gen2.Set(cross(cur), "", bob, 10, "") }))

	// 3. Generation 2's own exit: its rows come here, nothing stranded.
	testing.SetRealm(testing.NewUserRealm(gen2.Owner()))
	gen2.Pause(cross(cur), me)
	for {
		testing.SetRealm(testing.NewCodeRealm(me))
		rows := gen2.Migrate(cross(cur), 64)
		if len(rows) == 0 {
			break
		}
		if _, err := ext.Absorb(rows); err != nil {
			panic(err.Error())
		}
	}
	_, had := gen2.Reader().Profile(alice)
	testing.SetRealm(testing.NewCodeRealm(me))
	gen2.SetHeirExt(cross(cur), ext.View())
	p, _ := gen2.Reader().Profile(alice)
	println("gen2 rows:", gen2.Rows(), "| here:", ext.LocalSize(), "| profile before register:", had,
		"| gen2 reads, after: tags", strings.Join(gen2.Reader().Tags("", alice, bob), ","), "| bio", p.Bio)
}

// Output:
// set: affinity generation 1 is paused; its heir gno.land/r/moul/main has not taken over yet; generation 2 keeps serving reads and profiles
// propose refused: true
// gen1 rows: 0 | gen2 tags before register:
// gen2 after register: mutual 70 | tags climbing
// set: affinity generation 1 is paused and handed over to gno.land/r/moul/main: declare edges there; generation 2 keeps serving reads and profiles
// gen2 rows: 0 | here: 2 | profile before register: false | gen2 reads, after: tags climbing | bio still here
