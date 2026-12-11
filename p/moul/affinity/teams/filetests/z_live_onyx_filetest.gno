// PKGPATH: gno.land/r/moul/main
package main

import (
	"strconv"
	"strings"

	"gno.land/p/moul/affinity/graph/v0"
	"gno.land/p/moul/affinity/teams/v0"
	"gno.land/p/nt/testutils/v0"
)

// The live end-to-end run on onyx-1 (2026-12-10, PR 432), teams half, under
// rule C. Global graph: community A = t1 t2 t3 (mutual 70 to 90), community
// B = t4 t5 (mutual 90), a weak bridge t3 t4 (20 and 25, mutual 20, under
// Glue), t6 one-sided toward t2 and vetoing t1. In the hackathon scope t1
// declares 80 for t2, one-sided there, so the pair keeps its global 85.
//
// The first cut seated t4 with A for the bridge and left t5 alone. Under rule
// C the bridge glues nothing: A and B are glued by their strong ties, and with
// t6 the veto keeps t6 out of A's team.
func main() {
	ts := make([]address, 7)
	for i := 1; i <= 6; i++ {
		ts[i] = testutils.TestAddress("t" + strconv.Itoa(i))
	}
	name := func(a address) string {
		for i := 1; i <= 6; i++ {
			if ts[i] == a {
				return "t" + strconv.Itoa(i)
			}
		}
		return a.String()
	}
	gr, err := graph.NewRoot("", graph.Options{})
	if err != nil {
		panic(err)
	}
	for _, e := range [][3]int{
		{1, 2, 90}, {2, 1, 85}, {1, 3, 80}, {3, 1, 75}, {2, 3, 70}, {3, 2, 80},
		{4, 5, 90}, {5, 4, 90},
		{3, 4, 20}, {4, 3, 25},
		{6, 2, 60},  // one-sided
		{6, 1, -50}, // veto
	} {
		if _, err := gr.Set("", ts[e[0]], ts[e[1]], e[2], 1); err != nil {
			panic(err)
		}
	}
	if _, err := gr.Set("hackathon:", ts[1], ts[2], 80, 1); err != nil {
		panic(err)
	}
	show := func(label string, people []address) {
		out := teams.Build(gr.View(), "hackathon:", people, teamSize)
		println(label+":", len(out), "teams")
		for i, t := range out {
			var ms []string
			for _, m := range t.Members {
				ms = append(ms, name(m))
			}
			println(" team", i+1, ":", strings.Join(ms, " "), "cohesion", t.Cohesion)
		}
	}
	show("t1..t5", ts[1:6])
	show("t1..t6", ts[1:7])
}

const teamSize = 4

// Output:
// t1..t5: 2 teams
//  team 1 : t1 t2 t3 cohesion 230
//  team 2 : t5 t4 cohesion 90
// t1..t6: 2 teams
//  team 1 : t1 t2 t3 cohesion 230
//  team 2 : t5 t4 t6 cohesion 90
