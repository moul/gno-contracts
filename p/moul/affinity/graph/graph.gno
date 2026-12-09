// Package graph is the affinity graph: the implementation of the affinity
// package's Reader, on a lineage map, with progressive discovery, clusters
// and an incremental matching.
//
// A realm owns one *Graph, keeps it unexported, writes to it on behalf of the
// caller it verified, and hands everyone else a [View]:
//
//	var g, _ = graph.NewRoot("", graph.Options{})        // a canonical graph
//	g.Set("", caller, to, 50, runtime.ChainHeight())      // for the verified caller
//	func Reader() affinity.Reader { return g.View() }
//
// Any realm can run its own graph attached to somebody else's:
//
//	var mine, _ = graph.NewChild("myapp:", v1.Reader().(graph.View), graph.Options{})
//
// It reads every scope outside its prefix live through the parent, owns the
// scopes under its prefix outright (the parent's rows there are hidden), and
// has no power over the parent.
//
// What each part does and what it costs is in DESIGN.md, beside the affinity
// package. Live demo: the affinity realms under r/moul/affinity, and the
// example realms beside them.
package graph

import (
	"errors"
	"strconv"
	"strings"

	"gno.land/p/moul/affinity/v0"
	"gno.land/p/moul/lineage/v0"
)

const (
	// MaxOut is how many edges one person may declare per scope. It bounds
	// every per-person walk below, and therefore every read and write.
	MaxOut = 64
	// HopFanout is how many of the strongest mutual ties Suggest expands at
	// each of its two hops, and how many ties vote in a relabel.
	HopFanout = 16
	// MaxSuggest caps a Suggest answer.
	MaxSuggest = 20
	// MaxList caps Out and In.
	MaxList = 64
	// MatchSlots is k, the size of a match list.
	MatchSlots = 8
	// MaxBumps is how many times one person can lose a match to somebody
	// else's better proposal inside BumpWindow blocks.
	MaxBumps = 4
	// BumpWindow is the bump counter's window, in blocks.
	BumpWindow = 1000
)

// Options choose how a graph is built, once, at construction.
type Options struct {
	// Snapshots puts the graph on a copy-on-write tree so Snapshot and Pin
	// work, at about 4.4x the storage per row. Leave it off unless this
	// graph's owner actually takes snapshots: the canonical graph does not.
	Snapshots bool
	// Successor makes a child read its parent's rows in its own scopes too,
	// instead of owning them outright. It is for an heir taking over a
	// parent that can no longer write those scopes (paused or frozen): with
	// a live parent writing them, the child's matches, labels and counts
	// would go stale under the parent's writes.
	Successor bool
}

// Graph is a writable affinity graph. Use [NewRoot] or [NewChild].
type Graph struct {
	kv     *lineage.Map
	prefix string
}

// NewRoot makes a graph that may write only scopes starting with prefix
// ("" for any scope).
func NewRoot(prefix string, o Options) (*Graph, error) {
	if err := affinity.ValidateScope(prefix); err != nil {
		return nil, err
	}
	kv, err := lineage.NewWith(nil, lineage.Root, lineage.Options{Snapshots: o.Snapshots})
	if err != nil {
		return nil, err
	}
	return &Graph{kv: kv, prefix: prefix}, nil
}

// NewChild makes a graph over parent that may write only scopes starting
// with prefix. A parent obtained from SnapshotView or Pin attaches as Pinned,
// any other as Follow.
//
// Unless o.Successor is set, the child's own scopes are its alone: the
// parent's rows under prefix are hidden, so prefix cannot be "" (it would
// hide the whole parent).
func NewChild(prefix string, parent View, o Options) (*Graph, error) {
	if err := affinity.ValidateScope(prefix); err != nil {
		return nil, err
	}
	if parent.kv == nil {
		return nil, errors.New("graph: a child needs a parent View; use NewRoot for a root")
	}
	src := parent.kv
	if !o.Successor {
		if prefix == "" {
			return nil, errors.New("graph: a child owns the scopes under its prefix, and \"\" would hide its whole parent; pass a prefix, or Options.Successor for an heir")
		}
		src = masked{r: src, prefix: prefix}
	}
	mode := lineage.Follow
	if parent.pinned {
		mode = lineage.Pinned
	}
	kv, err := lineage.NewWith(src, mode, lineage.Options{Snapshots: o.Snapshots})
	if err != nil {
		return nil, err
	}
	return &Graph{kv: kv, prefix: prefix}, nil
}

