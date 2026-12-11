package iface

import (
	"testing"

	abi "gno.land/p/moul/affinity/v0"
	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

// toy is an affinity.Reader written from scratch, with no graph package
// behind it: the builder must work on any implementation of the ABI.
type toy struct {
	w     map[string]int
	label map[address]address
}

func (t toy) Edge(_ string, a, b address) (abi.Edge, bool) {
	w, ok := t.w[a.String()+">"+b.String()]
	return abi.Edge{From: a, To: b, Weight: w}, ok
}
func (t toy) Out(string, address, int) []abi.Edge         { return nil }
func (t toy) In(string, address, address, int) []abi.Edge { return nil }
func (t toy) Mutuals(string, address, int) []abi.Match    { return nil }
func (t toy) Mutual(s string, a, b address) int {
	ab, _ := t.Edge(s, a, b)
	ba, _ := t.Edge(s, b, a)
	return abi.MutualOf(ab.Weight, ba.Weight)
}
func (t toy) Suggest(string, address, int) []abi.Suggestion { return nil }
func (t toy) Cluster(_ string, a address) address {
	if l, ok := t.label[a]; ok {
		return l
	}
	return a
}
func (t toy) Matches(string, address, int) []abi.Match { return nil }

func (t toy) pair(a, b address, ab, ba int) {
	t.w[a.String()+">"+b.String()] = ab
	t.w[b.String()+">"+a.String()] = ba
}

func TestTeams(t *testing.T) {
	a, b, c, d := testutils.TestAddress("a"), testutils.TestAddress("b"), testutils.TestAddress("c"), testutils.TestAddress("d")
	r := toy{w: map[string]int{}, label: map[address]address{}}
	r.pair(a, b, 90, 90)
	r.pair(c, d, 80, 80)
	r.pair(a, c, -10, 50) // a keeps c away
	r.label[a], r.label[b] = a, a
	r.label[c], r.label[d] = c, c

	teams := Teams(r, "", []address{d, c, b, a, a}, 2)
	uassert.Equal(t, 2, len(teams))
	uassert.Equal(t, 90, teams[0].Cohesion+teams[1].Cohesion-80, "a with b, c with d")
	for _, team := range teams {
		uassert.Equal(t, 2, len(team.Members), "duplicates are ignored")
	}

	// Size 3: c must never join a's team, whatever the arithmetic says.
	for _, team := range Teams(r, "", []address{a, b, c, d}, 3) {
		hasA, hasC := false, false
		for _, m := range team.Members {
			hasA = hasA || m == a
			hasC = hasC || m == c
		}
		uassert.False(t, hasA && hasC, "a vetoed c")
	}
}

// The onyx-1 live run's shape (PR 432): A = 1 2 3, B = 4 5 at 90, a weak
// bridge 3-4 at 20, teams of 4, each community under its own label. Seating
// cluster by cluster put 4 with A and left 5 alone.
func TestTeamsKeepTheStrongestPair(t *testing.T) {
	p := make([]address, 6)
	for i := 1; i <= 5; i++ {
		p[i] = testutils.TestAddress("live" + string(rune('0'+i)))
	}
	// The order the old builder failed in: A's label sorts first, and 4, the
	// bridge's end, before 5.
	if p[5] < p[4] {
		p[4], p[5] = p[5], p[4]
	}
	labelA, labelB := address("a"), address("b")
	for _, order := range [][]int{{1, 2, 3, 4, 5}, {5, 4, 3, 2, 1}, {4, 1, 5, 2, 3}} {
		r := toy{w: map[string]int{}, label: map[address]address{}}
		r.pair(p[1], p[2], 90, 85)
		r.pair(p[1], p[3], 80, 75)
		r.pair(p[2], p[3], 70, 80)
		r.pair(p[4], p[5], 90, 90)
		r.pair(p[3], p[4], 20, 25)
		for _, i := range []int{1, 2, 3} {
			r.label[p[i]] = labelA
		}
		r.label[p[4]], r.label[p[5]] = labelB, labelB
		var people []address
		for _, i := range order {
			people = append(people, p[i])
		}
		teams := Teams(r, "", people, 4)
		uassert.Equal(t, 2, len(teams))
		for _, team := range teams {
			has := map[address]bool{}
			for _, m := range team.Members {
				has[m] = true
			}
			uassert.Equal(t, has[p[4]], has[p[5]], "4 and 5 sit together")
			uassert.Equal(t, has[p[1]], has[p[3]], "1 and 3 sit together")
		}
	}
}

func ExampleRender() {
	print(Render(""))
	// Output:
	// # A team builder on the affinity ABI
	// This realm imports only the interface package. Give it any affinity.Reader and a group, and it forms teams around the strongest mutual ties first, so a strong pair is never split for a weak bridge, and never seats two people together when either keeps the other away.
	//
	// ```go
	// teams := iface.Teams(affinity.Reader(), "", people, 4)
	// md := iface.RenderTeams(affinity.Reader(), "", people, 4)
	// ```
}
