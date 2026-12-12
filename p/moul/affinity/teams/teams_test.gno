package teams

import (
	"strconv"
	"testing"

	"gno.land/p/moul/affinity/graph/v0"
	abi "gno.land/p/moul/affinity/v0"
	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

const scope = "hackathon:"

func person(name string) address { return testutils.TestAddress(name) }

// set writes both directions of a pair.
func set(t *testing.T, gr *graph.Graph, s string, a, b address, ab, ba int) {
	t.Helper()
	_, err := gr.Set(s, a, b, ab, 1)
	uassert.NoError(t, err)
	_, err = gr.Set(s, b, a, ba, 1)
	uassert.NoError(t, err)
}

func newGraph(t *testing.T) *graph.Graph {
	t.Helper()
	gr, err := graph.NewRoot("", graph.Options{})
	uassert.NoError(t, err)
	return gr
}

// What a pair declared in the scope overrides its global mutual, even when
// lower: globally a-b and c-d are at 90, in the scope a-c and b-d are at 60
// and a-b, c-d only at 10, so the teams of 2 are a-c and b-d.
func TestScopeOverridesGlobal(t *testing.T) {
	gr := newGraph(t)
	a, b, c, d := person("a"), person("b"), person("c"), person("d")
	set(t, gr, "", a, b, 90, 90)
	set(t, gr, "", c, d, 90, 90)
	set(t, gr, scope, a, b, 10, 10)
	set(t, gr, scope, c, d, 10, 10)
	set(t, gr, scope, a, c, 60, 60)
	set(t, gr, scope, b, d, 60, 60)
	ts := Build(gr.View(), scope, []address{a, b, c, d}, 2)
	uassert.Equal(t, 2, len(ts))
	uassert.Equal(t, TeamOf(ts, a), TeamOf(ts, c))
	uassert.Equal(t, TeamOf(ts, b), TeamOf(ts, d))
	uassert.Equal(t, 120, ts[0].Cohesion+ts[1].Cohesion, "cohesion reads the scope's 60, not the global 90")
}

// Rule C: two triangles and a pair, tied all round inside each group. Under
// Glue nothing glues and the eight fill two teams of 4; at Glue the groups
// stay whole, 3 + 3 + 2.
func TestRuleC(t *testing.T) {
	var ppl []address
	for i := 0; i < 8; i++ {
		ppl = append(ppl, person("rc"+strconv.Itoa(i)))
	}
	groups := [][]int{{0, 1, 2}, {3, 4, 5}, {6, 7}}
	for _, tc := range []struct {
		w     int
		sizes []int
	}{
		{Glue - 1, []int{4, 4}},
		{Glue, []int{3, 3, 2}},
		{90, []int{3, 3, 2}},
	} {
		gr := newGraph(t)
		for _, g := range groups {
			for i, x := range g {
				for _, y := range g[i+1:] {
					set(t, gr, scope, ppl[x], ppl[y], tc.w, tc.w)
				}
			}
		}
		ts := Build(gr.View(), scope, ppl, 4)
		uassert.Equal(t, len(tc.sizes), len(ts), "weight "+strconv.Itoa(tc.w))
		for i, tm := range ts {
			if i < len(tc.sizes) {
				uassert.Equal(t, tc.sizes[i], len(tm.Members), "weight "+strconv.Itoa(tc.w)+", team "+strconv.Itoa(i))
			}
		}
	}
}

// groupsGraph ties each group all round at w and nothing else, and returns
// the people in group order.
func groupsGraph(t *testing.T, sizes []int, w int, prefix string) (*graph.Graph, []address) {
	t.Helper()
	gr := newGraph(t)
	var ppl []address
	for gi, n := range sizes {
		var g []address
		for i := 0; i < n; i++ {
			a := person(prefix + strconv.Itoa(gi) + "m" + strconv.Itoa(i))
			g = append(g, a)
			ppl = append(ppl, a)
		}
		for i, x := range g {
			for _, y := range g[i+1:] {
				set(t, gr, scope, x, y, w, w)
			}
		}
	}
	return gr, ppl
}

// Seating must not open more teams than the groups need: k = 6, groups 3 3
// 2 2 2 with no tie between them is 3 + 3 and 2 + 2 + 2, weak or strong
// (fresh review of rule C: the spreading seat made 5 + 5 + 2).
func TestFewestTeams(t *testing.T) {
	for _, w := range []int{30, 70} {
		gr, ppl := groupsGraph(t, []int{3, 3, 2, 2, 2}, w, "ft")
		ts := Build(gr.View(), scope, ppl, 6)
		uassert.Equal(t, 2, len(ts), "weight "+strconv.Itoa(w))
		for _, tm := range ts {
			uassert.Equal(t, 6, len(tm.Members))
		}
	}
}

// Weak merges cannot leave a team short through vetoes: pairs ab cd ef gh at
// 30, a keeps c away, d keeps e, f keeps b. Merging every pair makes a veto
// triangle (three teams); adfg + bceh is two, honouring every veto.
func TestWeakMergesAndVetoes(t *testing.T) {
	gr := newGraph(t)
	p := map[string]address{}
	var ppl []address
	for _, n := range []string{"a", "b", "c", "d", "e", "f", "g", "h"} {
		p[n] = person("wv" + n)
		ppl = append(ppl, p[n])
	}
	for _, pr := range [][2]string{{"a", "b"}, {"c", "d"}, {"e", "f"}, {"g", "h"}} {
		set(t, gr, scope, p[pr[0]], p[pr[1]], 30, 30)
	}
	for _, v := range [][2]string{{"a", "c"}, {"d", "e"}, {"f", "b"}} {
		_, err := gr.Set(scope, p[v[0]], p[v[1]], -10, 1)
		uassert.NoError(t, err)
	}
	ts := Build(gr.View(), scope, ppl, 4)
	uassert.Equal(t, 2, len(ts))
	for _, v := range [][2]string{{"a", "c"}, {"d", "e"}, {"f", "b"}} {
		uassert.NotEqual(t, TeamOf(ts, p[v[0]]), TeamOf(ts, p[v[1]]), v[0]+" keeps "+v[1]+" away")
	}
}

// A match glues at any score: both people asked for it. A weak match (20)
// sits together, and its two groups stay apart from the strong pair it would
// otherwise have been seated with.
func TestMatchGluesAtAnyScore(t *testing.T) {
	gr := newGraph(t)
	a, b, c := person("ma"), person("mb"), person("mc")
	set(t, gr, scope, a, b, 20, 20)
	set(t, gr, scope, a, c, 40, 40)
	_, err := gr.Propose(scope, a, b, 1)
	uassert.NoError(t, err)
	ts := Build(gr.View(), scope, []address{a, b, c}, 2)
	uassert.Equal(t, TeamOf(ts, a), TeamOf(ts, b), "the match sits together")
	uassert.Equal(t, 1, ts[TeamOf(ts, a)].Matched)
}

// A veto, in the scope or globally and either way, rules a team out even
// when the arithmetic would seat the two together.
func TestVetoes(t *testing.T) {
	gr := newGraph(t)
	a, b, c, d := person("va"), person("vb"), person("vc"), person("vd")
	set(t, gr, "", a, b, 90, 90)
	set(t, gr, scope, c, d, 80, 80)
	set(t, gr, "", a, c, 70, 70)
	_, err := gr.Set(scope, c, a, -10, 1) // c keeps a away in the scope
	uassert.NoError(t, err)
	_, err = gr.Set("", d, b, -10, 1) // d keeps b away globally
	uassert.NoError(t, err)
	for _, k := range []int{2, 3, 4} {
		ts := Build(gr.View(), scope, []address{a, b, c, d, a}, k)
		uassert.NotEqual(t, TeamOf(ts, a), TeamOf(ts, c), "scope veto, k "+strconv.Itoa(k))
		uassert.NotEqual(t, TeamOf(ts, b), TeamOf(ts, d), "global veto, k "+strconv.Itoa(k))
		n := 0
		for _, tm := range ts {
			n += len(tm.Members)
		}
		uassert.Equal(t, 4, n, "duplicates are ignored")
	}
}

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

// The onyx-1 live run's shape on a foreign Reader, in the orders the first
// cut failed in: A = 1 2 3, B = 4 5 at 90, a weak bridge 3-4 at 20, teams of
// 4, each community under its own label.
func TestAnyReaderKeepsTheStrongestPair(t *testing.T) {
	p := make([]address, 6)
	for i := 1; i <= 5; i++ {
		p[i] = person("live" + strconv.Itoa(i))
	}
	if p[5] < p[4] {
		p[4], p[5] = p[5], p[4]
	}
	for _, order := range [][]int{{1, 2, 3, 4, 5}, {5, 4, 3, 2, 1}, {4, 1, 5, 2, 3}} {
		r := newToy()
		r.pair(p[1], p[2], 90, 85)
		r.pair(p[1], p[3], 80, 75)
		r.pair(p[2], p[3], 70, 80)
		r.pair(p[4], p[5], 90, 90)
		r.pair(p[3], p[4], 20, 25)
		for _, i := range []int{1, 2, 3} {
			r.label[p[i]] = "a"
		}
		r.label[p[4]], r.label[p[5]] = "b", "b"
		var people []address
		for _, i := range order {
			people = append(people, p[i])
		}
		ts := Build(r, "", people, 4)
		uassert.Equal(t, 2, len(ts))
		uassert.Equal(t, TeamOf(ts, p[4]), TeamOf(ts, p[5]), "4 and 5 sit together")
		uassert.Equal(t, TeamOf(ts, p[1]), TeamOf(ts, p[3]), "1 and 3 sit together")
	}
}

// xorshift is a deterministic generator for the property test.
type xorshift uint64

func (x *xorshift) next(n int) int {
	*x ^= *x << 13
	*x ^= *x >> 7
	*x ^= *x << 17
	return int(uint64(*x) % uint64(n))
}

// TestNeverSplitAboveGlue: on random small graphs (ties in the scope and
// globally, some vetoes, no matches), no proposal separates a pair at Glue or
// more whose affinity is higher than every tie either of the two has inside
// their own team, unless one keeps the other away. Every person is seated
// once, no team is larger than k, and below Glue there is no such promise.
func TestNeverSplitAboveGlue(t *testing.T) {
	for seed := 1; seed <= 24; seed++ {
		rng := xorshift(uint64(seed) * 0x9E3779B97F4A7C15)
		n, k := 4+rng.next(6), 2+rng.next(3)
		gr := newGraph(t)
		ppl := make([]address, n)
		for i := range ppl {
			ppl[i] = person("p" + strconv.Itoa(seed) + "-" + strconv.Itoa(i))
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
		ts := Build(v, scope, ppl, k)
		seated := 0
		for _, tm := range ts {
			uassert.True(t, len(tm.Members) <= k, "seed "+strconv.Itoa(seed)+": a team over k")
			seated += len(tm.Members)
		}
		uassert.Equal(t, n, seated, "seed "+strconv.Itoa(seed)+": everybody seated once")
		best := func(a address) int {
			m := 0
			for _, x := range ts[TeamOf(ts, a)].Members {
				if x != a && aff(a, x) > m {
					m = aff(a, x)
				}
			}
			return m
		}
		for i, a := range ppl {
			for _, b := range ppl[i+1:] {
				m := aff(a, b)
				if m < Glue || TeamOf(ts, a) == TeamOf(ts, b) || away(a, b) {
					continue
				}
				if m > best(a) && m > best(b) {
					t.Errorf("seed %d, k %d: split a pair at %d whose best ties inside are %d and %d", seed, k, m, best(a), best(b))
				}
			}
		}
	}
}
