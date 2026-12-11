package teams

import (
	"strconv"
	"strings"
	"testing"

	"gno.land/p/moul/affinity/graph/v0"
	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
	gen2 "gno.land/r/moul/affinity/gen2/v0"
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

	// The match (90) beats every tie inside the groups (73 at most), so 0 and
	// 4 sit together and their two groups stay whole: teams of 3, 3 and 2,
	// not two teams of 4 that would break the groups' strongest ties.
	ts := Teams()
	uassert.Equal(t, 3, len(ts))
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

// The live end-to-end run on onyx-1 (2026-12-10, PR 432), replayed: six
// accounts over generation 1, generation 2 and this realm. Community A is t1
// t2 t3 (mutual 70 to 90), community B is t4 t5 (mutual 90), a weak bridge t3
// t4 (20 and 25), t6 one-sided toward t2 and vetoing t1, everything in the
// global scope as it was declared live. Not a filetest: this realm is private,
// and a filetest can neither import a private realm nor see its package.
func TestLiveOnyx(cur realm, t *testing.T) {
	reset()
	ts := make([]address, 7)
	for i := 1; i <= 6; i++ {
		ts[i] = testutils.TestAddress("t" + strconv.Itoa(i))
	}
	for _, e := range [][3]int{
		{1, 2, 90}, {2, 1, 85}, {1, 3, 80}, {3, 1, 75}, {2, 3, 70}, {3, 2, 80},
		{4, 5, 90}, {5, 4, 90},
		{3, 4, 20}, {4, 3, 25},
		{6, 2, 60},  // one-sided
		{6, 1, -50}, // veto
	} {
		testing.SetRealm(testing.NewUserRealm(ts[e[0]]))
		gen1.Set(cross(cur), "", ts[e[1]], e[2])
	}
	r := gen1.Reader()

	uassert.Equal(t, 85, r.Mutual("", ts[1], ts[2]), "min of 90 and 85")
	sug := r.Suggest("", ts[1], 5)
	uassert.Equal(t, 1, len(sug))
	uassert.Equal(t, ts[4], sug[0].Addr, "t4 through t3")
	uassert.Equal(t, 15, sug[0].Score)
	uassert.Equal(t, r.Cluster("", ts[1]), r.Cluster("", ts[3]))
	uassert.NotEqual(t, r.Cluster("", ts[1]), r.Cluster("", ts[5]))

	// The veto and the one-sided edge, never exercised live.
	uassert.Equal(t, 0, r.Mutual("", ts[6], ts[1]))
	uassert.Equal(t, 0, r.Mutual("", ts[6], ts[2]), "one-sided is not mutual")
	uassert.Equal(t, 0, len(r.Suggest("", ts[6], 5)), "a veto and a one-sided edge open no path")
	for _, s := range r.Suggest("", ts[2], 5) {
		uassert.NotEqual(t, ts[6], s.Addr)
	}
	testing.SetRealm(testing.NewUserRealm(ts[1]))
	uassert.AbortsContains(t, cur, "no mutual affinity", func() { gen1.Propose(cross(cur), "", ts[6]) }, "vetoed")
	testing.SetRealm(testing.NewUserRealm(ts[2]))
	uassert.AbortsContains(t, cur, "no mutual affinity", func() { gen1.Propose(cross(cur), "", ts[6]) }, "one-sided")

	testing.SetRealm(testing.NewUserRealm(ts[1]))
	gen1.Propose(cross(cur), "", ts[2])
	uassert.Equal(t, ts[2], r.Matches("", ts[1], 0)[0].Addr)

	// Generation 2 writes through to generation 1.
	testing.SetRealm(testing.NewUserRealm(gen1.Owner()))
	gen1.AllowExtension(cross(cur), "gno.land/r/moul/affinity/gen2/v0")
	testing.SetOriginCaller(ts[5])
	testing.SetRealm(testing.NewUserRealm(ts[5]))
	gen2.Set(cross(cur), "", ts[6], 60, "rust,climbing")
	e, ok := r.Edge("", ts[5], ts[6])
	uassert.True(t, ok)
	uassert.Equal(t, 60, e.Weight)
	uassert.Equal(t, "rust,climbing", strings.Join(gen2.Reader().Tags("", ts[5], ts[6]), ","))

	// The hackathon: everybody joins, one edge in the hackathon scope.
	for i := 1; i <= 6; i++ {
		testing.SetRealm(testing.NewUserRealm(ts[i]))
		Join(cross(cur))
	}
	testing.SetRealm(testing.NewUserRealm(ts[1]))
	Set(cross(cur), ts[2], 80)

	teams := Teams()
	uassert.Equal(t, 2, len(teams))
	uassert.Equal(t, teamOf(teams, ts[4]), teamOf(teams, ts[5]), "the strongest pair is never split by a bridge")
	uassert.Equal(t, teamOf(teams, ts[1]), teamOf(teams, ts[2]))
	uassert.Equal(t, teamOf(teams, ts[1]), teamOf(teams, ts[3]))
	uassert.NotEqual(t, teamOf(teams, ts[1]), teamOf(teams, ts[6]), "a global veto never shares a team")
}

// What a pair declared in the scope overrides its global mutual, even when
// lower: globally a-b and c-d are at 90, in the hackathon a-c and b-d are at
// 60 and a-b, c-d only at 10, so the teams of 2 are a-c and b-d.
func TestBuildScopeOverridesGlobal(t *testing.T) {
	gr, err := graph.NewRoot("", graph.Options{})
	uassert.NoError(t, err)
	a, b, c, d := hacker(50), hacker(51), hacker(52), hacker(53)
	for _, e := range []struct {
		scope string
		x, y  address
		w     int
	}{
		{"", a, b, 90}, {"", c, d, 90},
		{Scope, a, b, 10}, {Scope, c, d, 10},
		{Scope, a, c, 60}, {Scope, b, d, 60},
	} {
		for _, p := range [][2]address{{e.x, e.y}, {e.y, e.x}} {
			_, err := gr.Set(e.scope, p[0], p[1], e.w, 1)
			uassert.NoError(t, err)
		}
	}
	teams := Build(gr.View(), Scope, []address{a, b, c, d}, 2)
	uassert.Equal(t, 2, len(teams))
	uassert.Equal(t, teamOf(teams, a), teamOf(teams, c))
	uassert.Equal(t, teamOf(teams, b), teamOf(teams, d))
	uassert.Equal(t, 120, teams[0].Cohesion+teams[1].Cohesion, "cohesion reads the scope's 60, not the global 90")
}

// xorshift is a deterministic generator for the property test.
type xorshift uint64

func (x *xorshift) next(n int) int {
	*x ^= *x << 13
	*x ^= *x >> 7
	*x ^= *x << 17
	return int(uint64(*x) % uint64(n))
}

// TestBuildKeepsStrongPairs: on random small graphs (ties in the scope and
// globally, some vetoes, no matches), no proposal separates a pair whose
// affinity is higher than every tie either of the two has inside their own
// team, unless one keeps the other away. Every person is seated once, and no
// team is larger than k.
func TestBuildKeepsStrongPairs(t *testing.T) {
	const scope = "hackathon:"
	for seed := 1; seed <= 24; seed++ {
		rng := xorshift(uint64(seed) * 0x9E3779B97F4A7C15)
		n, k := 4+rng.next(6), 2+rng.next(3)
		gr, err := graph.NewRoot("", graph.Options{})
		uassert.NoError(t, err)
		ppl := make([]address, n)
		for i := range ppl {
			ppl[i] = testutils.TestAddress("p" + strconv.Itoa(seed) + "-" + strconv.Itoa(i))
		}
		for i := range ppl {
			for j := range ppl {
				if i == j || rng.next(3) == 0 {
					continue
				}
				w := 1 + rng.next(100)
				if rng.next(12) == 0 {
					w = -w
				}
				s := scope
				if rng.next(4) == 0 {
					s = ""
				}
				_, err := gr.Set(s, ppl[i], ppl[j], w, 1)
				uassert.NoError(t, err)
			}
		}
		v := gr.View()
		aff := func(a, b address) int {
			if m := v.Mutual(scope, a, b); m > 0 {
				return m
			}
			return v.Mutual("", a, b)
		}
		away := func(a, b address) bool {
			for _, s := range []string{scope, ""} {
				for _, e := range [][2]address{{a, b}, {b, a}} {
					if ed, ok := v.Edge(s, e[0], e[1]); ok && ed.Weight < 0 {
						return true
					}
				}
			}
			return false
		}
		teams := Build(v, scope, ppl, k)
		seated := 0
		for _, tm := range teams {
			uassert.True(t, len(tm.Members) <= k, "seed "+strconv.Itoa(seed)+": a team over k")
			seated += len(tm.Members)
		}
		uassert.Equal(t, n, seated, "seed "+strconv.Itoa(seed)+": everybody seated once")
		best := func(a address) int {
			m := 0
			for _, x := range teams[teamOf(teams, a)].Members {
				if x != a && aff(a, x) > m {
					m = aff(a, x)
				}
			}
			return m
		}
		for i, a := range ppl {
			for _, b := range ppl[i+1:] {
				m := aff(a, b)
				if m == 0 || teamOf(teams, a) == teamOf(teams, b) || away(a, b) {
					continue
				}
				if m > best(a) && m > best(b) {
					t.Errorf("seed %d, k %d: split a pair at %d whose best ties inside are %d and %d", seed, k, m, best(a), best(b))
				}
			}
		}
	}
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
	// Join, say whom you would like to build with, and the graph proposes teams of 4: matched pairs together, then the strongest ties (yours here, else your global ones), nobody with someone they keep away. This realm reads generation 1 live and owns `hackathon:`.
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
