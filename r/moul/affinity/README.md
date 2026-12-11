# affinity realms: the whole chain, and how to build on it

A web of affinity, not trust, that people grow progressively and any realm can build
on: read it, run a copy of it in your own scope, propose improvements in your scope,
or succeed it. The model, the Gale-Shapley analysis, the threat model of private
affinity and every measurement are in
[`p/moul/affinity/DESIGN.md`](../../../p/moul/affinity/DESIGN.md). This page is the map
and the copy-paste.

| dir | module | what it shows |
|---|---|---|
| [`gen1`](./gen1) | `r/moul/affinity/gen1/v0` | the canonical graph: writes for the caller, private commitments, owner lifecycle (Pause(heir), Freeze), the heir's powers (Migrate, SetHeirReader), a registered extension |
| [`gen2`](./gen2) | `r/moul/affinity/gen2/v0` | the richer successor: writes base edges THROUGH generation 1, adds tags and profiles, reads both joined; its own lifecycle for its rows |
| [`examples/reader`](./examples/reader) | `.../examples/reader/v0` | imports gen1, holds nothing, renders "people you may like" |
| [`examples/scoped`](./examples/scoped) | `.../examples/scoped/v0` | its own `example:` graph FOLLOW-attached to gen1, owning its scope; `Reparent` onto gen1's heir |
| [`examples/teams`](./examples/teams) | `.../examples/teams/v0` | a hackathon team builder in `hackathon:`: teams of 4 with `p/moul/affinity/teams` (matches and ties of 50 or more stay together, scope first, else global) |
| [`examples/events`](./examples/events) | `.../examples/events/v0` | an event matchmaker: intros among attendees only, ratings in `event:<id>:` |
| [`examples/snapshot`](./examples/snapshot) | `.../examples/snapshot/v0` | a contest in rounds on its own snapshotting graph |
| [`examples/iface`](./examples/iface) | `.../examples/iface/v0` | depends on the ABI and the teams library only; team builder over any Reader |

## Who imports what

```
p/moul/lineage        <- p/nt/bptree, p/moul/cow      smart map: layers, lifecycle, heirs
p/moul/affinity       <- nothing                      the ABI: Edge, Reader, MutualOf
p/moul/affinity/rich  <- affinity                     the optional ABI: tags, profiles
p/moul/affinity/graph <- affinity, rich, lineage      the implementation
p/moul/affinity/page  <- affinity                     an address page over any Reader
p/moul/affinity/teams <- affinity                     the team builder (rule C) over any Reader

r/.../gen1            <- graph, page
r/.../gen2            <- gen1, graph, page, rich
r/.../examples/reader <- gen1, graph
r/.../examples/scoped <- gen1, graph, page
r/.../examples/teams  <- gen1, graph, teams
r/.../examples/events <- gen1, graph, affinity
r/.../examples/snapshot <- graph
r/.../examples/iface  <- affinity, rich, teams        no graph, no realm, on purpose
```

A consumer that only reads depends on `p/moul/affinity` and takes any `affinity.Reader`,
so swapping the implementation never touches it. A realm that writes runs a
`graph.Graph` of its own.

## The three upgrade paths

| path | parent | what the child can do to it | data moves | tested in |
|---|---|---|---|---|
| **Extend** | gen1 live, keeps receiving writes | nothing: gen1 accepts base writes from the ONE realm its owner registered, attributed to the signer | never | `gen2/filetests/z_extend_filetest.gno` |
| **Paused + heir** | gen1 paused, names an heir | Migrate rows in bounded batches, register its own reader once (`SetHeirReader`); followers then `Reparent` onto it | row by row | `gen1/filetests/z_heir*.gno`, `examples/scoped/filetests/z_reparent_filetest.gno` |
| **Frozen + many heirs** | gen1 frozen forever | nothing | never: any number of children read it | `gen1/filetests/z_frozen*.gno` |

A paused gen1 refuses every write, its five private-affinity calls included, so its
commitments wait for the heir: **an heir of gen1 must expose `Commit`, `Withdraw`,
`Sweep`, `Reveal` and `SetPublicKey`**. Its graph answers all five from the moment it
exists, while the rows still sit in gen1 and after they migrate, and a later `Migrate`
never brings back a commitment the heir already withdrew, swept or consumed
(`graph.TestHeirAnswersEveryPrivateCall`). The skeleton, public (gen1 keeps a reference
to its graph):

```go
var g = mustHeir()

func mustHeir() *graph.Graph {
	gr, err := graph.NewChild("", gen1.Reader(), graph.Options{Heir: true})
	if err != nil {
		panic(err.Error())
	}
	return gr
}

// Once, after gen1.Pause names this realm: followers can move from then on.
func Register(cur realm) { gen1.SetHeirReader(cross(cur), g.View()) }

// Anybody, until gen1 is empty: one bounded batch per call.
func Migrate(cur realm) {
	if _, err := g.Absorb(gen1.Migrate(cross(cur), lineage.MaxMigrate)); err != nil {
		panic(err.Error())
	}
}

// The five, as in gen1/private.gno, from cur.Previous().Address():
// SetPublicKey, Commit, Withdraw, Sweep, Reveal (and Set, Propose, Unmatch,
// Refresh, and SetHeirReader/HeirReader for the next heir).
```

## Copy-paste: a new realm

**Read only**, any implementation:

```go
import (
	abi "gno.land/p/moul/affinity/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

func Render(path string) string {
	var r abi.Reader = gen1.Reader()
	out := ""
	for _, s := range r.Suggest("", address(path), 5) { // people they may like
		out += "- " + s.Addr.String() + "\n"
	}
	return out
}
```

**Your own scope**, reading everything else live (what teams and events do):

```go
import (
	"chain/runtime"

	"gno.land/p/moul/affinity/graph/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

const Scope = "myapp:" // a prefix ends with ':'

var g = mustGraph()

func mustGraph() *graph.Graph {
	// Options.HalfLife: how fast ties fade in your scope, in blocks (0 = the parent's).
	gr, err := graph.NewChild(Scope, gen1.Reader(), graph.Options{HalfLife: 201600})
	if err != nil {
		panic(err.Error())
	}
	return gr
}

func Set(cur realm, to address, weight int) {
	from := cur.Previous().Address() // always the verified caller
	if _, err := g.Set(Scope, from, to, weight, runtime.ChainHeight()); err != nil {
		panic(err.Error())
	}
}

func Reader() graph.View { return g.View() } // an affinity.Reader for the next realm
```

Your graph owns `myapp:`: gen1 accepts any scope, so anybody could write `myapp:` rows
there, and your graph hides them. Nothing you write reaches gen1, and you have no power
over it. Add a permissionless `Reparent()` like `examples/scoped`'s (teams and events
have one): when gen1 is paused and its heir registered, your graph moves onto the heir
in place instead of losing the global rows as they migrate.

**Propose an improvement in your scope**: everything the graph derives (suggestions,
clusters, matches) is computed from the same rows, so a realm can rank, filter or group
differently over its own `Reader()` without forking the data, which is what
`examples/teams` (`p/moul/affinity/teams` over any Reader) and `examples/events` (intros restricted to
attendees) show. An improvement worth having everywhere becomes the next generation by
Extend or by heir.

Storage is pinned in `gen1/filetests/z_storage*_filetest.gno`, clustering and suggestion
quality in `p/moul/affinity/graph/quality_test.gno`.
