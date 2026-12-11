# Affinity graph and lineage map: design

A social graph on gno.land where people find each other progressively and form
clusters. It is a web of **affinity, not trust**: nobody vouches for anybody, nothing
is at stake, and the only signal that counts is reciprocity. Any realm can import the
data and use it instantly, run a scoped copy in its own ecosystem, or succeed it.

Measured 2026-12-09 against `gnolang/gno` master `4c8ca19` and the `chain/onyx` tag
`5cdbc25` (what onyx-1 runs, `v1.0.0-rc.0`). Every package here passes `gno lint` and
`gno test` on both.

## The chain, who imports what

```
p/moul/cow/v0            copy-on-write AVL (existing)
p/nt/bptree/v0           B+ tree (upstream)
p/moul/lineage/v0        smart map: layers, lifecycle, heir, Join; snapshots on request  <- bptree, cow
p/moul/affinity/v0       ABI only: Edge, Reader, ValidateScope, MutualOf (stdlib only)
p/moul/affinity/rich/v0  the optional ABI: rich.Reader (Tags, Profile), Profile  <- affinity
p/moul/affinity/graph/v0 the implementation                                    <- lineage, affinity, rich
p/moul/affinity/page/v0  an address page from any affinity.Reader              <- affinity
p/moul/affinity/teams/v0 the one team builder, rule C, over any affinity.Reader <- affinity
r/moul/affinity/gen1/v0  generation 1, the canonical graph ("v1" below)        <- graph, page
r/moul/affinity/gen2/v0  generation 2, the richer successor ("v2" below)       <- gen1, graph, page, rich
r/moul/affinity/examples/reader    imports v1 only, zero state
r/moul/affinity/examples/scoped    own "example:" graph, FOLLOW-attached to v1, owning its scope, Reparent
r/moul/affinity/examples/snapshot  a contest in rounds, its own snapshotting graph
r/moul/affinity/examples/iface     imports the ABI and the teams library only, takes any Reader
r/moul/affinity/examples/teams     own "hackathon:" graph over v1: teams of 4 with the teams library (loop 3)
r/moul/affinity/examples/events    own "event:" graph over v1: intros among attendees, ratings in event:<id>: (loop 3)
```

The walkthrough for a realm that wants to build on it, with copy-paste snippets, is
`r/moul/affinity/README.md`.

### The ecosystem demo (exploration loop 3, 2026-12-10)

Two realms that import v1 and use it in their own scope, the pattern @moul asked for
from the start:

- **teams** runs `graph.NewChild("hackathon:", gen1.Reader(), {HalfLife: a week})`.
  `Build(reader, scope, people, k)` takes any `affinity.Reader`: groups grow pair by
  pair, matched pairs first, then every tie, strongest first, as far as k allows; then
  groups are seated largest first into the team they have the most affinity with, a
  shared cluster only breaking a tie. A pair's affinity is its mutual in the scope, else
  its global mutual. A veto, in the scope or in the global graph it reads through, rules
  a team out. It reads each participant once (two `Out` scans, two `Mutuals` scans,
  cluster, matches), then works in memory.
- **The live onyx-1 run (2026-12-10) found the first cut wrong.** It seated groups by
  cluster first and filled a cluster's team greedily: with A = t1 t2 t3, B = t4 t5 at
  90 and a 20/25 bridge t3 t4, t4 joined A's team and t5 sat alone. And the hackathon
  scope was nearly empty, because the communities were declared globally. Now a pair is
  split only by a veto, or when one of the two is matched or tied at least as strongly
  inside their own team (`teams.TestBuildKeepsStrongPairs`, random graphs, and
  `TestLiveOnyx`, the whole run replayed with the veto and the one-sided edge it never
  exercised). The cost: a group held together by ties (or a match) is never broken up
  to fill a team, so `len(people)/k` rounded up is a target, not a bound: two triangles
  and a pair make 3 + 3 + 2 for k = 4, however weak their ties, where the first cut made
  two teams of 4. examples/iface had the same flaw and the same fix.
