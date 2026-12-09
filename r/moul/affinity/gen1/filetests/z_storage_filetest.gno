// PKGPATH: gno.land/r/moul/main
package main

import (
	"testing"

	"gno.land/p/nt/testutils/v0"
	v1 "gno.land/r/moul/affinity/v1"
)

// What a social graph costs per edge, pinned: the scenario DESIGN.md quotes.
// Four declared edges forming two mutual pairs (alice-bob, bob-carol), with
// both indexes, the mutual weights and the cluster labels. Before round 1 of
// the PR #432 review this took 29,387 B in v1: 14 rows on a copy-on-write
// tree, ~2.1 KB each. Now 11 rows (4 o/, 4 i/, 3 u/) on a B+ tree: 9,922 B
// on gno master 4c8ca19, printed by `gno test -v`.
func main(cur realm) {
	alice := testutils.TestAddress("alice")
	bob := testutils.TestAddress("bob")
	carol := testutils.TestAddress("carol")

	testing.SetRealm(testing.NewUserRealm(alice))
	v1.Set(cross(cur), "", bob, 80)
	testing.SetRealm(testing.NewUserRealm(bob))
	v1.Set(cross(cur), "", alice, 70)
	v1.Set(cross(cur), "", carol, 90)
	testing.SetRealm(testing.NewUserRealm(carol))
	v1.Set(cross(cur), "", bob, 90)
	println("v1 rows:", v1.Rows())
}

// Output:
// v1 rows: 11