// View is the read-only, live handle to give other realms.
func (g *Graph) View() View { return View{kv: g.kv.View()} }

func (g *Graph) read() View { return View{kv: g.kv} }

// Prefix is the scope prefix this graph may write.
func (g *Graph) Prefix() string { return g.prefix }

// Reads, for the owning realm's convenience. Same answers as View.

func (g *Graph) Edge(scope string, from, to address) (affinity.Edge, bool) {
	return g.read().Edge(scope, from, to)
}
func (g *Graph) Out(scope string, from address, limit int) []affinity.Edge {
	return g.read().Out(scope, from, limit)
}
func (g *Graph) In(scope string, to address, limit int) []affinity.Edge {
	return g.read().In(scope, to, limit)
}
func (g *Graph) Mutual(scope string, a, b address) int { return g.read().Mutual(scope, a, b) }
func (g *Graph) Mutuals(scope string, a address) []affinity.Match {
	return g.read().Mutuals(scope, a)
}
func (g *Graph) Suggest(scope string, a address, n int) []affinity.Suggestion {
	return g.read().Suggest(scope, a, n)
}
func (g *Graph) Cluster(scope string, a address) address { return g.read().Cluster(scope, a) }
func (g *Graph) Matches(scope string, a address) []affinity.Match {
	return g.read().Matches(scope, a)
}

func (g *Graph) checkScope(scope string) error {
	if err := affinity.ValidateScope(scope); err != nil {
		return err
	}
	if !strings.HasPrefix(scope, g.prefix) {
		return errors.New("graph: this graph writes only scopes starting with " +
			strconv.Quote(g.prefix) + ", not " + strconv.Quote(scope))
	}
	return nil
}

func checkPair(from, to address) error {
	if !from.IsValid() || !to.IsValid() {
		return errors.New("graph: invalid address")
	}
	if from == to {
		return errors.New("graph: an affinity for yourself is not an edge")
	}
	return nil
}

// Set records from's affinity for to in scope, at block height. Weight 0
// removes the edge (a tombstone when a parent layer holds it). The caller is
// responsible for from being the verified caller: this package cannot see
// who is asking.
//
// One Set writes at most five rows: the edge in both indexes, the other
// side's edge (its copy of this weight), and both people's rows. It reads
// two edges and two person rows, and for each of the two relabels scans one
// person's edges (at most MaxOut) and reads HopFanout labels.
func (g *Graph) Set(scope string, from, to address, weight int, height int64) error {
	if err := g.checkScope(scope); err != nil {
		return err
	}
	if err := checkPair(from, to); err != nil {
		return err
	}
	if err := affinity.ValidateWeight(weight); err != nil {
		return err
	}
	v := g.read()
	t := g.begin(scope)
	_, existed := v.edge(scope, from, to)
	back, hasBack := v.edge(scope, to, from)
	pf := t.get(from)
	ek, ik := edgeKey(scope, from, to), inKey(scope, to, from)
	if weight == 0 {
		if _, err := g.kv.Delete(ek); err != nil {
			return err
		}
		if _, err := g.kv.Delete(ik); err != nil {
			return err
		}
		if existed && pf.deg > 0 {
			pf.deg--
		}
	} else {
		if !existed {
			if pf.deg >= MaxOut {
				return errors.New("graph: " + strconv.Itoa(MaxOut) +
					" edges already declared in this scope; remove one first")
			}
			pf.deg++
		}
		e := edgeVal{w: weight, h: height, rw: back.w, hasRW: hasBack}
		if err := g.kv.Set(ek, encodeEdge(e)); err != nil {
			return err
		}
		if err := g.kv.Set(ik, encodeEdge(edgeVal{w: weight, h: height})); err != nil {
			return err
		}
	}
	t.put(from, pf)
	if hasBack && (back.hasRW != (weight != 0) || back.rw != weight) {
		back.rw, back.hasRW = weight, weight != 0
		if err := g.kv.Set(edgeKey(scope, to, from), encodeEdge(back)); err != nil {
			return err
		}
	}
	mu := 0
	if hasBack {
		mu = affinity.MutualOf(weight, back.w)
	}
	t.rescore(from, to, mu)
	t.relabel(from)
	t.relabel(to)
	return t.save()
}

