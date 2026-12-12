package iface

import (
	"strings"
	"testing"

	abi "gno.land/p/moul/affinity/v0"
	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

// toy is an affinity.Reader written from scratch, with no graph package
// behind it: the builder must work on any implementation of the ABI.
type toy struct {
	w     map[address]map[address]int
	label map[address]address
}

func newToy() toy {
	return toy{w: map[address]map[address]int{}, label: map[address]address{}}
}

func (t toy) pair(a, b address, ab, ba int) {
	t.edge(a, b, ab)
	t.edge(b, a, ba)
}

func (t toy) edge(from, to address, w int) {
	if t.w[from] == nil {
		t.w[from] = map[address]int{}
	}
	t.w[from][to] = w
}

// sorted is m's keys in address order, so no map order leaks into a read.
func sorted(m map[address]int) []address {
	var out []address
	for a := range m {
		i := len(out)
		out = append(out, a)
		for i > 0 && out[i] < out[i-1] {
			out[i], out[i-1] = out[i-1], out[i]
			i--
		}
	}
	return out
}

func (t toy) Edge(_ string, a, b address) (abi.Edge, bool) {
	w, ok := t.w[a][b]
	return abi.Edge{From: a, To: b, Weight: w}, ok
}

func (t toy) Out(_ string, a address, _ int) []abi.Edge {
	var out []abi.Edge
	for _, b := range sorted(t.w[a]) {
		out = append(out, abi.Edge{From: a, To: b, Weight: t.w[a][b]})
	}
	return out
}
func (t toy) In(string, address, address, int) []abi.Edge { return nil }
func (t toy) Mutual(_ string, a, b address) int         { return abi.MutualOf(t.w[a][b], t.w[b][a]) }
func (t toy) Mutuals(s string, a address, _ int) []abi.Match {
	var out []abi.Match
	for _, b := range sorted(t.w[a]) {
		if m := t.Mutual(s, a, b); m > 0 {
			out = append(out, abi.Match{Addr: b, Score: m})
		}
	}
	return out
}
func (t toy) Suggest(string, address, int) []abi.Suggestion { return nil }
func (t toy) Cluster(_ string, a address) address {
	if l, ok := t.label[a]; ok {
		return l
	}
	return a
}
func (t toy) Matches(string, address, int) []abi.Match { return nil }

func TestTeams(t *testing.T) {
	a, b, c, d := testutils.TestAddress("a"), testutils.TestAddress("b"), testutils.TestAddress("c"), testutils.TestAddress("d")
	r := newToy()
	r.pair(a, b, 90, 90)
	r.pair(c, d, 80, 80)
	r.pair(a, c, -10, 50) // a keeps c away
	r.label[a], r.label[b] = a, a
	r.label[c], r.label[d] = c, c

	teams := Teams(r, "", []address{d, c, b, a, a}, 2)
	uassert.Equal(t, 2, len(teams))
	uassert.Equal(t, 170, teams[0].Cohesion+teams[1].Cohesion, "a with b, c with d")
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

	md := RenderTeams(r, "", []address{a, b}, 2)
	uassert.True(t, strings.Contains(md, "| 1 |"), md)
	uassert.True(t, strings.Contains(RenderTeams(r, "", nil, 2), "Nobody to place."))
}

func ExampleRender() {
	print(Render(""))
	// Output:
	// # A team builder on the affinity ABI
	// This realm imports only the interface package and the team builder over it. Give it any affinity.Reader and a group: matches and ties of mutual 50 or more stay together, weaker ties only decide seating, so a strong pair is never split for a weak bridge, and nobody sits with someone they keep away.
	//
	// ```go
	// teams := iface.Teams(affinity.Reader(), "", people, 4)
	// md := iface.RenderTeams(affinity.Reader(), "", people, 4)
	// ```
}
