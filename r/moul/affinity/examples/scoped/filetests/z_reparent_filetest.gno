// PKGPATH: gno.land/r/moul/main
package main

import (
	"testing"

	"gno.land/p/moul/affinity/graph/v0"
	"gno.land/p/nt/testutils/v0"
	scoped "gno.land/r/moul/affinity/examples/scoped/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

// REPARENT: examples/scoped follows generation 1. The owner pauses
// generation 1 naming this realm its heir; this realm migrates every row
// into its own heir graph, and scoped, still reading generation 1, loses the
// global rows. This realm registers its reader in generation 1; anybody then
// calls scoped.Reparent and scoped reads every global row again, through the
// heir, with its own "example:" rows untouched. No redeploy.
var heir *graph.Graph

func main(cur realm) {
	alice := testutils.TestAddress("alice")
	bob := testutils.TestAddress("bob")
	carol := testutils.TestAddress("carol")

	testing.SetRealm(testing.NewUserRealm(alice))
	gen1.Set(cross(cur), "", bob, 80)
	scoped.Set(cross(cur), bob, 40)
	testing.SetRealm(testing.NewUserRealm(bob))
	gen1.Set(cross(cur), "", alice, 70)
	scoped.Set(cross(cur), alice, 50)
	println("before: global", scoped.Mutual("", alice, bob), "| own", scoped.Mutual(scoped.Scope, alice, bob))

	var err error
	heir, err = graph.NewChild("", gen1.Reader(), graph.Options{Heir: true})
	if err != nil {
		panic(err.Error())
	}
	testing.SetRealm(testing.NewUserRealm(gen1.Owner()))
	gen1.Pause(cross(cur), "gno.land/r/moul/main")
	testing.SetRealm(testing.NewCodeRealm("gno.land/r/moul/main"))
	for {
		rows := gen1.Migrate(cross(cur), 64)
		if len(rows) == 0 {
			break
		}
		if _, err := heir.Absorb(rows); err != nil {
			panic(err.Error())
		}
	}
	println("migrated: global", scoped.Mutual("", alice, bob), "| own", scoped.Mutual(scoped.Scope, alice, bob))

	testing.SetRealm(testing.NewCodeRealm("gno.land/r/moul/main"))
	gen1.SetHeirReader(cross(cur), heir.View())
	testing.SetRealm(testing.NewUserRealm(carol))
	scoped.Reparent(cross(cur))
	println("reparented: global", scoped.Mutual("", alice, bob), "| own", scoped.Mutual(scoped.Scope, alice, bob))

	// The heir keeps writing; scoped follows it live, and keeps its own scope.
	if _, err := heir.Set("", carol, alice, 30, 9); err != nil {
		panic(err.Error())
	}
	if _, err := heir.Set("", alice, carol, 60, 9); err != nil {
		panic(err.Error())
	}
	testing.SetRealm(testing.NewUserRealm(alice))
	scoped.Set(cross(cur), bob, 90)
	println("after: heir's new tie", scoped.Mutual("", alice, carol), "| own", scoped.Mutual(scoped.Scope, alice, bob))
}

// Output:
// before: global 70 | own 40
// migrated: global 0 | own 40
// reparented: global 70 | own 40
// after: heir's new tie 30 | own 50
