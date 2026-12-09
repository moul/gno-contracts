# affinity/graph

The affinity graph, implementing `p/moul/affinity`'s `Reader` on a `p/moul/lineage`
map: progressive discovery (two mutual hops), clusters (label propagation on touch)
and an incremental matching that improves on Gale-Shapley for a one-sided,
many-to-many, moving market.

```go
g, _ := graph.NewRoot("", graph.Options{})               // a root graph, on a B+ tree
g.Set("", caller, to, 80, height)                        // always for the verified caller
g.Propose("", caller, to, height)                        // k=8 slots, displaces the weakest

mine, _ := graph.NewChild("example:", v1.Reader().(graph.View), graph.Options{}) // build on somebody's
```

A realm owns its `*Graph`, keeps it unexported and hands out `View` (read-only, a
value type). A child owns the scopes under its prefix (the parent's rows there are
hidden) and reads the rest live; `Options{Successor: true}` is for an heir of a paused
or frozen parent. `Options{Snapshots: true}` puts the graph on a copy-on-write tree so
`Snapshot`/`Pin` work, at 4.4x the storage per row. `Rich`/`Enrich` join a base graph
with a successor's extension map (tags per edge, a profile per person) using
`lineage.Join`.

Three row kinds: `o/` (edge, carrying the other side's weight), `i/` (the same edge by
target), `u/` (one per person: out-degree, cluster label, matches, bump counter).

Bounds: `MaxOut = 64` edges per person per scope, `MaxList = 64`, `HopFanout = 16`,
`MaxSuggest = 20`, `MatchSlots = 8`, `MaxBumps = 4` per `BumpWindow = 1000` blocks;
extension format `MaxTags = 5`, `MaxTagLen = 16`, `MaxInterests = 8`, `MaxBio = 280`.
Why each, and what it costs: [DESIGN.md](../DESIGN.md). Live demo: the realms under
`r/moul/affinity`.
