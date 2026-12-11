package graph

import (
	"math"
	"sort"
	"strconv"
	"testing"

	"gno.land/p/nt/testutils/v0"
)

// The quality harness (DESIGN.md, "Measured: suggestions and clusters"):
// deterministic synthetic graphs with a planted truth, the graph's own
// clustering and suggestions run over them, and the numbers compared.
//
//   - k communities of size members; each member picks deg partners inside
//     its CURRENT community (mutual ties, weights 40..100, written in the
//     last quarter half-life);
//   - drift percent of the members moved: they also keep deg/2+1 strong ties
//     (70..100) in a FORMER community, written four half-lives ago;
//   - bridges random mutual ties across communities;
//   - a sybil ring of sybils addresses, each tied at weight 100 to the next
//     ringDeg in the ring, and attack mutual ties between the ring and
//     random honest members (people who accepted a sybil).
//
// Truth is the current community; sybils are their own class.

type plantCfg struct {
	name      string
	k, size   int
	deg       int
	bridges   int
	drift     int // percent
	sybils    int
	ringDeg   int
	attack    int
	seed      uint64
	refreshes int
}

type ppair struct {
	a, b     address
	wab, wba int
	h        int64
}

type planted struct {
	honest []address
	sybil  []address
	truth  map[address]int // community; -1 for a sybil
	pairs  []ppair         // in write order: height ascending
	now    int64
}

func plant(c plantCfg) planted {
	r := &rng{s: c.seed*2654435761 + 1}
	p := planted{truth: map[address]int{}, now: 4 * HalfLife}
	name := func(prefix string, i int) address {
		return testutils.TestAddress(prefix + strconv.Itoa(int(c.seed)) + "-" + strconv.Itoa(i))
	}
	members := make([][]address, c.k)
	for i := 0; i < c.k*c.size; i++ {
		a := name("h", i)
		p.honest = append(p.honest, a)
		p.truth[a] = i % c.k
		members[i%c.k] = append(members[i%c.k], a)
	}
	seen := map[string]bool{}
	add := func(a, b address, lo, span int, h int64) {
		if a == b || seen[pairKey(a, b)] {
			return
		}
		seen[pairKey(a, b)] = true
		p.pairs = append(p.pairs, ppair{a, b, lo + r.intn(span), lo + r.intn(span), h})
	}
	recent := func() int64 { return p.now - int64(r.intn(HalfLife/4)) }
	old := func() int64 { return int64(1 + r.intn(HalfLife/10)) }
	for _, a := range p.honest {
		com := members[p.truth[a]]
		for j := 0; j < c.deg; j++ {
			add(a, com[r.intn(len(com))], 40, 61, recent())
		}
		if r.intn(100) < c.drift {
			former := members[(p.truth[a]+1+r.intn(c.k-1))%c.k]
			for j := 0; j < c.deg/2+1; j++ {
				add(a, former[r.intn(len(former))], 70, 31, old())
			}
		}
	}
	for j := 0; j < c.bridges; j++ {
		x, y := r.intn(c.k), r.intn(c.k)
		if x == y {
			y = (y + 1) % c.k
		}
		add(members[x][r.intn(c.size)], members[y][r.intn(c.size)], 40, 61, recent())
	}
	for i := 0; i < c.sybils; i++ {
		s := name("s", i)
		p.sybil = append(p.sybil, s)
		p.truth[s] = -1
	}
	for i := range p.sybil {
		for d := 1; d <= c.ringDeg; d++ {
			add(p.sybil[i], p.sybil[(i+d)%len(p.sybil)], 100, 1, recent())
		}
	}
	for j := 0; j < c.attack && len(p.sybil) > 0; j++ {
		add(p.sybil[r.intn(len(p.sybil))], p.honest[r.intn(len(p.honest))], 60, 1, recent())
	}
	sort.Stable(byHeight(p.pairs))
	return p
}

// gno's sort has no Slice: three small sort.Interface types.

type byHeight []ppair