- **Rule C (2026-12-11, @moul's decision on that cost)**: only a match or a tie of
  mutual `teams.Glue = 50` or more glues two people into a team; a weaker tie only
  decides seating. The "never split" property now holds from 50 up: a pair at 50 or
  more is split only by a veto, or by a match or a tie at least as strong inside one of
  the two's own team. Weak ties still grow groups, strongest first, but only while the
  groups pack into the target number of teams (first-fit decreasing on the group
  sizes): two weak triangles and a weak pair make 4 + 4, two strong ones and a strong
  pair still make 3 + 3 + 2. Among equal weak ties the pair more tied to the rest goes
  first, so a weak triangle closes before a weak pair takes its places
  (`teams/filetests/z_rule_c_filetest.gno`, `z_live_onyx_filetest.gno`,
  `TestNeverSplitAboveGlue`). The promise needs `k >= 2` and a Reader whose `Out` lists
  every edge (vetoes sort last there).
- **Review of rule C** (fresh reviewer, code only; nothing High), fixed: seating that
  spreads unrelated groups over new teams made 5 + 5 + 2 where 6 + 6 fit (k = 6, groups
  3 3 2 2 2), and weak merges that ignore vetoes turned three vetoes into a triangle
  that needed a third team. Now a seating with more teams than the target is retried
  without spreading and from the strong groups alone, the fewest wins, and the most
  constrained group of a size is seated first (`TestFewestTeams`,
  `TestWeakMergesAndVetoes`). Still a heuristic: seating under vetoes is graph colouring
  with capacities, so a pathological veto pattern can need one team more than the best.
  `make onyx-bundle` lists `p/moul/affinity/teams`. Measured by the reviewer: one Build
  over 32 people all tied costs ~0.88B gas, the same as before the library (reads and
  string keys, not the packing), and the teams realm runs it on every Render.
- **One builder** (2026-12-11): the builder lives in `p/moul/affinity/teams`, a pure
  library on the ABI; examples/teams and examples/iface call it, so the two copies that
  had drifted (iface read pairwise with `Edge`, ignored matches and the global
  fallback) are one. iface still imports no graph and no realm.
- **events** runs one child over the `event:` prefix, so every `event:<id>:` scope is
  its own. An intro is an attendee two global mutual hops away (a's 16 strongest ties,
  each scanned once), restricted to the attendee list, minus whoever a rated at the
  event and whoever keeps a away.

Decided: both are **private** (nothing imports them, so a fix redeploys in place;
redeploying wipes their rosters, which a demo can afford). Both have the permissionless
`Reparent` of examples/scoped, so a paused v1's migration does not silently drop the
global vetoes they honour. The loop-3 review found a griefing path: one account could
create all 32 events forever; now an organizer holds one live event, may remove an
attendee and closes it to free the slot, and teams' organizer (its deployer, read in
`init` like v1's owner) may kick and start a new round. Intros and team sums read
weights as declared; only the scopes' clusters and suggestions decay.

## Gale-Shapley, and why it is the wrong tool here

Gale-Shapley (deferred acceptance) gives a **stable one-to-one matching on a
bipartite market** in O(n²) proposals. It is proposer-optimal, receiver-pessimal, and
strategy-proof for proposers only. Every one of its premises fails for a social
network:

| Gale-Shapley assumes | a social network has |
|---|---|
| two sides (men/women, students/schools) | one side: anybody can match anybody. That is the **stable roommates** problem, and Irving (1985) showed an instance may have **no** stable matching at all |
| one partner each | people want several links: many-to-many **b-matching** (hospitals/residents generalised) |
| complete strict preference lists | sparse, tied signals: **SMTI**, where only weak stability is tractable and maximum stable matching is NP-hard |
| one global run over a fixed population | arrivals, departures, changing minds; on chain every step must be **incremental, local and gas-bounded** |

### What we do instead

1. **Preferences come from the graph, not from lists.** Both sides of a pair rank it
   by the same number, `Mutual(a,b) = min(w(a,b), w(b,a))` when both are positive.
   Ties and sparsity are native: no edge means no preference, not "last".
2. **Incremental local deferred acceptance over k = 8 slots.** `Propose(to)` is
   accepted when both sides have a free slot or a weakest match that the pair beats;
   the displaced match is dissolved. O(k) per transaction, four person rows touched at
   most.
3. **It cannot cycle, and that is the improvement.** Because preferences derive from
   one symmetric edge weight (ties broken by the pair key, a total order both ends
   agree on), every accepted proposal replaces, at each end, an edge strictly weaker
   than the one added. The multiset of matched edges rises in a fixed total order, so
   proposing blocking pairs always terminates, and when none is left the matching is a
   **stable b-matching**: no pair would both rather have each other than their weakest
   current match. Nobody is forced to propose, so a given state may hold blocking
   pairs; the claim is about what proposing them does. Irving's no-solution instances
   need asymmetric cyclic preferences, which this model cannot express.
   **Tested, not argued**: `graph/stable_test.gno` builds random dense graphs (12
   people, tied and negative weights, 8 seeds each), proposes blocking pairs in random
   order and checks at every step that the matched multiset rises lexicographically,
   that lists stay symmetric and at most k, and that no blocking pair is left; a second
   test moves weights inside one bump window and checks that every pair still blocking
   at the end is one the cap refused.
4. **A bump cap anyway.** Weights move. Someone flapping a weight could keep
   displacing the same victim, so a person can lose at most `MaxBumps = 4` matches to
   other people's proposals per `BumpWindow = 1000` blocks; past that their list is
   protected and the proposal is refused with the block it unlocks at. Stability is
   therefore "stable up to the cap": an honest market never reaches it.

A match whose mutual affinity drops to zero (one side lowers, removes or vetoes) is
dissolved on that write; a changed score is updated at both ends.

## The graph model

- **Edge**: `(from, to, weight -100..100, height, scope)`. Scope `""` is global; any
  other scope is `[a-z0-9:_-]{1,32}`, so it is safe as a key segment and in markdown.
  A graph has a prefix and writes only scopes starting with it (`example:`); a prefix
  ends with `:`, or `dao` would also claim `daoist`.
- **The ABI** (`p/moul/affinity`, round 2): `Edge`, `Out`, `In(scope, to, after,
  limit)` with a cursor so every in-edge is reachable, `Mutual`, `Mutuals` (a's
  people), `Suggest`, `Cluster`, `Matches(scope, a, limit)` (round 4: the one list
  that had no limit); a limit of 0 means the implementation's cap everywhere. Realm
  writes take the scope first, like every read: `Set(cur, scope, to, weight)`.
- **Tags and profiles are a separate ABI** (`p/moul/affinity/rich`, round 4):
  `rich.Reader` is an `affinity.Reader` plus `Tags` and `Profile`. A profile field is
  a new major of that small package, never of the base every consumer imports.
- **The graph's write API** (round 4): `Set` returns `(Change, error)`, the one write
  call, where there were `Set` and `Write`. A dissolved match is an `Unmatch{A, B}`
  ("A lost B", exactly the `Unmatched` event's `a`/`b`), in `Change.Unmatched` and in
  `Outcome.Bumped`, which replaced the parallel `Bumped`/`Lost` lists.
- **Events** rebuild everything derived: `AffinitySet{from,to,scope,weight,via}`,
  `Matched{a,b,scope,score}`, `Unmatched{a,b,scope,reason}` (unmatch, dissolved,
  bumped), `Relabeled{addr,scope,label}`, plus the lifecycle (`Extension`, `Paused`,
  `Frozen`, `Migrated`, round 4 `HeirReader{heir}`; round 4 also adds `via` to
  `Matched` and `Unmatched`, the extension path or "", as `AffinitySet` had); v2 adds `TagsSet`,
  `ProfileSet`, `ProfileCleared` and the same lifecycle events for its own rows;
  examples/scoped emits `Reparented{heir}`. Pinned in
  `gen1/filetests/z_events_filetest.gno`.
- **A child owns its scopes.** v1's prefix is `""`, so anybody can write `example:`
  there. A child graph over v1 with prefix `example:` hides v1's rows under its prefix
  and reads every other scope live. Reading both was a real defect (round-1 review):
  a parent write changed an edge under the child's derived rows, so a veto left a match
  standing and a list could hold one person twice (`TestChildOwnsItsScopes`). An heir
  of a paused or frozen parent passes `Options{Heir: true}`, reads everything, and
  takes its parent's prefix exactly (round 4, below).
- **Weight 0** removes the edge (a tombstone when a parent layer holds it).
- **Negative** means keep away: excluded from suggestions (both directions),
  clusters and matches, and it vetoes the pair.
- **Writes are always for the caller.** The realm passes its verified caller.
- **Suggest(a, n)**: two mutual hops, `score(c) = Σ_b Mutual(a,b)·Mutual(b,c)/100`,
  expanding the `HopFanout = 16` strongest ties at each hop, minus everyone a declared
  anything about and anyone keeping a away. At most 256 candidates scored, whatever
  the graph's size. One-sided crushes surface nobody: reciprocity is the anti-spam.
- **Clusters**: a local modularity move recomputed on touch (loop 2; rounds 1-4 used
  weighted label propagation, which floods, measured below). A newcomer is their own
  label. Eventually consistent and approximate: a label moves only when its owner
  writes, is written about, or calls `Refresh`. Suggestions and clusters decay with
  edge age (`HalfLife`).

### Storage layout and bounds

One lineage map of strings on a B+ tree, every key `table/scope/...`:

| row | value | bound |
|---|---|---|
| `o/<scope>/<from>/<to>` | `w:h[:rw:rh]`, rw/rh = to's weight for from and its height | `MaxOut = 64` per person per scope |
| `i/<scope>/<to>/<from>` | `w:h` | anyone can add one; `In` pages in address order |
| `u/<scope>/<a>` | `deg\|label\|bumps@window\|addr:score,...[\|strength]` | one per person with an edge; k = 8 matches |
| `l/<scope>/<label>` | total strength of a cluster (loop 2) | one per cluster |
| `m/<scope>/m` | twice the scope's total mutual weight (loop 2) | one per scope |
| `c/<scope>/<from>/<tag>` | `h` (loop 1, private affinity) | `MaxCommits = 16` per person per scope |
| `k//<addr>` | 64 hex, X25519 public key (loop 1) | one per person, global |

Three row kinds where there were five. Mutual needs no row: each side's edge carries
the other side's weight, so `Mutual` is one read and `Mutuals` the scan of a's own
edges. Out-degree, cluster label, match list and bump counter share the person row,
which is absent while all of it is empty. Strings, not structs: an encoded row costs
its bytes, a stored struct ~780 B more (EFFECTIVE_GNO.md 2.1).

**Measured, gno master `4c8ca19`** (`gno test -v` prints storage per filetest; the
round-1 reviewer's scratch filetests measured the per-row costs):

| | before (cow, 5 row kinds) | after (B+ tree, 3 row kinds) |
|---|--:|--:|
| one row, 84 B key, 11 B value | 2,165 B (avl 2,153) | 492 B |
| 4 edges, 2 mutual pairs (`gen1/filetests/z_storage_filetest.gno`) | 29,387 B, 14 rows | **9,922 B**, 11 rows |
| per edge, same scenario | 7,347 B = 734,700 ugnot | 2,480 B = 248,000 ugnot |
| marginal mutual pair at 20-40 pairs (`z_storage_scale_filetest.gno`) | ~15,200 B | **3,954 B** (1,977 B/edge, 197,700 ugnot) |

avl would have saved 0.5%: the cost is the tree's nodes, not the keys, so the backend
had to change, and only a map that takes snapshots stays on cow (`lineage.Options`).

**Gas, same filetests, gno master `4c8ca19`** (`gno test -v -print-runtime-metrics`;
the marginal column runs the scale filetest at 20 and 40 pairs, which cancels the cost
of loading the realm's code, a share that grows with the code and not with the graph):

| | 4 edges | 20 pairs | 40 pairs | marginal per edge |
|---|--:|--:|--:|--:|
| round 2 (`51128b7`) | 15.49M | 262.7M | 529.1M | 6.66M |
| round 3 (`053e5df`) | 17.68M | 284.5M | 572.9M | 7.21M |
| round 4 | **15.57M** | **263.4M** | **530.7M** | **6.68M**, 1,977 B |

Round 3's +8% was `graph.ValidAddress` walking both 40-byte addresses
(`strings.ToLower`); a plain byte loop got back only 1%, because the interpreter
charges the loop, not the allocation. Round 4 reads one byte: bech32 refuses a
mixed-case string, so once `IsValid` holds the first byte says the case of all of
them (`TestValidAddress` pins the refusal this relies on).

Gas bounds: a `Set` writes at most five rows (both edge rows, the other side's edge,
two person rows), reads two edges and two person rows, and per relabel scans one
person's edges (at most `MaxOut`) and reads `HopFanout = 16` labels. A `Propose`
touches at most four person rows. Every read walk is capped (`MaxOut`, `MaxList = 64`,
`HopFanout`, `MaxSuggest = 20`).

## Measured: suggestions and clusters (exploration loop 2, 2026-12-10)

**Time decay, at read time.** An edge counts `2^(-age/HalfLife)` in suggestions and
clusters, `HalfLife = 2,592,000` blocks (90 days at 3 s), exact at whole half-lives and
linear between, in integers on a x100 scale. No write per tick: the `o/` row now carries
the other side's height too (`w:h:rw:rh`, ~8 B), so a decayed mutual is still one read;
a row without it reads its own height for both. Rewriting an edge at the same weight
refreshes it. `Options.HalfLife` sets it per graph (0 the default, negative off): an
event scope wants days, not months. `Mutual`, `Mutuals`, `Out` and `Matches` report the
weights as declared, so the ABI means what it meant; `Suggest` decays to
`ChainHeight()`, `SuggestAt` to a given height, and `Refresh(scope, a, height)` takes
the height its relabel decays to.

**Clustering: label propagation replaced by a local modularity move.** Per touch, a
takes, among its current label and the `ModCandidates = 4` labels its 16 strongest ties
pull toward most, the label with the largest gain `k(a,L) - k(a)·tot(L)/2m`. It needs
each person's strength (a fifth field of `u/`), one `l/<scope>/<label>` row per cluster
and one `m/<scope>/m` row per scope, kept current on every relabel.

**The harness** (`graph/quality_test.gno`, seeds 1-3: `make test` runs seed 1 only and
pins the same conclusions; set `qualitySeeds = 3` for this table, then
`make test PKG=affinity/graph ARGS='-v -run TestQuality$'`): 4
planted communities of 10, each member tying 4 others in its community (weights 40-100,
written in the last quarter half-life), 6 bridges, a sybil ring of 10 (each tied at 100
to its 4 next) with 3 attack ties to honest people; "drift" moves 40% of members, who keep
3 strong ties (70-100) in a former community written four half-lives ago. Truth is the
current community. A simulator replays the same writes and touches in memory;
`TestQualitySimulatorIsTheChain` checks it lands on the chain's labels and strengths
exactly (it held for label propagation before the switch, and holds for modularity now),
so the algorithm not on chain compares on equal terms.

| graph | clustering | NMI | purity | clusters | honest in a sybil cluster | P@5 | sybils in honest top 5 | honest people the ring is shown |
|---|---|--:|--:|--:|--:|--:|--:|--:|
| static, no decay | label propagation | 100 | 100% | 4 | 0% | 69% | 5% | 23% |
| static, no decay | modularity | 98 | 100% | 4 | 0% | 69% | 5% | 23% |
| static, decay | label propagation | 100 | 100% | 4 | 0% | 69% | 6% | 23% |
| static, decay | modularity | 100 | 100% | 4 | 0% | 69% | 6% | 23% |
| drift, no decay | label propagation | **0** | 25% | 1 | 0% | 38% | 0% | 22% |
| drift, no decay | modularity | 62 | 81% | 5 | 0% | 38% | 0% | 22% |
| drift, decay | label propagation | 48 | 50% | 2 | 0% | 69% | 7% | 21% |
| drift, decay | **modularity (kept)** | **94** | **98%** | 4 | 0% | **69%** | 7% | 21% |

Suggestions read no label, so their columns depend on decay only. Read it as:

- **Decay is what fixes suggestions under drift**: precision at 5 goes from 38% to 69%,
  back to the static level, because the former community's strong old ties stop
  outranking the current ones.
- **Label propagation floods.** Under drift, without decay, one label takes the whole
  graph (NMI 0); with decay it still merges communities pairwise (two clusters). The
  modularity move refuses a label whose size predicts the ties into it, which is
  exactly what stops a flood through a few bridges: NMI 94 with decay, 62 without.
  Weighing every label instead of the 4 strongest changed nothing on any seed.
- **Sybil containment is reciprocity's, not the clustering's**: no honest person ever
  shares a label with the ring under either algorithm. The ring's 3 accepted ties show
  sybils in 5-8% of honest top-5 lists and show the ring 21-23% of honest people; both
  scale with how many honest people reciprocate a sybil, which nothing on chain can
  judge.
- **Ranking**: dividing each middle person's contribution by their tie count (resource
  allocation) moved P@5 by +1/+2 points static and -1 drift, sybil leak by ±1-2: no
  consistent gain, so `Suggest` keeps the plain sum. The harness still compares both.

**Cost** (gen1 storage filetests, master `4c8ca19`, marginal = 40 vs 20 pairs):

| | 4 edges | 20 pairs | 40 pairs | marginal per edge |
|---|--:|--:|--:|--:|
| round 4 (label propagation) | 15.57M, 9,922 B | 263.4M | 530.7M | 6.68M, 1,977 B |
| loop 2 (decay + modularity) | 19.04M, 10,815 B | 309.8M | 624.2M | **7.86M (+18%), 1,728 B** |

Priced from a scratch filetest (one lineage row read ~103k gas, one row write ~131k
in the VM), the move adds per `Set` at most ~10 reads (up to 5 cluster totals and the
scope total, per relabel) and ~5 writes (the second person row, 2-3 totals, the scope
total): ≤1.7M, against the 1.18M measured. Storage per edge fell 13%: fewer people carry a
40-byte label of someone else's (a ring now splits into several clusters, whose founders
store none), which outweighs the extra height per edge and one row per cluster.

**Limits of the move.** A cluster's total is the sum of its members' strengths **as of
their last touch**, so it lags their decay until they act (only the relabelled person's
own strength is refreshed: refreshing its neighbours' would rewrite up to 16 more rows).
One `l/` row per cluster includes every person alone with ties. The harness is 50
people: it measures the mechanism, not a million users, and it measures a converged
state (everybody refreshed three times at the end), which is kinder than a real chain.
Rows written before loop 2 decode (an `o/` row without `rh` reads its own height for
both sides, a `u/` row without a strength reads 0, missing totals read 0), so totals
stay consistent with what is stored but undercount until people are touched: on an heir
of a pre-loop-2 parent, the first relabels keep the old labels.

**Review of loop 2** (fresh reviewer, code only; no High), fixed:
- `Suggest` divided each path's product before summing, so four half-lives on every
  term rounded to 0 and candidates ranked by address alone. It now ranks by the
  unrounded sum and divides once for the `Score` shown (`TestAgedSuggestionsStillRank`).
- The simulator test compared labels and strengths, not the `l/` and `m/` rows: it now
  compares them too, and `TestTotalsStayTheSumOfTheirMembers` pins the invariant
  through a veto, Remove, Propose and Unmatch, a Reveal, decay, and an heir halfway
  through and after a migration.
- A child used the package default half-life, not its parent's: it inherits now, and an
  heir must keep its parent's (the totals it inherits were computed with it).
- Overflow: `Options.HalfLife` is capped at `MaxHalfLife = 2^40` blocks, and the gain's
  `k(a)·tot/2m` scales tot and 2m down together past 2^40 (`share`).

## Private affinity: a commitment the other side answers (exploration loop 1, 2026-12-10)

Every edge is public, so a one-sided crush is visible to everyone. A private
declaration is a commitment instead (`graph/private.gno`, gen1 `Commit`, `Reveal`,
`Withdraw`, `Sweep`, `SetPublicKey`):

```
pair = sha256("affinity/pair/v0\n" scope "\n" lo "\n" hi "\n" X25519(mine, theirs))   off chain
dir  = sha256("affinity/dir/v0\n" pair "\n" from "\n" to)                             graph.DirKey
tag  = sha256("affinity/commit/v0\n" scope "\n" from "\n" to "\n" weight "\n" dir)     graph.CommitTag
```

1. Each person publishes an X25519 public key once (`k//<addr>`, global). Low-order
   keys, which would make every pair key with their owner computable by anybody, are
   refused (the fourteen encodings Go's `crypto/ecdh` refuses, checked).
2. A commits `CommitTag(scope, A, B, wA, DirKey(pair, A, B))`: one row
   `c/<scope>/<A>/<tag>` holding the height.
3. B, who computes the same pair key (X25519 is symmetric), finds A's row by trying 100
   weights, and answers with `Reveal(scope, A, dirAB, wA, wB, myTag)`. The contract
   recomputes A's tag, deletes A's row, and `Set`s both edges at this height. B needs no
   commitment of its own: B's signature is B's consent. If B had committed toward A too,
   `myTag` withdraws it in the same call.

**Why a pair key, and why a direction key on top.** The contract has to recognise a
commitment as one toward the revealer without anybody else being able to. A private
salt per commitment cannot do it: nobody but its author could recompute it. A key only
the two people can compute can, and the tag is the proof: only A can store a row under
A, and only a holder of the key can compute A's tag. The pair key binds both addresses
(lo, hi) and the scope, so one leaked key opens one pair in one scope. The direction key
is the round-1 review's fix (High): a reveal used to send the pair key and both
weights, so a reveal **refused** on chain (it is still in the block, arguments included)
published the key that reads the revealer's own commitment. Now a reveal sends only the
other side's direction key: a refused one shows at most the other side's commitments
toward the revealer, never the revealer's.

**Threat model, honestly.**

| who | learns |
|---|---|
| anybody watching the chain | that A committed, when, in which scope, how many are pending (A signed a transaction; the row is under A). Never toward whom, never how much: the tag is a hash keyed by 256 secret bits, so neither the enumerable address space nor the 200-value weight domain can be brute-forced |
| the target B | **whether A committed toward B, and at what weight, without answering**: B computes the key and tests 100 tags. Inherent: whoever can answer a commitment can recognise it. And B can make it public at will: by answering (both edges appear, then B may remove its own and leave A's standing alone), or by publishing the pair or direction key anywhere, since A's tag stays in the chain's history (the `Committed` event, the transaction) after any withdraw, sweep or expiry |
| a third party C | nothing from copying A's tag into C's own list (`TestPrivateCannotBeForged`), nothing from republishing B's public key as C's (the pair key binds the two addresses) |
| an RPC node | the key, if the user computes `CommitTag` through `vm/qeval`, or simulates a `Reveal` for gas, instead of locally. A client checks the row, its expiry, vetoes and MaxOut from public reads before it broadcasts |
| everybody, after a reveal | the pair, both weights, and A's direction key: any **other** pending commitment of A toward B in that scope (another weight) opens too, and so would a later one. Withdraw the others first, and do not commit toward the same person in that scope again |

So it hides a one-sided crush from everyone **except its object**, where the public
graph hid it from no one, and **only for as long as both people keep the key secret,
forever**: a tag never leaves the history. Not hidden: activity. **The count stays public, and that is a
decision, not a leak to fix**: A's transaction and A's row are on chain whatever the
contract renders, so hiding it in Render would be theatre. Instead the protocol makes the
count meaningless as a measure of crushes: a decoy (64 random hex digits) is
indistinguishable from a real tag, so a count is an upper bound. Render shows no
per-person count.

**Rules decided.** A private declaration is an affinity, 1..100: a veto is public by
nature. A public statement wins over an older commitment: a side that already has a
public edge for the other keeps it, and a public veto on either side refuses the reveal,
so a public "no" is never overridden by an older private "yes" (`TestPublicWinsOverPrivate`).
`Reveal` is the one place a write is not the caller's own edge: the other side stored
that tag under its own address, and nobody else could have. `MaxCommits = 16` per person
per scope bounds the scan and the parked storage; the MaxOut check runs before anything
is written, so a refusal keeps the row. A root with a prefix (`NewRoot("dao:")`) stores
no keys: its users publish theirs on a graph with prefix `""`.

**Expiry and the deposit.** A commitment is revealable for `CommitTTL = 200,000` blocks
(about a week at 3 s). After that `Reveal` refuses it, and anybody may `Sweep` it: the
signer of the transaction that frees bytes receives their refund (measured, below), so
the sweeper collects the author's deposit. That is the cleanup incentive, and the reason
to `Withdraw` your own in time. A `Commit` also deletes its author's own expired rows on
the way. Measured (`gen1/filetests/z_commit_storage_filetest.gno`, master `4c8ca19`):
**~516 B per commitment, 51,600 ugnot**, ~2.0M gas per `Commit` in the VM.

**Composition.** Commitments are graph rows like the other three, keyed
`table/scope/...`, so nothing new was needed: `Mutual`, `Suggest`, clusters and
matches read `o/` and `u/` only, so they see revealed pairs only; a child that owns its
scopes hides its parent's commitments there (`masked`); `Migrate` hands commitments and
keys to the heir like any row, and the heir's graph answers them
(`TestPrivateComposesWithLineage`). Keys are global (`k//<addr>`): only a graph with
prefix `""` stores them, and a child reads its parent's.

**Paused v1 strands commitments until its heir offers the calls** (round-1 review,
Medium, kept and stated): a paused lineage map refuses every write, so `Commit`,
`Withdraw`, `Sweep`, `Reveal` and `SetPublicKey` all fail on v1 from `Pause` on, and a
migrated commitment can be answered, withdrawn or swept only where the heir realm
exposes them. **An heir of v1 must expose all five**, like it must expose
`SetHeirReader`/`HeirReader` for its own successor; no heir exists yet, so this is the
rule it is written against. What the graph guarantees an heir (this iteration,
`TestHeirAnswersEveryPrivateCall`): all five work on the heir from the moment it exists,
on commitments still sitting in the paused v1 as well as migrated ones, and a later
`Migrate` never resurrects a commitment the heir withdrew, swept or consumed, because
`Absorb` keeps the heir's own rows and tombstones. So a commitment is stranded only for
the blocks between `Pause` and the heir's deploy, and the heir realm's skeleton, with
the five calls, is copy-paste in `r/moul/affinity/README.md`. Its TTL keeps running
meanwhile: a pause longer than `CommitTTL` lets commitments expire unanswered, which is
what a pause means for them.

## The lineage map

`p/moul/lineage`: an ordered string map with a parent, a lifecycle and heirs, on a B+
tree, or on a cow tree when built with `Options{Snapshots: true}` (Snapshot and Pin
need the O(1) clone; every other map should not pay 4.4x for it). README in that
package; the decisions:

```
        Pause(heir)               Freeze()
Live ---------------> Paused     Live -----------> Frozen (forever)
  ^                     |
  +------ Resume() -----+  only until the heir has acted
```

- **Paused can return to Live, until the heir acts** (the lineage map). Once the heir
  has freed or migrated a row, the map is partly emptied and the heir holds the rest;
  resuming would silently lose data, so it is refused. Freeze needs Live, so a map
  handed to an heir can only be frozen after a resume, which is only possible while the
  heir did nothing. **The realms do not offer Resume** (round-4 review, High): an heir
  graph may take writes the moment it is named, before it migrates anything, and a
  parent written again after a Resume had its later edges shadowed by the heir's older
  copies, for good once migrated (the reviewer's scenario: a veto in v1 after a resume
  vanished in the heir). So v1's and v2's `Pause` is one way; calling it again names
  another heir, only while the first has neither migrated nor registered, and the data
  never becomes writable in between.
- **Detach** (round 4): an heir whose parent holds nothing at all becomes a root (one
  seek decides), so a read miss stops walking empty ancestors and successive heirs never
  reach `MaxDepth`. Followers that reparented onto it keep reading it.
- **Views are live all the way** (round 4): `Map.View()` reads the map's current layer
  on every call, parent included, so a map built over a child follows that child's
  `Reparent` or `Detach`. It used to copy the parent pointer, and a grandchild of a
  reparented follower kept reading the emptying old parent.
- **The heir's powers.** The lineage map offers two: `Free(key)` deletes one row, for
  maps whose rows stand alone. The graph's rows do not (an edge has an index twin and a
  copy of its weight on the other side), so v1 exposes only Migrate (round 3: the heir
  filetest's Free had left a ghost in `In`). `Migrate(n)` hands over up
  to `MaxMigrate = 64` rows, lowest keys first, tombstones included, and deletes them
  in the same call; the heir `Absorb`s them in the same transaction (its own rows win;
  a tombstone is kept only while its parent still has something to mask). The heir can
  never set a value in the parent. Calling `Migrate` until it returns nothing flattens
  a chain over several bounded transactions.
- **Values are strings.** Values cross realms (Migrate, Snapshot), and a cross-realm
  pointer is a mutation handle (gno borrow rules); an immutable string is not.
- **Reparent** (round 4): a FOLLOW map may swap its parent for a successor, with the
  depth bound checked again. The map cannot know whether the new parent holds the same
  data, so the rule lives a layer up: `graph.Reparent` takes only a View for which
  `HeirOf(current parent)` holds, i.e. a graph built with `Options{Heir: true}`
  directly over the very layer the child follows (an interface comparison of the
  layer value, so a copy, a pin or a lookalike is refused).
- **A FOLLOW tombstone hides a later parent re-add** (round 4, documented on `Delete`
  and pinned by `TestFollowTombstoneHidesParentReAdd`): the child said "not this key"
  and a newer parent write does not overrule it, just as a child value keeps winning.
- **Depth bound**: `MaxDepth = 8` layers, checked at attach time. A miss reads through
  every layer, so it is the worst-case read multiplier.
- **Reader is minimal**: `Get`, `Has`, `Iterate`, `ReverseIterate` over `[start, end)`.
  No `Size`: the merged size costs a full walk; `LocalSize` is cheap and offered.
- **No API returns a `*Map`.** Views are value types with unexported fields and no
  writing method, the shape gno's own guide asks for.

### Measured: who gets the deposit back when the heir frees parent storage

`p/moul/lineage/testdata/heir_refund.txtar`, run on a real node (integration
harness) on master `4c8ca19` and again on the onyx tag `5cdbc25`. A third account
`payer` signs the heir's transactions; every fee is a flat 1,000,000 ugnot.

| tx (signed by payer) | parent realm | heir realm | payer balance |
|---|--:|--:|--:|
| before | | | 100,000,000 |
| heir `Free(k005)` | −2,079 B, refund 207,900 | | **99,207,900** (−fee +207,900) |
| heir `Migrate(10)` | −21,109 B, refund 2,110,900 | +20,028 B, fee 2,002,800 | **98,316,000** (−fee +108,100) |

So: **the signer of the transaction that frees the bytes receives the refund**, not
the heir realm and not the parent realm; a migration settles the net (parent refund
minus heir charge) to the signer, in one `STORAGE REFUND` line. Onyx: identical
except −2,075 B / 207,500 on the Free (its object encoding differs by 4 bytes).

### Measured: may a child realm hold a reference to a clone the parent owns?

**Yes.** Same txtar: realm `holder` stores `parent.Pin()` (a Reader over an O(1) cow
clone whose nodes the parent owns) in a package variable, across transactions; the
parent then overwrites every value and later migrates half its rows away, and the pin
still reads the old values. FOLLOW across realms works the same way (examples/scoped
keeps a View of v1 in its own state, tested).

**But the bill lands on the parent.** Taking the pin charged the parent realm 741 B
(reference counts on its nodes), and the parent's next full overwrite grew it by
41,107 B instead of replacing in place: the pinned nodes stay alive, in the parent's
storage, paid by whoever writes the parent next, and the parent has no way to release
a pin it does not hold. v1 first kept its snapshots inside itself (an id per pin,
capped at 32); the round-1 review showed anyone could take all 32 slots, and the
storage measurement showed every row paying 4.4x for the capability. So v1 has **no
snapshots**: it is on a B+ tree, and `examples/snapshot` is a contest that runs its own
snapshotting graph, takes a pin per round and drops pins past the last four, so only
the realm that snapshots pays for it. `Map.Pin` stays for realms that pin their own
maps.

## The three upgrade paths

| path | parent | child's power over it | data moves | tested in |
|---|---|---|---|---|
| **Extend** (requirement 4) | v1 live, keeps receiving writes | none: v1 accepts base writes from the ONE realm its owner registered, attributed to the signer | never | `gen2/filetests/z_extend_filetest.gno` |
| **Paused + heir** | v1 paused, names an heir | Migrate, and register its own reader (`SetHeirReader`) | row by row, bounded | `gen1/filetests/z_heir*.gno`, `z_stranger_cannot_migrate_filetest.gno`, `TestHeirReader` |
| **Frozen + many heirs** | v1 frozen | none | never | `gen1/filetests/z_frozen*.gno` |
| Follow | v1 live | none | never | `gen1/filetests/z_follow_vs_snapshot_filetest.gno`, `examples/scoped` tests |
| Follow, then Reparent | v1 paused, heir registered | none: the follower moves itself, to that heir only | never (the heir took them) | `examples/scoped/filetests/z_reparent_filetest.gno`, `graph.TestReparent` |
| v2 when v1 retires | v1 paused or frozen | none | v2's own rows, to v2's heir | `gen2/filetests/z_gen1_retires_filetest.gno`, `gen2.TestOwnLifecycle` |

### Paused v1: who moves, and how

1. The owner pauses v1 naming the heir realm. v1 refuses every write; the heir
   migrates rows in bounded batches into a graph built with `Options{Heir: true}` over
   `gen1.Reader()`, which reads the same answers before, during and after.
2. The heir registers that graph's View in v1 (`SetHeirReader`): only the named heir,
   only while paused, only once (a second heir graph would strand every follower that
   moved to the first), and only a View for which `HeirOf(gen1.Reader())` holds. The heir
   should take writes only from then on; v1 can no longer change by then anyway.
3. Followers move with `graph.Reparent(gen1.HeirReader())`. examples/scoped exposes it
   as a permissionless `Reparent()`: the target is not a parameter, it is what v1's own
   heir registered, and `graph.Reparent` checks the heir relation again.
4. v2 reads edges from `gen1.HeirReader()` once registered, with no call at all, so its
   tags (keyed and stamped like the edges, which migrate unchanged) keep showing. Its
   base writes are refused while v1 is not live, with the heir's path in the message;
   profiles, its own rows, stay writable. Its refusal names the heir as the place to
   write only once the heir has registered. v2 has the same exit for its own rows: owner
   `Pause(heir)` (one way), `Freeze`, heir-only `Migrate`, and `SetHeirExt` so its
   `Reader()` reads the heir's map once every row has left.
5. When the migration is complete the heir may `Detach` and become a root.

**The heir realm must be public**, measured: v1 stores a reference to the heir's
graph, and gno refuses to persist an object of a private realm from another realm
("cannot persist object from the private realm"). A private follower is fine: it only
holds a reference to the heir's objects.

### Extend, and why OriginCaller is acceptable there and nowhere else

v2 calls `gen1.ExtSet(cross, scope, to, weight)`. v1 attributes the edge to
`OriginCaller()`, the transaction signer, which is the confused-deputy vector in
general. It is acceptable here because all three hold:

1. only the realm the owner registered with `AllowExtension` reaches it, read off
   the crossing frame (`cur.Previous().PkgPath()`), so no other realm can;
2. that realm was read before it was registered, and it refuses any caller that is
   not a direct user call (`IsUserCall`), so the signer **is** its caller;
3. there is no address parameter: an extension can only ever write the signer's own
   edge.

Revoking is `AllowExtension("")`.

### What stays from `chain/runtime/unsafe`, and what went

gno's own AGENTS.md says: derive the caller from `cur.Previous()`, write no
`cur.IsCurrent()` guard in a crossing function (the runtime makes `cur` current on
entry, so it is always true), and drop any `unsafe` import beside a `cur` parameter.

- **`cur.IsCurrent()` guards: removed** from v1, v2 and examples/scoped. No test could
  make one fail, which is the point.
- **`unsafe.OriginCaller()` stays in two places**, each needed for something
  `cur.Previous()` cannot answer:
  1. `init`, to make the deployer the owner. init has no caller realm to read; the
     signer of the MsgAddPackage is the only identity in the room, and reading it
     there means the same source owns itself on every chain it is published to.
  2. `signer()`, the extension path above. Passing the user's address from v2 would
     work too, but then a buggy registered extension could write anybody's edges;
     reading the signer limits it to the signer's own.
- **Render links use a `realmPath` constant**, not `unsafe.CurrentRealm()`;
  `tools/onyxbundle` rewrites the constant with every other quoted path.

## Decisions taken without asking

1. **Paths.** Non-`x/` as the brief names them: `p/moul/lineage/v0`,
   `p/moul/affinity/v0`, `p/moul/affinity/graph/v0`. The realms are generations of one
   upgrade chain: `r/moul/affinity/gen1/v0` and `gen2/v0`. Round 3 moved them off the
   first cut's `affinity/v1` and `affinity/v2`, where a version number doubled as the
   generation and `gnopm bump` of generation 1 would have landed on generation 2's
   path. Prose still calls them v1 and v2. New packages start at v0, the repository rule.
2. **Public realms.** v1, v2, examples/reader and examples/iface are public, each with
   its reason in gnomod.toml (imported by the next generation, by the filetests that
   prove cross-realm behaviour, or taking a Reader no transaction can carry). Measured:
   a private realm "is private and cannot be imported", filetests included.
   examples/scoped and examples/snapshot stay private.
3. **Owner = deployer**, read from `OriginCaller()` in `init`, the one moment it names
   only the MsgAddPackage signer, so the same source owns itself on onyx and on
   mainnet. Under `gno test` and in filetests init runs with no transaction and
   OriginCaller is empty (measured); then the owner falls back to moul's address.
4. **iface is stateless**: its Render documents; `Teams`/`RenderTeams` take the Reader
   as an argument. Storing another realm's Reader would need a `maketx run` to set it.
5. **The bump cap protects the displaced person**, not the proposer: being bumped is
   what you did not choose.
6. **bptree by default, cow on request** (round 1, reversing the first cut). cow made
   Snapshot O(1) at 2,165 B a row; bptree is 492 B. Only a map built with
   `lineage.Options{Snapshots: true}` pays for the clone.
7. **Onyx bundles** are written by `tools/onyxbundle` (`make onyx-bundle`): the
   chain's own paths move to the signer's namespace, shared deps resolve from their
   gnomod.toml `[[deployment]]` record, max-deposit is 0.85 x 100 ugnot per source byte
   for a `p/` package and 3.0 x for a realm (loop 3: the round-4 refusals show realms
   storing 2.33-2.75 bytes per bundled source byte, not the ~1 the brief assumed, so 1.2
   would have refused gen1/v1 again), plus 1 GNOT, a call gets 30,000,000 gas, and any
   chain id but onyx-1 is refused.
   Round 4: every path and function name in deploy.sh is single-quoted, a `-call`
   function must be an exported identifier, and `-out` is replaced only when it holds
   the `.onyxbundle` marker this tool wrote (a deploy.sh alone is not proof).

### Round 4

8. **`rich.Reader`, not `rich.Rich`**: the package name already says rich, and
   `rich.Reader` reads as what it is, a Reader with more.
9. **`Unmatch{A, B}` everywhere a match dissolves**, `Change.Unmatched` included, not
   only `Outcome`: one shape for the one event (`Unmatched{a,b}`), so a realm emits both
   with the same loop.
10. **The Reparent rule is "the heir the parent registered"**, enforced twice: v1
    accepts a reader only from its named heir's own frame and only if `HeirOf` holds,
    and `graph.Reparent` checks `HeirOf` against the child's own parent again. Because
    the target comes from v1 and is verified, examples/scoped's `Reparent()` takes no
    argument and needs no owner.
11. **v2 follows the heir by reading, not by state**: `base()` returns
    `gen1.HeirReader()` when set. Nothing to call, nothing to get wrong, nothing stored.
12. **examples/scoped is public now.** It was private so it could be redeployed over
    the heir; Reparent removed that reason, a redeploy would wipe its users' `example:`
    edges, and the end-to-end Reparent filetest has to import it next to a public heir.
13. **Page sections are separate functions**, so v2 puts its profile under the header
    and its tagged Declared table in place of the plain one, instead of appending a
    second page below the first.
14. **Renamed after round 4**: `gen1/filetests/z_stranger_free_filetest.gno` is now
    `z_stranger_cannot_migrate_filetest.gno` (round-3 item 12: it tests that a stranger
    cannot `Migrate`).
15. **The review's leftovers, decided**: page links render only a lowercase
    alphanumeric address as a link (a foreign Reader can return anything), and
    onyxbundle replaces control characters in the `#` lines of deploy.sh.

### 2026-12-11, rule C and the web app

16. **A match glues at any score.** Rule C names ties; a match is both people asking to
    sit together ("Pair me for sure" in the teams Render), so it keeps gluing whatever
    its mutual. The cost: a weak match can still leave a team short, which only the two
    people who proposed it can cause.
17. **iface returns `teams.Team`** (with `Matched`) instead of its own type: one shape
    for one builder. iface is not on mainnet, so its signature is still free.
18. **iface now reads the global scope as a fallback** like examples/teams, since the
    library does; a caller passing `""` sees no difference.
19. **The library's import is aliased `builder`** in examples/teams: a realm named
    `teams` importing a package named `teams` compiles, and reads like a recursion.
20. **The web app reads onyx-1 only**, the one chain the affinity packages are live on;
    its card points there (`?net=onyx`) and its Render, Functions and Source tabs read
    the live `gen1/v1` path (`onchain` in `web/apps/index.js`). One gen2 address page
    per person (`vm/qrender`) is the whole read: profile, mutual ties, clusters,
    suggestions, matches, declared and declared about, so a crawl costs one call per
    person, capped at 40.


## Limits, said plainly

- Clusters are approximate and lag until touched, and a cluster's total lags its
  members' decay until they act. There is no member list per cluster (it would be an
  unbounded index); `Cluster(a)` is a label.
- `In` is unranked: anybody can add an in-edge to anybody, so it pages in address
  order (`after`) instead.
- A child graph needs a `graph.View` parent; a foreign `affinity.Reader` can be read
  and composed, not layered over.
- A child's own scopes start empty: it does not inherit v1's rows there (that is
  what makes them consistent). It inherits every other scope live.
- A pin of a non-root layer pins that layer only; pin a root for a frozen view.
- Paused v1 loses data for its own readers as the heir migrates, and mid-migration
  its rows are partly gone (`i/` before `o/` before `u/`), so v1's answers are
  inconsistent until it is empty: that is what retiring means. Consumers move to the
  heir, which reads the same answers before and after (tested).
- An heir built with `Options{Heir: true}` takes its parent's prefix exactly
  (round 4). Round 3 accepted a narrower one: `NewChild("x:", v1, {Heir: true})`, then
  v1's `Migrate` deleted every row and `Absorb` kept only `x:`, and the rest was gone.
  Now `NewChild` refuses it, and `Absorb` refuses a whole batch holding any row
  outside its prefix, so the realm's panic reverts the `Migrate` that handed it over
  (`TestHeirTakesItsParentsPrefixExactly`).
- A child that follows a paused v1 loses the global rows as they migrate, until it
  reparents onto the heir; it can only do so once the heir has registered its reader.
  A child of a frozen v1 never needs to move.
- **One succession per registry.** v1's `HeirReader` names one heir, once. When that
  heir retires in turn, its followers move again only if the heir offers the same
  registry (v2 and examples/scoped read v1's alone, and would need a successor). Each
  heir generation should expose `SetHeirReader`/`HeirReader` like v1.
- **The upgrade path is typed on `graph/v0`** (round-4 review, kept): `Reader()`,
  `HeirReader()` and `SetHeirReader` take and return `graph.View` of v0, and `HeirOf`
  compares v0's own fields, so an heir must build on `graph/v0`; a fixed `graph/v1` can
  read v1's rows only through a v0 heir. Inherent: `graph.NewChild` takes its own
  package's View, and verifying an heir needs fields only that package sees. Typing the
  registry as `lineage.Reader` would loosen the type and lose the verification.
- An heir's tombstones over inherited rows it removed stay after the parent is empty
  (deposit only, reads are right); `Detach` makes them inert, not free.
- Addresses are lowercase bech32 only (`graph.ValidAddress`): bech32 also accepts the
  all-uppercase spelling, which would have been a second identity.
- **Tags, the accepted behaviour.** A tag row carries the height and weight of the edge
  it was written for, and is shown only while the edge still has both. An edge removed
  or rewritten through v1 directly therefore drops its tags from every read, and a
  re-declaration does not pick them back up, except in one case: removed and declared
  again with the very same weight in the very same block, which is indistinguishable
  from the original and keeps them. Accepted: it needs the same person to restore the
  same edge inside one block. The orphaned tag row itself stays in v2's storage until
  its author writes that edge through v2 again or v2 migrates it; reads never walk it
  (`OutTagged` reads `Out`, then one tag row per edge returned, round 4:
  `TestOutTaggedIgnoresStaleTagRows`).
- The address page is `p/moul/affinity/page`, a pure library (round 4), so gen2 and
  examples/scoped no longer import v1 to render, and a layout fix is a new version of
  `page`. A realm still renders with the version it was published with: v1's own page
  changes only with a successor or a redeploy of a private realm.
