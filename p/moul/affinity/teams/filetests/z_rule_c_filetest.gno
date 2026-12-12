// PKGPATH: gno.land/r/moul/main
package main

import (
	"strings"

	"gno.land/p/moul/affinity/graph/v0"
	"gno.land/p/moul/affinity/teams/v0"
	"gno.land/p/nt/testutils/v0"
)

// Rule C, the 3 + 3 + 2 case. Eight people: two triangles (a1 a2 a3, b1 b2
// b3) and a pair (c1 c2), tied all round inside each group and nowhere else,
// teams of 4. With weak ties (30) nothing glues: the weak ties only decide
// seating, the triangles close first (more tied to the rest) and the weak
// pair takes the two places left, so the eight fill two teams of 4. With
// strong ties (70) the three groups are glued and never broken up, so there
// are three teams: 3, 3 and 2.
func main() {
	names := []string{"a1", "a2", "a3", "b1", "b2", "b3", "c1", "c2"}
	addr := map[string]address{}
	var people []address
	for _, n := range names {
		addr[n] = testutils.TestAddress(n)
		people = append(people, addr[n])
	}
	name := func(a address) string {
		for _, n := range names {
			if addr[n] == a {
				return n
			}
		}
		return a.String()
	}
	groups := [][]string{{"a1", "a2", "a3"}, {"b1", "b2", "b3"}, {"c1", "c2"}}
	for _, w := range []int{30, 70} {
		gr, err := graph.NewRoot("", graph.Options{})
		if err != nil {
			panic(err)
		}
		for _, grp := range groups {
			for _, x := range grp {
				for _, y := range grp {
					if x != y {
						if _, err := gr.Set("hackathon:", addr[x], addr[y], w, 1); err != nil {
							panic(err)
						}
					}
				}
			}
		}
		ts := teams.Build(gr.View(), "hackathon:", people, 4)
		println("ties at", w, "make", len(ts), "teams")
		for i, t := range ts {
			var ms []string
			for _, m := range t.Members {
				ms = append(ms, name(m))
			}
			println(" team", i+1, ":", strings.Join(ms, " "), "cohesion", t.Cohesion)
		}
	}
}

// Output:
// ties at 30 make 2 teams
//  team 1 : b1 b3 b2 c1 cohesion 90
//  team 2 : a1 a3 a2 c2 cohesion 90
// ties at 70 make 3 teams
//  team 1 : b1 b3 b2 cohesion 210
//  team 2 : a1 a3 a2 cohesion 210
//  team 3 : c1 c2 cohesion 70