func (s byHeight) Len() int           { return len(s) }
func (s byHeight) Swap(i, j int)      { s[i], s[j] = s[j], s[i] }
func (s byHeight) Less(i, j int) bool { return s[i].h < s[j].h }

type byTie []matchT

func (s byTie) Len() int      { return len(s) }
func (s byTie) Swap(i, j int) { s[i], s[j] = s[j], s[i] }
func (s byTie) Less(i, j int) bool {
	if s[i].score != s[j].score {
		return s[i].score > s[j].score
	}
	return s[i].addr < s[j].addr
}

type byAddr []address

func (s byAddr) Len() int           { return len(s) }
func (s byAddr) Swap(i, j int)      { s[i], s[j] = s[j], s[i] }
func (s byAddr) Less(i, j int) bool { return s[i] < s[j] }

func (p planted) everyone() []address { return append(append([]address{}, p.honest...), p.sybil...) }

// build writes the planted graph into a fresh graph, then refreshes every
// label c.refreshes times at p.now, the way people touching the graph would.
func build(t *testing.T, p planted, c plantCfg, o Options) *Graph {
	t.Helper()
	g, err := NewRoot("", o)
	must(t, err)
	for _, e := range p.pairs {
		set(t, g, "", e.a, e.b, e.wab, e.h)
		set(t, g, "", e.b, e.a, e.wba, e.h)
	}
	for i := 0; i < c.refreshes; i++ {
		for _, a := range p.everyone() {
			_, err := g.Refresh("", a, p.now)
			must(t, err)
		}
	}
	return g
}

// sim replays the same writes and touches in memory, with either the label
// propagation the graph ran until loop 2 or the modularity move it runs now,
// so the two compare on equal terms. TestQualitySimulatorIsTheChain checks
// that its modularity move lands on exactly the labels, strengths and totals
// the graph stores (and it did for label propagation before the switch).
type sim struct {
	w     map[address]map[address]edgeVal // w[a][b] is a's edge for b, rw and rh filled
	label map[address]address
	hl    int64
	mod   bool
	// For the modularity move, what an on-chain version would have to store
	// and keep current: each person's strength as of their last touch, the
	// total per label, and twice the scope's total weight.
	st    map[address]int64
	tot   map[address]int64
	m2    int64
	cands int // labels weighed besides the current one; 0 for all
}

func newSim(hl int64, mod bool, cands int) *sim {
	return &sim{w: map[address]map[address]edgeVal{}, label: map[address]address{}, hl: hl, mod: mod,
		st: map[address]int64{}, tot: map[address]int64{}, cands: cands}
}

// touch refreshes a's stored strength at now and the totals that hold it.
func (s *sim) touch(a address, now int64) {
	d := s.strength(a, now) - s.st[a]
	s.st[a] += d
	s.tot[s.lab(a)] += d
	s.m2 += d
}

func (s *sim) setLabel(a, best address) {
	old := s.lab(a)
	if best == a {
		best = ""
	}
	s.label[a] = best
	if nl := s.lab(a); nl != old {
		s.tot[old] -= s.st[a]
		s.tot[nl] += s.st[a]
	}
}

func (s *sim) set(a, b address, w int, h int64) {
	if s.w[a] == nil {
		s.w[a] = map[address]edgeVal{}
	}
	back, hasBack := s.w[b][a]
	s.w[a][b] = edgeVal{w: w, h: h, rw: back.w, rh: back.h, hasRW: hasBack}
	if hasBack {
		back.rw, back.rh, back.hasRW = w, h, true
		s.w[b][a] = back
	}
	s.relabel(a, h)
	s.relabel(b, h)
}

func (s *sim) lab(n address) address {
	if l := s.label[n]; l != "" {
		return l
	}
	return n
}

func (s *sim) ties(a address, now int64) []matchT {
	var out []matchT
	for b, e := range s.w[a] {
		if mu := e.mutualAt(now, s.hl); mu > 0 {
			out = append(out, matchT{b, mu})
		}
	}
	sort.Sort(byTie(out))
	return out
}

type matchT struct {
	addr  address
	score int
}

