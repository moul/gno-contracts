package graph

import (
	"strings"
	"testing"
)

// The matching's two claims, checked over many random small graphs rather
// than argued: proposals cannot cycle, and when nobody can propose any more
// no blocking pair is left, except behind the bump cap.
//
// A blocking pair is defined here from the public reads alone, independently
// of match.go: two people with a positive mutual affinity, not matched to each
// other, each with a free slot or a weakest match the pair beats in the one
// order both ends share (score descending, then pair key ascending).

// rng is a xorshift64*: deterministic per seed, so a failure names its seed.
type rng struct{ s uint64 }

func (r *rng) intn(n int) int {
	r.s ^= r.s >> 12
	r.s ^= r.s << 25
	r.s ^= r.s >> 27
	return int((r.s * 2685821657736338717) >> 33 % uint64(n))
}

// rank is an edge's place in the shared total order, comparable as a pair.
type rank struct {
	score int
	pair  string
}

func (a rank) beats(b rank) bool { return stronger(a.score, a.pair, b.score, b.pair) }

func weakest(g *Graph, a address) (rank, bool) {
	ms := g.Matches("", a, 0)
	if len(ms) < MatchSlots {
		return rank{}, false
	}
	w := rank{ms[0].Score, pairKey(a, ms[0].Addr)}
	for _, m := range ms[1:] {
		if r := (rank{m.Score, pairKey(a, m.Addr)}); w.beats(r) {
			w = r
		}
	}
	return w, true
}

func matched(g *Graph, a, b address) bool {
	for _, m := range g.Matches("", a, 0) {
		if m.Addr == b {
			return true
		}
	}
	return false
}

func wants(g *Graph, a address, e rank) bool {
	w, full := weakest(g, a)
	return !full || e.beats(w)
}

func blockingPairs(g *Graph, people []address) [][2]address {
	var out [][2]address
	for i, a := range people {
		for _, b := range people[i+1:] {
			mu := g.Mutual("", a, b)
			if mu == 0 || matched(g, a, b) {
				continue
			}
			e := rank{mu, pairKey(a, b)}
			if wants(g, a, e) && wants(g, b, e) {
				out = append(out, [2]address{a, b})
			}
		}
	}
	return out
}

// potential is every matched edge's rank, strongest first, each counted once.
func potential(g *Graph, people []address) []rank {
	var out []rank
	for _, a := range people {
		for _, m := range g.Matches("", a, 0) {
			if a < m.Addr {
				out = append(out, rank{m.Score, pairKey(a, m.Addr)})
			}
		}
	}
	for i := 1; i < len(out); i++ { // insertion sort: no sort.Slice in gno
		for j := i; j > 0 && out[j].beats(out[j-1]); j-- {
			out[j], out[j-1] = out[j-1], out[j]
		}
	}
	return out
}

// lexGreater reports a > b in lexicographic order over the shared rank order,
// a longer list winning a common prefix.
func lexGreater(a, b []rank) bool {
	for i := 0; i < len(a) && i < len(b); i++ {
		if a[i] != b[i] {
			return a[i].beats(b[i])
		}
	}
	return len(a) > len(b)
}

// symmetric checks that every match is listed at both ends with one score.
func symmetric(t *testing.T, g *Graph, people []address, seed int) {
	for _, a := range people {
		ms := g.Matches("", a, 0)
		if len(ms) > MatchSlots {
			t.Fatalf("seed %d: %s holds %d matches", seed, a, len(ms))
		}
		for _, m := range ms {
			back := -1
			for _, r := range g.Matches("", m.Addr, 0) {
				if r.Addr == a {
					back = r.Score
				}
			}
			if back != m.Score || m.Score != g.Mutual("", a, m.Addr) {
				t.Fatalf("seed %d: match %s-%s is %d one way, %d back, mutual %d",
					seed, a, m.Addr, m.Score, back, g.Mutual("", a, m.Addr))
			}
		}
	}
}

// randomGraph declares a dense random graph over n people. Weights come from
// a small set so ties are common, and some are negative.
func randomGraph(t *testing.T, r *rng, n int) (*Graph, []address) {
	g := newRoot(t)
	people := make([]address, n)
	for i := range people {
		people[i] = who(i)
	}
	choices := []int{-30, 0, 20, 40, 40, 60, 60, 80, 100}
	for _, a := range people {
		for _, b := range people {
			if a == b {
				continue
			}
			if w := choices[r.intn(len(choices))]; w != 0 {
				set(t, g, "", a, b, w, 1)
			}
		}
	}
	return g, people
}