// Remove is Set with weight 0.
func (g *Graph) Remove(scope string, from, to address, height int64) error {
	return g.Set(scope, from, to, 0, height)
}

// Refresh recomputes a's cluster label from its neighbours' current labels.
// Labels move only when touched, so this is how somebody whose friends
// regrouped catches up without writing an edge.
func (g *Graph) Refresh(scope string, a address) error {
	if err := g.checkScope(scope); err != nil {
		return err
	}
	t := g.begin(scope)
	t.relabel(a)
	return t.save()
}

// tx batches the person rows one write touches, so a person who appears
// twice (an endpoint who is also a displaced match) is read and saved once.
type tx struct {
	g     *Graph
	scope string
	cache map[address]person
	order []address // first-touch order: saving walks it, never the map
	dirty map[address]bool
}

func (g *Graph) begin(scope string) *tx {
	return &tx{g: g, scope: scope, cache: map[address]person{}, dirty: map[address]bool{}}
}

func (t *tx) get(a address) person {
	if p, ok := t.cache[a]; ok {
		return p
	}
	p := t.g.read().person(t.scope, a)
	t.cache[a] = p
	t.order = append(t.order, a)
	return p
}

func (t *tx) put(a address, p person) {
	t.cache[a] = p
	t.dirty[a] = true
}

func (t *tx) save() error {
	for _, a := range t.order {
		if !t.dirty[a] {
			continue
		}
		p := t.cache[a]
		k := personKey(t.scope, a)
		if p.empty() {
			if _, err := t.g.kv.Delete(k); err != nil {
				return err
			}
			continue
		}
		sortMatches(p.list)
		if err := t.g.kv.Set(k, encodePerson(p)); err != nil {
			return err
		}
	}
	return nil
}

// relabel is one step of weighted label propagation for a: each of a's
// HopFanout strongest mutual ties votes for its own label with the weight of
// the tie, a's current label gets one extra vote so a tie does not flip it,
// the strongest label wins, and a tie between labels goes to the smallest
// address. With no mutual tie at all, a is its own cluster.
func (t *tx) relabel(a address) {
	v := t.g.read()
	ties := v.Mutuals(t.scope, a)
	if len(ties) > HopFanout {
		ties = ties[:HopFanout]
	}
	votes := map[address]int{}
	var labels []address
	for _, n := range ties {
		l := t.labelOf(n.Addr)
		if _, seen := votes[l]; !seen {
			labels = append(labels, l)
		}
		votes[l] += n.Score
	}
	p := t.get(a)
	var best address
	if len(labels) > 0 {
		mine := a
		if p.label != "" {
			mine = p.label
		}
		if _, seen := votes[mine]; !seen {
			labels = append(labels, mine)
		}
		votes[mine]++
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
	if best != p.label {
		p.label = best
		t.put(a, p)
	}
}

// labelOf is n's label as this transaction sees it: a pending relabel in the
// same call wins over the stored row.
func (t *tx) labelOf(n address) address {
	var l address
	if p, ok := t.cache[n]; ok {
		l = p.label
	} else if raw, ok := t.g.kv.Get(personKey(t.scope, n)); ok {
		l = labelOf(raw)
	}
	if l == "" {
		return n
	}
	return l
}
