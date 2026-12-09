# affinity realms: the whole chain

A web of affinity, not trust, that people grow progressively and any realm can build
on. Read [`p/moul/affinity/DESIGN.md`](../../../p/moul/affinity/DESIGN.md) for the
model, the Gale-Shapley analysis and the measurements; this page is the map.

| dir | module | what it shows |
|---|---|---|
| [`gen1`](./gen1) | `r/moul/affinity/v1` | the canonical graph: writes for the caller, owner lifecycle (Pause(heir), Freeze), heir powers (Free, Migrate), a registered extension |
| [`gen2`](./gen2) | `r/moul/affinity/v2` | the richer successor: writes base edges THROUGH v1, adds tags and profiles, reads both joined |
| [`examples/reader`](./examples/reader) | `.../examples/reader/v0` | imports v1, holds nothing, renders "people you may like" |
| [`examples/scoped`](./examples/scoped) | `.../examples/scoped/v0` | its own `example:` graph FOLLOW-attached to v1, owning its scope |
| [`examples/snapshot`](./examples/snapshot) | `.../examples/snapshot/v0` | a contest in rounds on its own snapshotting graph |
| [`examples/iface`](./examples/iface) | `.../examples/iface/v0` | depends on the ABI only; team builder over any Reader |

Who imports what:

```
p/moul/affinity (ABI) <- p/moul/affinity/graph <- p/moul/lineage <- p/nt/bptree, p/moul/cow
r/.../v1  <- graph
r/.../v2  <- v1, graph
examples/reader, scoped <- v1     examples/snapshot <- graph     examples/iface <- ABI only
```

Every upgrade path has a test: Extend (`gen2/filetests`), Paused + heir frees and
migrates while a stranger and the heir's own Set are refused, Frozen with two
independent children, Follow with the child owning its scope (`gen1/filetests`).
Storage is pinned in `gen1/filetests/z_storage*_filetest.gno`.
