// PKGPATH: gno.land/r/moul/main
package main

import (
	"strconv"
	"testing"

	"gno.land/p/nt/testutils/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

// The cost of a graph that has grown: Pairs mutual pairs in a ring, so every
// person has two ties and a cluster label. `gno test -v` prints the storage
// this took; DESIGN.md quotes it per pair. Measured on gno master 4c8ca19
// (round 4): 73,184 B and 263.4M gas at 20 pairs, 152,261 B and 530.7M gas
// at 40, so 3,954 B and 13.4M gas per pair at the margin
// (5 rows: two o/, two i/, one u/).
const Pairs = 20

func p(i int) address { return testutils.TestAddress("p" + strconv.Itoa(i%Pairs)) }

func main(cur realm) {
	for i := 0; i < Pairs; i++ {
		testing.SetRealm(testing.NewUserRealm(p(i)))
		gen1.Set(cross(cur), "", p(i+1), 50+i)
		testing.SetRealm(testing.NewUserRealm(p(i + 1)))
		gen1.Set(cross(cur), "", p(i), 60+i)
	}
	println("v1 rows:", gen1.Rows(), "| p0 ties:", len(gen1.Reader().Out("", p(0), 0)))
}

// Output:
// v1 rows: 100 | p0 ties: 2
