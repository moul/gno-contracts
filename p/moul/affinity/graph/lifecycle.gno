package graph

import (
	"errors"
	"strings"

	"gno.land/p/moul/lineage/v0"
)

// The lifecycle is the lineage map's, passed through so the owning realm
// never needs the *Map itself. See the lineage package for the rules.

func (g *Graph) State() lineage.State { return g.kv.State() }
func (g *Graph) Heir() string         { return g.kv.Heir() }
func (g *Graph) HeirActed() bool      { return g.kv.HeirActed() }
func (g *Graph) Mode() lineage.Mode   { return g.kv.Mode() }
func (g *Graph) Depth() int           { return g.kv.Depth() }
func (g *Graph) LocalSize() int       { return g.kv.LocalSize() }
func (g *Graph) Snapshots() int       { return g.kv.Snapshots() }
func (g *Graph) CanSnapshot() bool    { return g.kv.CanSnapshot() }

func (g *Graph) Pause(heir string) error { return g.kv.Pause(heir) }
func (g *Graph) Resume() error           { return g.kv.Resume() }
func (g *Graph) Freeze() error           { return g.kv.Freeze() }

// Free deletes one row on behalf of the heir. caller is the realm path the
// owning realm read off its crossing frame. It is a raw row power: freeing
// an o/ row leaves its i/ twin and the other side's copy of the weight, so an
// heir frees only rows it has already superseded with its own.
func (g *Graph) Free(caller, key string) error { return g.kv.Free(caller, key) }

// Migrate hands the heir up to n rows and deletes them here.
func (g *Graph) Migrate(caller string, n int) ([]lineage.Entry, error) {
	return g.kv.Migrate(caller, n)
}

// Absorb stores rows migrated from a paused parent, keeping this graph's own.
//
// Refused on a child that owns its scopes (built without Options.Heir):
// the parent's rows under its prefix would land beside the child's own
// derived rows, which were computed without them.
func (g *Graph) Absorb(entries []lineage.Entry) (int, error) {
	if g.owns {
		return 0, errors.New("graph: this child owns its scopes and hides its parent's rows there; an heir that absorbs is built with Options.Heir")
	}
	// Rows outside the prefix are left behind: this graph could never write
	// or remove them, so their deposit would be stuck here for good.
	kept := make([]lineage.Entry, 0, len(entries))
	for _, e := range entries {
		if s, ok := scopeOf(e.Key); ok && strings.HasPrefix(s, g.prefix) {
			kept = append(kept, e)
		}
	}
	return g.kv.Absorb(kept)
}

// Snapshot pins the graph and returns the pin's id. Needs Options.Snapshots.
func (g *Graph) Snapshot() (int, error) { return g.kv.Snapshot() }

// DropSnapshot releases a pin.
func (g *Graph) DropSnapshot(id int) error { return g.kv.DropSnapshot(id) }

// SnapshotView reads a pin as a graph. A child built over it attaches as
// Pinned.
func (g *Graph) SnapshotView(id int) (View, error) {
	r, err := g.kv.SnapshotReader(id)
	if err != nil {
		return View{}, err
	}
	return View{kv: r, pinned: true, prefix: g.prefix}, nil
}

// Pin is a caller-held snapshot, as a graph. Needs Options.Snapshots.
func (g *Graph) Pin() (View, error) {
	r, err := g.kv.Pin()
	if err != nil {
		return View{}, err
	}
	return View{kv: r, pinned: true, prefix: g.prefix}, nil
}
