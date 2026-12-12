// PKGPATH: gno.land/r/moul/main
package main

import (
	"strconv"
	"strings"
	"testing"

	"gno.land/p/nt/testutils/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
	gen2 "gno.land/r/moul/affinity/gen2/v0"
)

// The global graph of the live end-to-end run on onyx-1 (2026-12-10, PR 432),
// replayed over generation 1 and generation 2: six accounts, community A = t1
// t2 t3 (mutual 70 to 90), community B = t4 t5 (mutual 90), a weak bridge t3
// t4 (20 and 25), t6 one-sided toward t2 and vetoing t1. The veto and the
// one-sided edge were never exercised live. The teams half is
// p/moul/affinity/teams/filetests/z_live_onyx_filetest.gno (the builder) and
// examples/teams' TestLiveOnyx (the private realm, which no filetest can
// import).
func main(cur realm) {
	ts := make([]address, 7)
	for i := 1; i <= 6; i++ {
		ts[i] = testutils.TestAddress("t" + strconv.Itoa(i))
	}
	// testing.SetRealm lasts for the calling frame only: every write below
	// sets it in main's own frame.
	for _, e := range liveEdges {
		testing.SetRealm(testing.NewUserRealm(ts[e[0]]))
		gen1.Set(cross(cur), "", ts[e[1]], e[2])
	}
	r := gen1.Reader()
	name := func(a address) string {
		for i := 1; i <= 6; i++ {
			if ts[i] == a {
				return "t" + strconv.Itoa(i)
			}
		}
		return a.String()
	}

	println("mutual t1 t2:", r.Mutual("", ts[1], ts[2]))
	for _, s := range r.Suggest("", ts[1], 5) {
		println("t1 may like:", name(s.Addr), "score", s.Score, "through", s.Via)
	}
	println("t1 and t3 share a cluster:", r.Cluster("", ts[1]) == r.Cluster("", ts[3]))
	println("t1 and t5 share a cluster:", r.Cluster("", ts[1]) == r.Cluster("", ts[5]))

	println("mutual t6 t1 (veto):", r.Mutual("", ts[6], ts[1]))
	println("mutual t6 t2 (one-sided):", r.Mutual("", ts[6], ts[2]))
	println("suggestions for t6:", len(r.Suggest("", ts[6], 5)))
	for _, p := range [][2]int{{1, 6}, {2, 6}, {6, 2}, {1, 2}} {
		testing.SetRealm(testing.NewUserRealm(ts[p[0]]))
		res := "accepted"
		if x := revive(func() { gen1.Propose(cross(cur), "", ts[p[1]]) }); x != nil {
			res = "refused"
		}
		println("propose", name(ts[p[0]]), name(ts[p[1]])+":", res)
	}
	for _, m := range r.Matches("", ts[2], 0) {
		println("t2 matched with:", name(m.Addr), m.Score)
	}

	// Generation 2 writes through to generation 1.
	testing.SetRealm(testing.NewUserRealm(gen1.Owner()))
	gen1.AllowExtension(cross(cur), "gno.land/r/moul/affinity/gen2/v0")
	testing.SetOriginCaller(ts[5])
	testing.SetRealm(testing.NewUserRealm(ts[5]))
	gen2.Set(cross(cur), "", ts[6], 60, "rust,climbing")
	e, _ := r.Edge("", ts[5], ts[6])
	println("gen1 edge t5 t6:", e.Weight, "tags in gen2:", strings.Join(gen2.Reader().Tags("", ts[5], ts[6]), ","))
	println("mutual t5 t6:", r.Mutual("", ts[5], ts[6]))
}

// liveEdges is from, to, weight, as declared on onyx-1.
var liveEdges = [][3]int{
	{1, 2, 90}, {2, 1, 85}, {1, 3, 80}, {3, 1, 75}, {2, 3, 70}, {3, 2, 80},
	{4, 5, 90}, {5, 4, 90},
	{3, 4, 20}, {4, 3, 25},
	{6, 2, 60},  // one-sided
	{6, 1, -50}, // veto
}

// Output:
// mutual t1 t2: 85
// t1 may like: t4 score 15 through 1
// t1 and t3 share a cluster: true
// t1 and t5 share a cluster: false
// mutual t6 t1 (veto): 0
// mutual t6 t2 (one-sided): 0
// suggestions for t6: 0
// propose t1 t6: refused
// propose t2 t6: refused
// propose t6 t2: refused
// propose t1 t2: accepted
// t2 matched with: t1 85
// gen1 edge t5 t6: 60 tags in gen2: rust,climbing
// mutual t5 t6: 0