const (
	stableSeeds  = 8
	stablePeople = 12 // > MatchSlots+1, so lists fill and displacement happens
)

// Without the cap binding (every proposal one window later than the last),
// proposing blocking pairs in random order always ends, the matched multiset
// rising strictly at every step, with no blocking pair left.
func TestMatchingCannotCycle(t *testing.T) {
	for seed := 1; seed <= stableSeeds; seed++ {
		r := &rng{s: uint64(seed) * 0x9E3779B97F4A7C15}
		g, people := randomGraph(t, r, stablePeople)
		height := int64(1)
		prev := potential(g, people)
		steps := 0
		for {
			bp := blockingPairs(g, people)
			if len(bp) == 0 {
				break
			}
			p := bp[r.intn(len(bp))]
			from, to := p[0], p[1]
			if r.intn(2) == 0 {
				from, to = to, from
			}
			height += BumpWindow
			if _, err := g.Propose("", from, to, height); err != nil {
				t.Fatalf("seed %d step %d: blocking pair %s-%s refused: %s", seed, steps, from, to, err.Error())
			}
			next := potential(g, people)
			if !lexGreater(next, prev) {
				t.Fatalf("seed %d step %d: the matched multiset did not rise", seed, steps)
			}
			prev = next
			steps++
			if steps > 1000 {
				t.Fatalf("seed %d: still proposing after 1000 steps", seed)
			}
		}
		symmetric(t, g, people, seed)
		if steps == 0 {
			t.Fatalf("seed %d: no proposal at all, the test proves nothing", seed)
		}
	}
}

// Weights move, all inside one bump window: the market settles, a few edges
// change, it settles again. What is left blocking at the end is exactly what
// the cap protects, and Propose says so.
func TestMatchingStableUpToTheCap(t *testing.T) {
	capped := 0
	choices := []int{-30, 0, 20, 40, 60, 80, 100}
	for seed := 1; seed <= stableSeeds; seed++ {
		r := &rng{s: uint64(seed)*0x9E3779B97F4A7C15 + 1}
		g, people := randomGraph(t, r, stablePeople)
		refused := map[string]bool{}
		for round := 0; round < 4; round++ {
			if round > 0 {
				for i := 0; i < 12; i++ {
					a, b := people[r.intn(len(people))], people[r.intn(len(people))]
					if a != b {
						set(t, g, "", a, b, choices[r.intn(len(choices))], 1)
					}
				}
			}
			capped += settle(t, g, people, refused, seed)
		}
		symmetric(t, g, people, seed)
		for _, p := range blockingPairs(g, people) {
			if !refused[pairKey(p[0], p[1])] {
				t.Fatalf("seed %d: %s-%s blocks and was never refused", seed, p[0], p[1])
			}
		}
	}
	if capped == 0 {
		t.Fatal("the cap never bound: raise stablePeople or the seeds, this test proves nothing")
	}
}

// settle proposes open blocking pairs, weakest first (the most displacement an
// adversary can order), all at height 1, until none is left that the cap has
// not refused. It returns how many proposals the cap refused.
func settle(t *testing.T, g *Graph, people []address, refused map[string]bool, seed int) int {
	capped := 0
	for steps := 0; ; steps++ {
		var open [][2]address
		for _, p := range blockingPairs(g, people) {
			if !refused[pairKey(p[0], p[1])] {
				open = append(open, p)
			}
		}
		if len(open) == 0 {
			return capped
		}
		p := open[0]
		for _, q := range open[1:] {
			if (rank{g.Mutual("", p[0], p[1]), pairKey(p[0], p[1])}).beats(rank{g.Mutual("", q[0], q[1]), pairKey(q[0], q[1])}) {
				p = q
			}
		}
		if _, err := g.Propose("", p[0], p[1], 1); err != nil {
			if !strings.Contains(err.Error(), "is protected until block") {
				t.Fatalf("seed %d: blocking pair %s-%s refused for another reason: %s", seed, p[0], p[1], err.Error())
			}
			refused[pairKey(p[0], p[1])] = true
			capped++
		}
		if steps > 1000 {
			t.Fatalf("seed %d: still proposing after 1000 steps", seed)
		}
	}
}
