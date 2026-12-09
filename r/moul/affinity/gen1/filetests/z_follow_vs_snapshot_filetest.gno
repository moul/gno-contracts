// PKGPATH: gno.land/r/moul/main
package main

import (
	"testing"

	"gno.land/p/moul/affinity/graph/v0"
	"gno.land/p/nt/testutils/v0"
	v1 "gno.land/r/moul/affinity/v1"
)

// FOLLOW, from another realm: this one attaches a graph to v1 BEFORE
// anything is written. A v1 write made afterwards in the global scope shows
// up here at once; a v1 write in this graph's own scope ("mine:", which v1
// accepts from anybody) does not, because a child owns its scopes outright.
// v1 offers no snapshot: examples/snapshot runs its own snapshotting graph.
var follow *graph.Graph

func main(cur realm) {
	alice := testutils.TestAddress("alice")
	bob := testutils.TestAddress("bob")

	var err error
	follow, err = graph.NewChild("mine:", v1.Reader().(graph.View), graph.Options{})
	if err != nil {
		panic(err.Error())
	}

	testing.SetRealm(testing.NewUserRealm(alice))
	v1.Set(cross(cur), bob, "", 80)
	v1.Set(cross(cur), bob, "mine:", 80)
	testing.SetRealm(testing.NewUserRealm(bob))
	v1.Set(cross(cur), alice, "", 60)
	v1.Set(cross(cur), alice, "mine:", 60)

	println("v1 global:", v1.Reader().Mutual("", alice, bob), "| v1 mine:", v1.Reader().Mutual("mine:", alice, bob))
	println("follow global:", follow.Mutual("", alice, bob), "| follow mine:", follow.Mutual("mine:", alice, bob))
	println("mode:", follow.Mode().String(), "| snapshots:", follow.CanSnapshot())
}

// Output:
// v1 global: 60 | v1 mine: 60
// follow global: 60 | follow mine: 0
// mode: follow | snapshots: false
