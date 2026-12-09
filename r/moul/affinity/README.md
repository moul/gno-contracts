# affinity realms: the whole chain

A web of affinity, not trust, that people grow progressively and any realm can build
on. Read [`p/moul/affinity/DESIGN.md`](../../../p/moul/affinity/DESIGN.md) for the
model, the Gale-Shapley analysis and the measurements; this page is the map.

| dir | module | what it shows |
|---|---|---|
| [`gen1`](./gen1) | `r/moul/affinity/gen1/v0` | the canonical graph: writes for the caller, owner lifecycle (Pause(heir), Freeze), the heir's powers (Migrate, SetHeirReader), a registered extension |
| [`gen2`](./gen2) | `r/moul/affinity/gen2/v0` | the richer successor: writes base edges THROUGH generation 1, adds tags and profiles, reads both joined; its own lifecycle for its rows |
| [`examples/reader`](./examples/reader) | `.../examples/reader/v0` | imports v1, holds nothing, renders "people you may like" |
| [`examples/scoped`](./examples/scoped) | `.../examples/scoped/v0` | its own `example:` graph FOLLOW-attached to v1, owning its scope; `Reparent` onto v1's heir |
| [`examples/snapshot`](./examples/snapshot) | `.../examples/snapshot/v0` | a contest in rounds on its own snapshotting graph |
| [`examples/iface`](./examples/iface) | `.../examples/iface/v0` | depends on the ABI only; team builder over any Reader |

Who imports what (each line: the package, then what it imports):

```
p/moul/lineage        imports p/nt/bptree, p/moul/cow
p/moul/affinity       imports nothing (the ABI)
p/moul/affinity/rich  imports p/moul/affinity (the optional ABI: tags, profiles)
p/moul/affinity/graph imports p/moul/affinity, p/moul/affinity/rich, p/moul/lineage
p/moul/affinity/page  imports p/moul/affinity (an address page from any Reader)
gen1                  imports graph, page
gen2                  imports gen1, graph, page, rich
examples/reader imports gen1, graph; scoped imports gen1, graph, page;
examples/snapshot imports graph; examples/iface the two ABI packages only
```

Every upgrade path has a test: Extend and generation 1 retiring under generation 2
(`gen2/filetests`), Paused + heir migrates while a stranger and the heir's own Set are
refused, Frozen with two independent children, Follow with the child owning its scope
(`gen1/filetests`), a follower reparenting onto the heir (`examples/scoped/filetests`).
Storage is pinned in `gen1/filetests/z_storage*_filetest.gno`.