func (s *sim) relabel(a address, now int64) {
	ties := s.ties(a, now)
	if len(ties) > HopFanout {
		ties = ties[:HopFanout]
	}
	var best address
	if s.mod {
		s.setLabel(a, s.modularityMove(a, ties, now))
		return
	}
	if len(ties) > 0 {
		votes := map[address]int{}
		var labels []address
		for _, n := range ties {
			l := s.lab(n.addr)
			if _, ok := votes[l]; !ok {
				labels = append(labels, l)
			}
			votes[l] += n.score
		}
		mine := s.lab(a)
		if _, ok := votes[mine]; !ok {
			labels = append(labels, mine)
		}
		votes[mine] += 100
		best = labels[0]
		for _, l := range labels[1:] {
			if votes[l] > votes[best] || (votes[l] == votes[best] && l < best) {
				best = l
			}
		}
	}
	if best == a {
		best = ""
	}
	s.label[a] = best
}

// strength is a's total decayed mutual weight.
func (s *sim) strength(a address, now int64) int64 {
	var t int64
	for _, e := range s.w[a] {
		t += int64(e.mutualAt(now, s.hl))
	}
	return t
}

// modularityMove is one Louvain local move for a: among its current label
// and the labels its HopFanout strongest ties pull toward most (s.cands of
// them, or all), take the label L with the largest gain
// k(a,L) - k(a)*tot(L)/2m, where tot(L) is the stored strength of L's
// members other than a; a tie keeps the current label, then goes to the
// smallest address. The same arithmetic as graph.go's relabel, which keeps
// tot and m as l/ and m/ rows.
func (s *sim) modularityMove(a address, ties []matchT, now int64) address {
	cur := s.lab(a)
	// Only a's own strength is refreshed: refreshing a neighbour's would
	// rewrite its row and its label's total, up to HopFanout more writes.
	s.touch(a, now)
	if len(ties) == 0 {
		return a
	}
	ka := s.st[a]
	kaL := map[address]int64{}
	var labels []address
	for _, n := range ties {
		l := s.lab(n.addr)
		if _, ok := kaL[l]; !ok {
			labels = append(labels, l)
		}
		kaL[l] += int64(n.score)
	}
	if s.cands > 0 {
		sort.Sort(byPull{labels, kaL})
		if len(labels) > s.cands {
			labels = labels[:s.cands]
		}
	}
	sort.Sort(byAddr(labels))
	gain := func(l address) int64 {
		t := s.tot[l]
		if l == cur {
			t -= s.st[a]
		}
		return kaL[l] - share(ka, t, s.m2)
	}
	best, bg := cur, gain(cur)
	for _, l := range labels {
		if l == cur {
			continue
		}
		if g := gain(l); g > bg {
			best, bg = l, g
		}
	}
	return best
}

func runSim(p planted, c plantCfg, hl int64, mod bool, cands int) *sim {
	s := newSim(hl, mod, cands)
	for _, e := range p.pairs {
		s.set(e.a, e.b, e.wab, e.h)
		s.set(e.b, e.a, e.wba, e.h)
	}
	for i := 0; i < c.refreshes; i++ {
		for _, a := range p.everyone() {
			s.relabel(a, p.now)
		}
	}
	return s
}

// Metrics.

type scores struct {
	nmi, purity          float64
	clusters             int
	sybilMix             float64 // honest people sharing a label with a sybil
	p5, sybilLeak, reach float64
}

