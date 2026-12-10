package teams

import (
	"strconv"
	"testing"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

func reset() {
	g = mustGraph()
	people = nil
}

func hacker(i int) address { return testutils.TestAddress("hacker" + strconv.Itoa(i)) }

func teamOf(ts []Team, a address) int {
	for i, t := range ts {
		for _, m := range t.Members {
			if m == a {
				return i
			}
		}
	}
	return -1
}

// Eight hackers in two friend groups of four, each group tied all round in
// the hackathon scope; 0 and 4 matched across the groups; 3 vetoes 7 in the
// global graph. testing.SetRealm lasts for the calling frame only, so every
// call below sets it itself.
func TestTeams(cur realm, t *testing.T) {
	reset()
	for i := 0; i < 8; i++ {
		testing.SetRealm(testing.NewUserRealm(hacker(i)))
		Join(cross(cur))
	}
	for _, grp := range [][]int{{0, 1, 2, 3}, {4, 5, 6, 7}} {
		for _, i := range grp {
			for _, j := range grp {
				if i != j {
					testing.SetRealm(testing.NewUserRealm(hacker(i)))
					Set(cross(cur), hacker(j), 60+i+j)
				}
			}
		}
	}
	testing.SetRealm(testing.NewUserRealm(hacker(0)))
	Set(cross(cur), hacker(4), 90)
	testing.SetRealm(testing.NewUserRealm(hacker(4)))
	Set(cross(cur), hacker(0), 90)
	testing.SetRealm(testing.NewUserRealm(hacker(4)))
	Propose(cross(cur), hacker(0))
	testing.SetRealm(testing.NewUserRealm(hacker(3)))
	gen1.Set(cross(cur), "", hacker(7), -50)

	ts := Teams()
	uassert.Equal(t, 2, len(ts))
	total := 0
	for _, tm := range ts {
		uassert.True(t, len(tm.Members) <= TeamSize)
		uassert.True(t, tm.Cohesion > 0)
		total += len(tm.Members)
	}
	uassert.Equal(t, 8, total)
	uassert.Equal(t, teamOf(ts, hacker(0)), teamOf(ts, hacker(4)), "a match sits together")
	uassert.NotEqual(t, teamOf(ts, hacker(3)), teamOf(ts, hacker(7)), "a global veto never shares a team")

	// The hackathon owns its scope: generation 1's "hackathon:" rows are hidden.
	testing.SetRealm(testing.NewUserRealm(hacker(1)))
	gen1.Set(cross(cur), Scope, hacker(2), -100)
	uassert.True(t, Reader().Mutual(Scope, hacker(1), hacker(2)) > 0)
}

func TestTeamsRules(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(hacker(0)))
	Join(cross(cur))
	testing.SetRealm(testing.NewUserRealm(hacker(0)))
	uassert.AbortsContains(t, cur, "already joined", func() { Join(cross(cur)) })
	testing.SetRealm(testing.NewUserRealm(hacker(0)))
	uassert.AbortsContains(t, cur, "has not joined", func() { Set(cross(cur), hacker(1), 50) })
	testing.SetRealm(testing.NewUserRealm(hacker(1)))
	uassert.AbortsContains(t, cur, "has not joined", func() { Set(cross(cur), hacker(0), 50) })
	testing.SetRealm(testing.NewUserRealm(hacker(0)))
	Leave(cross(cur))
	uassert.Equal(t, 0, len(People()))
	for i := 0; i < MaxPeople; i++ {
		testing.SetRealm(testing.NewUserRealm(hacker(100 + i)))
		Join(cross(cur))
	}
	testing.SetRealm(testing.NewUserRealm(hacker(0)))
	uassert.AbortsContains(t, cur, "full", func() { Join(cross(cur)) })
	uassert.Equal(t, MaxPeople/TeamSize, len(Teams()), "strangers fill teams evenly")

	// The organizer cleans a roster filled by strangers.
	testing.SetRealm(testing.NewUserRealm(hacker(100)))
	uassert.AbortsContains(t, cur, "only the organizer", func() { Kick(cross(cur), hacker(101)) })
	testing.SetRealm(testing.NewUserRealm(Organizer()))
	Kick(cross(cur), hacker(101))
	uassert.Equal(t, MaxPeople-1, len(People()))
	testing.SetRealm(testing.NewUserRealm(Organizer()))
	NewRound(cross(cur))
	uassert.Equal(t, 0, len(People()))

	// Removing an edge works toward somebody who left.
	testing.SetRealm(testing.NewUserRealm(hacker(0)))
	Join(cross(cur))
	testing.SetRealm(testing.NewUserRealm(hacker(1)))
	Join(cross(cur))
	testing.SetRealm(testing.NewUserRealm(hacker(0)))
	Set(cross(cur), hacker(1), 70)
	testing.SetRealm(testing.NewUserRealm(hacker(1)))
	Leave(cross(cur))
	testing.SetRealm(testing.NewUserRealm(hacker(0)))
	Set(cross(cur), hacker(1), 0)
	_, ok := Reader().Edge(Scope, hacker(0), hacker(1))
	uassert.False(t, ok)

	testing.SetRealm(testing.NewUserRealm(hacker(0)))
	uassert.AbortsContains(t, cur, "no registered heir", func() { Reparent(cross(cur)) })
}

// Five hackers: 0-1-2 tied all round, 3 and 4 tied to each other. An Example
// has no realm to call from, so it fills the realm's state directly.
func ExampleRender() {
	reset()
	for i := 0; i < 5; i++ {
		people = append(people, hacker(i))
	}
	for _, p := range [][2]int{{0, 1}, {1, 2}, {0, 2}, {3, 4}} {
		g.Set(Scope, hacker(p[0]), hacker(p[1]), 80, 1)
		g.Set(Scope, hacker(p[1]), hacker(p[0]), 70, 1)
	}
	print(Render(""))
	// Output:
	// # Hackathon teams
	// Join, say whom you would like to build with, and the graph proposes teams of 4: matched pairs together, clusters together, nobody with someone they keep away. This realm reads generation 1 live and owns `hackathon:`.
	//
	// [Join](/r/moul/affinity/examples/teams/v0$help&func=Join) · [I would build with](/r/moul/affinity/examples/teams/v0$help&func=Set&to=&weight=50) · [Pair me for sure](/r/moul/affinity/examples/teams/v0$help&func=Propose&to=)
	//
	// ## Proposed teams
	// 5 of 32 places taken.
	//
	// | team | members | cohesion | matched pairs |
	// | --- | --- | --- | --- |
	// | 1 | `g1dpskx6…xux4`, `g1dpskx6…d4u8`, `g1dpskx6…f0fq` | 210 | 0 |
	// | 2 | `g1dpskx6…9glf`, `g1dpskx6…zxnj` | 70 | 0 |
}
