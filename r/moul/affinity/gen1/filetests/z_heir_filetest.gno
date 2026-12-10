// PKGPATH: gno.land/r/moul/main
package main

import (
	"testing"

	"gno.land/p/moul/affinity/graph/v0"
	"gno.land/p/nt/testutils/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

// PAUSED + HEIR: this realm is an heir attached to v1 in FOLLOW mode. The
// owner pauses v1 naming it heir; it migrates every row into itself, in
// bounded batches, until v1 is empty. What it reads never changes along the
// way. (v1 offers no Free: freeing one row would leave its twin index row and
// the other side's copy of the weight behind; Migrate refunds the signer too.)
var heir *graph.Graph

func main(cur realm) {
	alice := testutils.TestAddress("alice")
	bob := testutils.TestAddress("bob")
	carol := testutils.TestAddress("carol")

	testing.SetRealm(testing.NewUserRealm(alice))
	gen1.Set(cross(cur), "", bob, 80)
	testing.SetRealm(testing.NewUserRealm(bob))
	gen1.Set(cross(cur), "", alice, 70)
	testing.SetRealm(testing.NewUserRealm(carol))
	gen1.Set(cross(cur), "", alice, 40)

	var err error
	heir, err = graph.NewChild("", gen1.Reader(), graph.Options{Heir: true})
	if err != nil {
		panic(err.Error())
	}
	println("before: v1 rows", gen1.Rows(), "| heir mutual", heir.Mutual("", alice, bob))

	testing.SetRealm(testing.NewUserRealm(gen1.Owner()))
	gen1.Pause(cross(cur), "gno.land/r/moul/main")
	println("v1:", gen1.State(), "heir", gen1.Heir())
	testing.SetRealm(testing.NewCodeRealm("gno.land/r/moul/main"))

	// Migrate: bounded batches, each handed over and deleted in one call.
	batches := 0
	for {
		rows := gen1.Migrate(cross(cur), 4)
		if len(rows) == 0 {
			break
		}
		if _, err := heir.Absorb(rows); err != nil {
			panic(err.Error())
		}
		batches++
	}
	println("migrated in", batches, "batches: v1 rows", gen1.Rows(), "| heir rows", heir.LocalSize())
	println("after: heir mutual", heir.Mutual("", alice, bob), "| v1 mutual", gen1.Reader().Mutual("", alice, bob))
	println("carol's edge and its index arrived together:", len(heir.Out("", carol, 0)), len(heir.In("", alice, "", 0)))
}

// Output:
// before: v1 rows 11 | heir mutual 70
// v1: paused heir gno.land/r/moul/main
// migrated in 3 batches: v1 rows 0 | heir rows 11
// after: heir mutual 70 | v1 mutual 0
// carol's edge and its index arrived together: 1 2