// clusterScores reads labels through label(a) for the planted people.
func clusterScores(p planted, label func(address) address) scores {
	var s scores
	n := float64(len(p.honest))
	byLabel := map[address]map[int]int{}
	byTruth := map[int]int{}
	var order []address
	for _, a := range p.honest {
		l := label(a)
		if byLabel[l] == nil {
			byLabel[l] = map[int]int{}
			order = append(order, l)
		}
		byLabel[l][p.truth[a]]++
		byTruth[p.truth[a]]++
	}
	s.clusters = len(byLabel)
	hit, mi, hl, ht := 0, 0.0, 0.0, 0.0
	for _, l := range order {
		size, best := 0, 0
		for _, c := range byLabel[l] {
			size += c
			if c > best {
				best = c
			}
		}
		hit += best
		pl := float64(size) / n
		hl -= pl * math.Log(pl)
		for tr, c := range byLabel[l] {
			pj := float64(c) / n
			mi += pj * math.Log(pj/(pl*float64(byTruth[tr])/n))
		}
	}
	for _, c := range byTruth {
		pt := float64(c) / n
		ht -= pt * math.Log(pt)
	}
	s.purity = float64(hit) / n
	if hl+ht > 0 {
		s.nmi = 2 * mi / (hl + ht)
	}
	sybilLabels := map[address]bool{}
	for _, a := range p.sybil {
		sybilLabels[label(a)] = true
	}
	mixed := 0
	for _, a := range p.honest {
		if sybilLabels[label(a)] {
			mixed++
		}
	}
	s.sybilMix = float64(mixed) / n
	return s
}

// suggestScores is precision at 5 over honest people (a suggestion in their
// current community is a hit), how many of their suggestions are sybils,
// and how many of the ring's suggestions are honest people.
func suggestScores(p planted, g *Graph, mode int, s *scores) {
	v := g.read()
	hits, got, syb := 0, 0, 0
	for _, a := range p.honest {
		for _, sg := range v.suggest("", a, 5, p.now, mode) {
			got++
			switch p.truth[sg.Addr] {
			case p.truth[a]:
				hits++
			case -1:
				syb++
			}
		}
	}
	if got > 0 {
		s.p5 = float64(hits) / float64(got)
		s.sybilLeak = float64(syb) / float64(got)
	}
	reached := map[address]bool{}
	for _, a := range p.sybil {
		for _, sg := range v.suggest("", a, 5, p.now, mode) {
			if p.truth[sg.Addr] != -1 {
				reached[sg.Addr] = true
			}
		}
	}
	s.reach = float64(len(reached)) / float64(len(p.honest))
}

func pct(f float64) string { return strconv.Itoa(int(f*100+0.5)) + "%" }
func dec(f float64) string { return strconv.Itoa(int(f*100+0.5)) }

var qualityCfgs = []plantCfg{
	{name: "static", k: 4, size: 10, deg: 4, bridges: 6, drift: 0, sybils: 10, ringDeg: 4, attack: 3, refreshes: 3},
	{name: "drift", k: 4, size: 10, deg: 4, bridges: 6, drift: 40, sybils: 10, ringDeg: 4, attack: 3, refreshes: 3},
}

// The simulator is the chain: replaying the same writes and touches, its
// modularity move stores exactly the labels and totals the graph stores, with
// and without decay. So the label propagation numbers below, which only the
// simulator computes since the switch, compare on equal terms; before the
// switch, the same test held between the chain's label propagation and the
// simulator's.
func TestQualitySimulatorIsTheChain(t *testing.T) {
	c := qualityCfgs[1]
	c.seed = 1
	p := plant(c)
	for _, hl := range []int64{-1, 0} {
		g := build(t, p, c, Options{HalfLife: hl})
		s := runSim(p, c, g.hl, true, ModCandidates)
		for _, a := range p.everyone() {
			if got, want := g.Cluster("", a), s.lab(a); got != want {
				t.Fatalf("half-life %d: %s is %s on chain, %s in the simulator", g.hl, a, got, want)
			}
			if got := g.read().person("", a).st; got != s.st[a] {
				t.Fatalf("half-life %d: %s has strength %d on chain, %d in the simulator", g.hl, a, got, s.st[a])
			}
		}
		tots, m2 := storedTotals(g, "")
		if m2 != s.m2 {
			t.Fatalf("half-life %d: scope total %d on chain, %d in the simulator", g.hl, m2, s.m2)
		}
		for l, n := range s.tot {
			if tots[l] != n {
				t.Fatalf("half-life %d: cluster %s total %d on chain, %d in the simulator", g.hl, l, tots[l], n)
			}
		}
		for l, n := range tots {
			if s.tot[l] != n {
				t.Fatalf("half-life %d: cluster %s total %d on chain, %d in the simulator", g.hl, l, n, s.tot[l])
			}
		}
		checkTotals(t, g, "", "planted graph")
	}
}

// qualitySeeds is how many planted graphs TestQuality averages over. One
// keeps `make test` for this package about a minute shorter; the table
// DESIGN.md quotes averages three: set it to 3, then
//
//	make test PKG=affinity/graph ARGS='-v -run TestQuality$'
//
// gno test has neither -short (testing.Short is always true) nor build tags,
// so a constant is the one switch there is.
const qualitySeeds = 1

// TestQuality prints the comparison DESIGN.md quotes (gno test -v) and pins
// the conclusions it draws from it.
func TestQuality(t *testing.T) {
	sums := map[string]*scores{}
	var order []string
	acc := func(k string, s scores) {
		if sums[k] == nil {
			sums[k] = &scores{}
			order = append(order, k)
		}
		a := sums[k]
		a.nmi += s.nmi
		a.purity += s.purity
		a.clusters += s.clusters
		a.sybilMix += s.sybilMix
		a.p5 += s.p5
		a.sybilLeak += s.sybilLeak
		a.reach += s.reach
	}
	seeds := []uint64{1, 2, 3}[:qualitySeeds]
	for _, c := range qualityCfgs {
		for _, seed := range seeds {
			c.seed = seed
			p := plant(c)
			for _, hl := range []int64{-1, 0} {
				tag := c.name + " decay=" + strconv.FormatBool(hl == 0)
				g := build(t, p, c, Options{HalfLife: hl})
				mod := clusterScores(p, func(a address) address { return g.Cluster("", a) })
				suggestScores(p, g, rankPlain, &mod)
				acc(tag+", modularity (chain), plain ranking", mod)
				share := mod
				suggestScores(p, g, rankShare, &share)
				acc(tag+", modularity (chain), shared ranking", share)
				all := runSim(p, c, g.hl, true, 0)
				acc(tag+", modularity weighing every label (sim)", clusterScores(p, all.lab))
				lpa := runSim(p, c, g.hl, false, 0)
				acc(tag+", label propagation (sim)", clusterScores(p, lpa.lab))
			}
		}
	}
	n := float64(len(seeds))
	t.Log("| graph, clustering, ranking | NMI | purity | clusters | honest in a sybil cluster | P@5 | sybils in honest top 5 | honest people the ring is shown |")
	for _, k := range order {
		s := sums[k]
		line := "| " + k + " | " + dec(s.nmi/n) + " | " + pct(s.purity/n) + " | " +
			strconv.Itoa(s.clusters/len(seeds)) + " | " + pct(s.sybilMix/n) + " | "
		if s.p5 == 0 && s.reach == 0 {
			line += "suggestions read no label | | |"
		} else {
			line += pct(s.p5/n) + " | " + pct(s.sybilLeak/n) + " | " + pct(s.reach/n) + " |"
		}
		t.Log(line)
	}

	// The conclusions DESIGN.md draws, pinned.
	get := func(k string) scores {
		s := *sums[k]
		s.nmi, s.p5, s.sybilMix = s.nmi/n, s.p5/n, s.sybilMix/n
		return s
	}
	chain := get("drift decay=true, modularity (chain), plain ranking")
	lpa := get("drift decay=true, label propagation (sim)")
	stale := get("drift decay=false, modularity (chain), plain ranking")
	if chain.nmi < 0.85 || chain.nmi < lpa.nmi+0.3 {
		t.Errorf("modularity with decay should recover drifted communities: NMI %v, label propagation %v", chain.nmi, lpa.nmi)
	}
	if chain.p5 < stale.p5+0.2 {
		t.Errorf("decay should lift precision at 5 under drift: %v with, %v without", chain.p5, stale.p5)
	}
	for _, k := range order {
		if sums[k].sybilMix > 0 {
			t.Errorf("%s: an honest person shares a label with the sybil ring", k)
		}
	}
}
