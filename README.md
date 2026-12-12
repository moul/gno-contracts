# moul/gno-contracts

[![CI](https://github.com/moul/gno-contracts/actions/workflows/ci.yml/badge.svg)](https://github.com/moul/gno-contracts/actions/workflows/ci.yml)
[![r/moul/home](https://gnoscope.com/_badges/shield/status/r/moul/home?network=mainnet&label=r%2Fmoul%2Fhome)](https://gnoscope.com/realm/r/moul/home)

<!-- useless if focused on moul/home 
[![txs](https://gnoscope.com/_badges/shield/txs/r/moul/home?network=mainnet)](https://gnoscope.com/realm/r/moul/home)
[![users](https://gnoscope.com/_badges/shield/users/r/moul/home?network=mainnet)](https://gnoscope.com/realm/r/moul/home)
[![version](https://gnoscope.com/_badges/shield/version/r/moul/home?network=mainnet)](https://gnoscope.com/realm/r/moul/home)
-->

**moul's personal [gno.land](https://gno.land) contracts**: every `p/moul/*` package and
`r/moul/*` realm, developed in one place, **versioned from day one**, **self-contained**
(dependencies vendored) and **continuously tested against gno master**.

This repository is the home of contracts that used to live in the `gnolang/gno` monorepo
under `examples/gno.land/{p,r}/moul/*`. One `git clone` plus a gno toolchain is enough to
build, test, lint and publish everything.

**Where to look:** [the catalog](#contracts), every package and realm with where it is
published · [rendered previews](https://moul.github.io/gno-contracts-previews/main/) of what
`main` looks like in gnoweb · [`r/moul/home` on chain](https://gnoscope.com/realm/r/moul/home)
· [EFFECTIVE_GNO.md](./EFFECTIVE_GNO.md), the recipe book: which of these packages answers
which contract-writing question, and what each choice costs ·
[AGENTS.md](./AGENTS.md) for how the repo is worked on, and
[`.github/ci-internals.md`](./.github/ci-internals.md) for what CI does.

## Features

- **Mandatory versioning.** Every contract is `.../<name>/vN`, and a breaking change ships
  as a new `vN` rather than an in-place edit. The version lives in the package's
  `gnomod.toml`, **not** in its directory name, so a bump is a one-line change plus the
  real content diff instead of a directory copy git cannot pair. The version it replaces
  is pinned in [`gnomod.lock`](./gnomod.lock) and rebuilt from history on demand (see
  [gnopm](https://github.com/moul/gnopm)). Originals that no longer build on master are
  kept as `ignore = true`: archived, 💤, skipped by CI.
- **Autonomous builds.** External `gno.land/*` deps are vendored and only the gno stdlibs
  come from the toolchain, so one clone builds offline and independently of monorepo
  drift.
- **CI against gno master.** Every package is `gno lint`ed and `gno test`ed on each pull
  request, and `make sync` reports drift from the upstream monorepo copies.
- **Self-maintaining catalog.** [`contracts.json`](./contracts.json), the table below,
  every per-package README footer and the `_assets/` graphs are **regenerated after merge**
  by a workflow, so pull requests carry only source and never conflict on generated files.
- **Dependency graphs**, per package, latest-version-only (embedded below) and full, in
  [`_assets/`](./_assets).
- **On-chain status.** The table shows where each contract is published (✅ our versioned
  path, 🗄️ the monorepo's un-versioned copy), refreshed hourly. A chain that is unreachable
  is skipped rather than recorded as hosting nothing.
- **One pull request bot, one comment**: counts, sizes, test counts and ⚠️/🔥 signals on
  three lines, everything per-package folded away. It also reconciles the path labels
  (`p`/`r`/`meta`) and links the live realm preview.
- **Publishing.** `make publish` asks the chain what is missing, orders it by dependency and
  runs `gnokey` once per package with your terminal attached. It never signs on your behalf;
  `PRINT=1` writes the commands out and runs nothing.

### 🖼️ Realm previews on every pull request

A pull request touching a realm gets it rendered with **gnodev into static gnoweb** and
published to `https://moul.github.io/gno-contracts-previews/pr-<N>/`, linked from the bot
comment, so a reviewer can *see* the output without checking the branch out. Every package
on `main` is at
[the same site's `main/`](https://moul.github.io/gno-contracts-previews/main/). A preview
outlives its pull request by three weeks, because the comment embeds its screenshots by
URL. Locally: `make preview ARGS="./r/moul/home"`, then serve `_preview/`.

## Layout

```
p/moul/<name>/          packages            -> gno.land/p/moul/<name>/vN
r/moul/<name>/          realms              -> gno.land/r/moul/<name>/vN
vendor/gno.land/...     vendored deps (committed, autonomous)
tools/                  the Go tools: gnocontracts, gnohome, gnoblog, pairgen
gnobench/               the cost benchmarks: harness, per-machine results, generated reports
contracts.json          the catalog, source of truth for the table below
gnomod.lock             where every version's source is (committed, hand-owned)
gnowork.toml            workspace marker (enables local package resolution)
.gnopm/                 superseded versions, rebuilt from history (gitignored)
Makefile                one line per target; `make help` groups them
```

The directory does **not** carry the version; the `module` line in its `gnomod.toml` does.
`p/moul/md/` declaring `module = "gno.land/p/moul/md/v1"` publishes to
`gno.land/p/moul/md/v1`. The gno toolchain resolves a workspace import from that line and
ignores the directory name entirely.

### Versioning (mandatory)

**Every** contract has an explicit version segment in its **package path**, starting at
**`v0`**, gno's own convention for *initial, unaudited*
([gnolang/gno#5220](https://github.com/gnolang/gno/issues/5220)), then `/v1`, `/v2`. The
version is always the LAST path element: `gno.land/p/moul/ulist/lplist/v0`, never
`gno.land/p/moul/ulist/v0/lplist`.

```
p/moul/md/gnomod.toml     module = "gno.land/p/moul/md/v1"
p/moul/md/md.gno          edited in place, git diffs it properly
```

A breaking change is a bump, `gnopm bump md`: one line in `gnomod.toml`, then the real
edit. The version it replaces keeps working for existing callers, pinned in
[`gnomod.lock`](./gnomod.lock) to the commit that still holds it and rebuilt into `.gnopm/`
on demand, so anything still importing `.../md/v0` resolves, lints and tests exactly as
before. Non-breaking work, new functions, tests, comments and docs, edits the current
version in place while that version is not yet on the chain. Once it is live on a public
path, no transaction can carry a change to its code, so `gnopm tool ci` fails the pull
request and even an added function is a bump ([AGENTS.md](./AGENTS.md#the-three-rules),
rule 1).

This used to be a directory copy, `p/moul/md/v0` to `p/moul/md/v1`, files and all. git
pairs nothing across a copy, so the review diff of a version bump was a pile of added
files with no content diff at all: precisely backwards, since a bump is by definition the
change that most needs reviewing. One port of 25 realms landed as +11,103 / 0 across 112
files. See [gnopm](https://github.com/moul/gnopm) for the format and the reasoning.

### Benchmarks (`gnobench/`)

What a construct costs on chain, measured rather than assumed:
[`gnobench/`](./gnobench/README.md). Each *suite* is one themed comparison. `storage` asks
where a realm should put its data, across 19 key/value and positional containers.

The thing it does that a normal benchmark does not is measure **cold**: the container is built
during package initialisation, which gnovm's filetest runner commits before `main` runs, so the
measured phase deserialises every object it touches, exactly as a transaction against a
deployed realm does. Built and read in one run instead, everything sits in the VM's
per-transaction object cache and the numbers flatter whatever is being measured. A container
held in one persisted object is O(1) warm and **O(n) cold**.

```sh
make -C gnobench bench     # measure, merging into this machine's result file
make -C gnobench report    # regenerate gnobench/reports/ from whatever is on disk
```

Results are stored per machine, so re-running updates rows in place and a second machine keeps
its own file. Every row records the date and the gno commit it was measured against, and the
report computes its own staleness warnings from that. `reports/*.md` and `reports/*.html` are
generated; never edit them.

CI measures on pull requests that touch a benched package and writes the delta into the job
summary, and re-measures the whole suite weekly against gno master
([`.github/workflows/gnobench.yml`](./.github/workflows/gnobench.yml)).

### Autonomy (vendored dependencies)

`gnowork.toml` makes the whole repo one gno workspace, so `gno.land/p/moul/*` imports
resolve locally. External `gno.land/*` dependencies are copied into `vendor/gno.land/...`,
each with its `gnomod.toml`, by `make deps`, so the repo resolves them without relying on
`$GNOROOT/examples`. Only the gno **stdlibs** come from the toolchain.

## Usage

```sh
export GNOROOT=/path/to/gnolang/gno   # a gno master checkout (stdlibs + the gno binary)

make help                             # every target, grouped
make lint test                        # the gate: lint, the guards, and every test
make test PKG=x/daily/b58             # narrow any of them to one package
make deps                             # vendor external dependencies into vendor/
make sync                             # drift vs the monorepo: did someone change my contract?
make publish PRINT=1 KEY=moul          # the dependency-ordered plan, running nothing
make publish KEY=moul PKG=kit/store    # publish that package and what it imports
```

## Contracts

<!-- BEGIN CONTRACTS TABLE (generated by `make readme`; do not edit by hand) -->

| Package | onyx | mainnet | Monorepo |
|---|---|---|---|
| [`p/moul/addrset/v0`](https://github.com/moul/gno-contracts/tree/3d07a5b2cc02d7c3769caff0c17d884ac033bcfe/p/moul/addrset/v0) 📦 🧊 | [🗄️](https://onyx.testnets.gno.land/p/moul/addrset/v0) | [🗄️](https://gno.land/p/moul/addrset/v0) | [src](https://github.com/gnolang/gno/tree/master/examples/gno.land/p/moul/addrset/v0) ≈ |
| [`p/moul/addrset/v1`](p/moul/addrset) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/addrset/v1) | [✅](https://gno.land/p/moul/addrset/v1) | — |
| [`p/moul/affinity/graph/v0`](p/moul/affinity/graph) 📦 | — | — | — |
| [`p/moul/affinity/page/v0`](p/moul/affinity/page) 📦 | — | — | — |
| [`p/moul/affinity/rich/v0`](p/moul/affinity/rich) 📦 | — | — | — |
| [`p/moul/affinity/teams/v0`](p/moul/affinity/teams) 📦 | — | — | — |
| [`p/moul/affinity/v0`](p/moul/affinity) 📦 | — | — | — |
| [`p/moul/agents/commit/v0`](p/moul/agents/commit) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/agents/commit/v0) | [✅](https://gno.land/p/moul/agents/commit/v0) | — |
| [`p/moul/agents/msg/v0`](p/moul/agents/msg) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/agents/msg/v0) | [✅](https://gno.land/p/moul/agents/msg/v0) | — |
| [`p/moul/art/v0`](p/moul/art) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/art/v0) | [✅](https://gno.land/p/moul/art/v0) | — |
| [`p/moul/authz/v0`](https://github.com/moul/gno-contracts/tree/3d07a5b2cc02d7c3769caff0c17d884ac033bcfe/p/moul/authz/v0) 📦 🧊 | [🗄️](https://onyx.testnets.gno.land/p/moul/authz/v0) | [🗄️](https://gno.land/p/moul/authz/v0) | [src](https://github.com/gnolang/gno/tree/master/examples/gno.land/p/moul/authz/v0) ≈ |
| [`p/moul/authz/v1`](p/moul/authz) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/authz/v1) | [✅](https://gno.land/p/moul/authz/v1) | — |
| [`p/moul/collection/v0`](p/moul/collection) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/collection/v0) | [✅](https://gno.land/p/moul/collection/v0) | — |
| [`p/moul/cow/v0`](p/moul/cow) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/cow/v0) | [✅](https://gno.land/p/moul/cow/v0) | — |
| [`p/moul/debug/v0`](p/moul/debug) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/debug/v0) | [✅](https://gno.land/p/moul/debug/v0) | — |
| [`p/moul/deque/v0`](p/moul/deque) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/deque/v0) | [✅](https://gno.land/p/moul/deque/v0) | — |
| [`p/moul/dynreplacer/v0`](p/moul/dynreplacer) 📦 | [🗄️](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/dynreplacer/v0) | [🗄️](https://gno.land/p/moul/dynreplacer/v0) | [src](https://github.com/gnolang/gno/tree/master/examples/gno.land/p/moul/dynreplacer/v0) ≈ |
| [`p/moul/entity/v0`](https://github.com/moul/gno-contracts/tree/d867ce001a6934a82c5e602c06e925829cf1bcbb/p/moul/entity) 📦 🧊 | — | [✅](https://gno.land/p/moul/entity/v0) | — |
| [`p/moul/entropy/v0`](p/moul/entropy) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/entropy/v0) | [✅](https://gno.land/p/moul/entropy/v0) | — |
| [`p/moul/errs/v0`](p/moul/errs) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/errs/v0) | [✅](https://gno.land/p/moul/errs/v0) | — |
| [`p/moul/fifo/v0`](p/moul/fifo) 📦 | [🗄️](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/fifo/v0) | [🗄️](https://gno.land/p/moul/fifo/v0) | [src](https://github.com/gnolang/gno/tree/master/examples/gno.land/p/moul/fifo/v0) ≈ |
| [`p/moul/forge/v0`](https://github.com/moul/gno-contracts/tree/da79dcac66e3f2712c39ed0f8265373a9faf2eff/p/moul/forge) 📦 🧊 | — | [✅](https://gno.land/p/moul/forge/v0) | — |
| [`p/moul/forge/v1`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/p/moul/forge) 📦 🧊 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/forge/v1) | [✅](https://gno.land/p/moul/forge/v1) | — |
| [`p/moul/forge/v2`](p/moul/forge) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/forge/v2) | — | — |
| [`p/moul/fp/v0`](p/moul/fp) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/fp/v0) | [✅](https://gno.land/p/moul/fp/v0) | — |
| [`p/moul/gnopm/v0`](p/moul/gnopm) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/gnopm/v0) | [✅](https://gno.land/p/moul/gnopm/v0) | — |
| [`p/moul/grants/v0`](p/moul/grants) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/grants/v0) | [✅](https://gno.land/p/moul/grants/v0) | — |
| [`p/moul/greet/v0`](p/moul/greet) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/greet/v0) | [✅](https://gno.land/p/moul/greet/v0) | — |
| [`p/moul/helplink/v0`](p/moul/helplink) 📦 | [🗄️](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/helplink/v0) | [🗄️](https://gno.land/p/moul/helplink/v0) | [src](https://github.com/gnolang/gno/tree/master/examples/gno.land/p/moul/helplink/v0) ≈ |
| [`p/moul/kit/index/v0`](p/moul/kit/index) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/kit/index/v0) | [✅](https://gno.land/p/moul/kit/index/v0) | — |
| [`p/moul/kit/num/v0`](p/moul/kit/num) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/kit/num/v0) | [✅](https://gno.land/p/moul/kit/num/v0) | — |
| [`p/moul/kit/store/v0`](p/moul/kit/store) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/kit/store/v0) | [✅](https://gno.land/p/moul/kit/store/v0) | — |
| [`p/moul/kit/tally/v0`](p/moul/kit/tally) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/kit/tally/v0) | [✅](https://gno.land/p/moul/kit/tally/v0) | — |
| [`p/moul/kit/ui/v0`](p/moul/kit/ui) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/kit/ui/v0) | [✅](https://gno.land/p/moul/kit/ui/v0) | — |
| [`p/moul/lineage/v0`](p/moul/lineage) 📦 | — | — | — |
| [`p/moul/md/v0`](p/moul/md) 📦 | [🗄️](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/md/v0) | [🗄️](https://gno.land/p/moul/md/v0) | [src](https://github.com/gnolang/gno/tree/master/examples/gno.land/p/moul/md/v0) ✂️ |
| [`p/moul/mdlist/v0`](https://github.com/moul/gno-contracts/tree/d867ce001a6934a82c5e602c06e925829cf1bcbb/p/moul/mdlist) 📦 🧊 | — | [✅](https://gno.land/p/moul/mdlist/v0) | — |
| [`p/moul/mdtable/v0`](p/moul/mdtable) 📦 | [🗄️](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/mdtable/v0) | [🗄️](https://gno.land/p/moul/mdtable/v0) | [src](https://github.com/gnolang/gno/tree/master/examples/gno.land/p/moul/mdtable/v0) ≈ |
| [`p/moul/memo/v0`](p/moul/memo) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/memo/v0) | [✅](https://gno.land/p/moul/memo/v0) | — |
| [`p/moul/mygnoscan/v0`](p/moul/mygnoscan) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/mygnoscan/v0) | [✅](https://gno.land/p/moul/mygnoscan/v0) | — |
| [`p/moul/nestedpkg/v0`](p/moul/nestedpkg) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/nestedpkg/v0) | [✅](https://gno.land/p/moul/nestedpkg/v0) | — |
| [`p/moul/once/v0`](p/moul/once) 📦 | [🗄️](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/once/v0) | [🗄️](https://gno.land/p/moul/once/v0) | [src](https://github.com/gnolang/gno/tree/master/examples/gno.land/p/moul/once/v0) ≈ |
| [`p/moul/ownable/v0`](https://github.com/moul/gno-contracts/tree/d867ce001a6934a82c5e602c06e925829cf1bcbb/p/moul/ownable) 📦 🧊 | — | [✅](https://gno.land/p/moul/ownable/v0) | — |
| [`p/moul/pageable/v0`](p/moul/pageable) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/pageable/v0) | [✅](https://gno.land/p/moul/pageable/v0) | — |
| [`p/moul/pausable/v0`](p/moul/pausable) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/pausable/v0) | [✅](https://gno.land/p/moul/pausable/v0) | — |
| [`p/moul/pilot/v0`](p/moul/pilot) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/pilot/v0) | [✅](https://gno.land/p/moul/pilot/v0) | — |
| [`p/moul/printfdebugging/v0`](p/moul/printfdebugging) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/printfdebugging/v0) | [✅](https://gno.land/p/moul/printfdebugging/v0) | — |
| [`p/moul/reactions/v0`](p/moul/reactions) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/reactions/v0) | [✅](https://gno.land/p/moul/reactions/v0) | — |
| [`p/moul/realmpath/v0`](p/moul/realmpath) 📦 | [🗄️](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/realmpath/v0) | [🗄️](https://gno.land/p/moul/realmpath/v0) | [src](https://github.com/gnolang/gno/tree/master/examples/gno.land/p/moul/realmpath/v0) ≈ |
| [`p/moul/releases/v0`](p/moul/releases) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/releases/v0) | — | — |
| [`p/moul/safe/v0`](https://github.com/moul/gno-contracts/tree/d867ce001a6934a82c5e602c06e925829cf1bcbb/p/moul/safe) 📦 🧊 | — | [✅](https://gno.land/p/moul/safe/v0) | — |
| [`p/moul/svg/v0`](p/moul/svg) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/svg/v0) | [✅](https://gno.land/p/moul/svg/v0) | — |
| [`p/moul/template/v0`](https://github.com/moul/gno-contracts/tree/d867ce001a6934a82c5e602c06e925829cf1bcbb/p/moul/template) 📦 🧊 | — | [✅](https://gno.land/p/moul/template/v0) | — |
| [`p/moul/toolbox/v0`](p/moul/toolbox) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/toolbox/v0) | — | — |
| [`p/moul/txlink/v0`](p/moul/txlink) 📦 | [🗄️](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/txlink/v0) | [🗄️](https://gno.land/p/moul/txlink/v0) | [src](https://github.com/gnolang/gno/tree/master/examples/gno.land/p/moul/txlink/v0) ≈ |
| [`p/moul/typeutil/v0`](p/moul/typeutil) 📦 | [🗄️](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/typeutil/v0) | [🗄️](https://gno.land/p/moul/typeutil/v0) | [src](https://github.com/gnolang/gno/tree/master/examples/gno.land/p/moul/typeutil/v0) ≈ |
| [`p/moul/udao/v0`](https://github.com/moul/gno-contracts/tree/d867ce001a6934a82c5e602c06e925829cf1bcbb/p/moul/udao) 📦 🧊 | — | [✅](https://gno.land/p/moul/udao/v0) | — |
| [`p/moul/ulist/lplist/v0`](p/moul/ulist/lplist) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/ulist/lplist/v0) | [✅](https://gno.land/p/moul/ulist/lplist/v0) | — |
| [`p/moul/ulist/v0`](https://github.com/moul/gno-contracts/tree/f6d0693f5161db423c042a4fe7c78057593cff80/p/moul/ulist) 📦 🧊 | — | [🗄️](https://gno.land/p/moul/ulist/v0) | [src](https://github.com/gnolang/gno/tree/master/examples/gno.land/p/moul/ulist/v0) ≈ |
| [`p/moul/ulist/v1`](p/moul/ulist) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/ulist/v1) | [✅](https://gno.land/p/moul/ulist/v1) | — |
| [`p/moul/vendor/nt/ufmt/v2`](p/moul/vendor/nt/ufmt) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/vendor/nt/ufmt/v2) | [✅](https://gno.land/p/moul/vendor/nt/ufmt/v2) | — |
| [`p/moul/vesting/v0`](p/moul/vesting) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/vesting/v0) | [✅](https://gno.land/p/moul/vesting/v0) | — |
| [`p/moul/web25/v0`](p/moul/web25) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/web25/v0) | [✅](https://gno.land/p/moul/web25/v0) | — |
| [`p/moul/x/daily/ahocorasick/v0`](p/moul/x/daily/ahocorasick) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/ahocorasick/v0) | — | — |
| [`p/moul/x/daily/b58/v0`](p/moul/x/daily/b58) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/b58/v0) | [✅](https://gno.land/p/moul/x/daily/b58/v0) | — |
| [`p/moul/x/daily/base32/v0`](p/moul/x/daily/base32) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/base32/v0) | [✅](https://gno.land/p/moul/x/daily/base32/v0) | — |
| [`p/moul/x/daily/bech32/v0`](p/moul/x/daily/bech32) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/bech32/v0) | — | — |
| [`p/moul/x/daily/bellmanford/v0`](p/moul/x/daily/bellmanford) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/bellmanford/v0) | — | — |
| [`p/moul/x/daily/bencode/v0`](p/moul/x/daily/bencode) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/bencode/v0) | — | — |
| [`p/moul/x/daily/bidimap/v0`](p/moul/x/daily/bidimap) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/bidimap/v0) | [✅](https://gno.land/p/moul/x/daily/bidimap/v0) | — |
| [`p/moul/x/daily/bitset/v0`](p/moul/x/daily/bitset) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/bitset/v0) | [✅](https://gno.land/p/moul/x/daily/bitset/v0) | — |
| [`p/moul/x/daily/cliffvesting/v0`](https://github.com/moul/gno-contracts/tree/d9879cdf25236a55f92c93fbb523faad01c1e7ae/p/moul/x/daily/cliffvesting) 📦 🧊 | — | [✅](https://gno.land/p/moul/x/daily/cliffvesting/v0) | — |
| [`p/moul/x/daily/cliffvesting/v1`](p/moul/x/daily/cliffvesting) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/cliffvesting/v1) | [✅](https://gno.land/p/moul/x/daily/cliffvesting/v1) | — |
| [`p/moul/x/daily/commitreveal/v0`](p/moul/x/daily/commitreveal) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/commitreveal/v0) | [✅](https://gno.land/p/moul/x/daily/commitreveal/v0) | — |
| [`p/moul/x/daily/countminsketch/v0`](p/moul/x/daily/countminsketch) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/countminsketch/v0) | [✅](https://gno.land/p/moul/x/daily/countminsketch/v0) | — |
| [`p/moul/x/daily/cowsay/v0`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/p/moul/x/daily/cowsay) 📦 🧊 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/cowsay/v0) | [✅](https://gno.land/p/moul/x/daily/cowsay/v0) | — |
| [`p/moul/x/daily/cowsay/v1`](p/moul/x/daily/cowsay) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/cowsay/v1) | — | — |
| [`p/moul/x/daily/crc32/v0`](p/moul/x/daily/crc32) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/crc32/v0) | [✅](https://gno.land/p/moul/x/daily/crc32/v0) | — |
| [`p/moul/x/daily/cron/v0`](p/moul/x/daily/cron) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/cron/v0) | — | — |
| [`p/moul/x/daily/dijkstra/v0`](p/moul/x/daily/dijkstra) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/dijkstra/v0) | — | — |
| [`p/moul/x/daily/disjointset/v0`](p/moul/x/daily/disjointset) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/disjointset/v0) | [✅](https://gno.land/p/moul/x/daily/disjointset/v0) | — |
| [`p/moul/x/daily/fenwick/v0`](p/moul/x/daily/fenwick) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/fenwick/v0) | [✅](https://gno.land/p/moul/x/daily/fenwick/v0) | — |
| [`p/moul/x/daily/flatmap/v0`](p/moul/x/daily/flatmap) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/flatmap/v0) | [✅](https://gno.land/p/moul/x/daily/flatmap/v0) | — |
| [`p/moul/x/daily/fraction/v0`](p/moul/x/daily/fraction) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/fraction/v0) | [✅](https://gno.land/p/moul/x/daily/fraction/v0) | — |
| [`p/moul/x/daily/geohash/v0`](p/moul/x/daily/geohash) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/geohash/v0) | — | — |
| [`p/moul/x/daily/glob/v0`](p/moul/x/daily/glob) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/glob/v0) | — | — |
| [`p/moul/x/daily/heap/v0`](p/moul/x/daily/heap) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/heap/v0) | [✅](https://gno.land/p/moul/x/daily/heap/v0) | — |
| [`p/moul/x/daily/hexdump/v0`](p/moul/x/daily/hexdump) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/hexdump/v0) | [✅](https://gno.land/p/moul/x/daily/hexdump/v0) | — |
| [`p/moul/x/daily/huffman/v0`](p/moul/x/daily/huffman) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/huffman/v0) | — | — |
| [`p/moul/x/daily/humanize/v0`](https://github.com/moul/gno-contracts/tree/96f8aef268ca00444bde83349a6d95c021cb71bf/p/moul/x/daily/humanize) 📦 🧊 | — | [✅](https://gno.land/p/moul/x/daily/humanize/v0) | — |
| [`p/moul/x/daily/humanize/v1`](p/moul/x/daily/humanize) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/humanize/v1) | [✅](https://gno.land/p/moul/x/daily/humanize/v1) | — |
| [`p/moul/x/daily/kmp/v0`](p/moul/x/daily/kmp) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/kmp/v0) | [✅](https://gno.land/p/moul/x/daily/kmp/v0) | — |
| [`p/moul/x/daily/levenshtein/v0`](p/moul/x/daily/levenshtein) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/levenshtein/v0) | [✅](https://gno.land/p/moul/x/daily/levenshtein/v0) | — |
| [`p/moul/x/daily/luhn/v0`](p/moul/x/daily/luhn) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/luhn/v0) | [✅](https://gno.land/p/moul/x/daily/luhn/v0) | — |
| [`p/moul/x/daily/markov/v0`](p/moul/x/daily/markov) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/markov/v0) | [✅](https://gno.land/p/moul/x/daily/markov/v0) | — |
| [`p/moul/x/daily/multiset/v0`](p/moul/x/daily/multiset) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/multiset/v0) | [✅](https://gno.land/p/moul/x/daily/multiset/v0) | — |
| [`p/moul/x/daily/murmur3/v0`](p/moul/x/daily/murmur3) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/murmur3/v0) | — | — |
| [`p/moul/x/daily/myersdiff/v0`](p/moul/x/daily/myersdiff) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/myersdiff/v0) | — | — |
| [`p/moul/x/daily/orderedmap/v0`](p/moul/x/daily/orderedmap) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/orderedmap/v0) | [✅](https://gno.land/p/moul/x/daily/orderedmap/v0) | — |
| [`p/moul/x/daily/piglatin/v0`](p/moul/x/daily/piglatin) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/piglatin/v0) | [✅](https://gno.land/p/moul/x/daily/piglatin/v0) | — |
| [`p/moul/x/daily/pullpayment/v0`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/p/moul/x/daily/pullpayment) 📦 🧊 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/pullpayment/v0) | [✅](https://gno.land/p/moul/x/daily/pullpayment/v0) | — |
| [`p/moul/x/daily/pullpayment/v1`](p/moul/x/daily/pullpayment) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/pullpayment/v1) | — | — |
| [`p/moul/x/daily/ratelimit/v0`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/p/moul/x/daily/ratelimit) 📦 🧊 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/ratelimit/v0) | [✅](https://gno.land/p/moul/x/daily/ratelimit/v0) | — |
| [`p/moul/x/daily/ratelimit/v1`](p/moul/x/daily/ratelimit) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/ratelimit/v1) | — | — |
| [`p/moul/x/daily/ringbuffer/v0`](p/moul/x/daily/ringbuffer) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/ringbuffer/v0) | [✅](https://gno.land/p/moul/x/daily/ringbuffer/v0) | — |
| [`p/moul/x/daily/rle/v0`](p/moul/x/daily/rle) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/rle/v0) | [✅](https://gno.land/p/moul/x/daily/rle/v0) | — |
| [`p/moul/x/daily/romannum/v0`](p/moul/x/daily/romannum) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/romannum/v0) | [✅](https://gno.land/p/moul/x/daily/romannum/v0) | — |
| [`p/moul/x/daily/rot13/v0`](p/moul/x/daily/rot13) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/rot13/v0) | [✅](https://gno.land/p/moul/x/daily/rot13/v0) | — |
| [`p/moul/x/daily/rps/v0`](p/moul/x/daily/rps) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/rps/v0) | — | — |
| [`p/moul/x/daily/semver/v0`](p/moul/x/daily/semver) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/semver/v0) | [✅](https://gno.land/p/moul/x/daily/semver/v0) | — |
| [`p/moul/x/daily/sha1/v0`](p/moul/x/daily/sha1) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/sha1/v0) | — | — |
| [`p/moul/x/daily/shuntingyard/v0`](p/moul/x/daily/shuntingyard) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/shuntingyard/v0) | — | — |
| [`p/moul/x/daily/sieve/v0`](p/moul/x/daily/sieve) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/sieve/v0) | [✅](https://gno.land/p/moul/x/daily/sieve/v0) | — |
| [`p/moul/x/daily/soundex/v0`](p/moul/x/daily/soundex) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/soundex/v0) | [✅](https://gno.land/p/moul/x/daily/soundex/v0) | — |
| [`p/moul/x/daily/sparkline/v0`](p/moul/x/daily/sparkline) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/sparkline/v0) | [✅](https://gno.land/p/moul/x/daily/sparkline/v0) | — |
| [`p/moul/x/daily/toposort/v0`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/p/moul/x/daily/toposort) 📦 🧊 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/toposort/v0) | [✅](https://gno.land/p/moul/x/daily/toposort/v0) | — |
| [`p/moul/x/daily/toposort/v1`](p/moul/x/daily/toposort) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/toposort/v1) | — | — |
| [`p/moul/x/daily/trie/v0`](p/moul/x/daily/trie) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/trie/v0) | [✅](https://gno.land/p/moul/x/daily/trie/v0) | — |
| [`p/moul/x/daily/varint/v0`](p/moul/x/daily/varint) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/varint/v0) | — | — |
| [`p/moul/x/envelope/v0`](p/moul/x/envelope) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/envelope/v0) | [✅](https://gno.land/p/moul/x/envelope/v0) | — |
| [`p/moul/x/framelab/v0`](p/moul/x/framelab) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/framelab/v0) | [✅](https://gno.land/p/moul/x/framelab/v0) | — |
| [`p/moul/x/games/accrual/v0`](p/moul/x/games/accrual) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/games/accrual/v0) | [✅](https://gno.land/p/moul/x/games/accrual/v0) | — |
| [`p/moul/x/games/clock/v0`](p/moul/x/games/clock) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/games/clock/v0) | [✅](https://gno.land/p/moul/x/games/clock/v0) | — |
| [`p/moul/x/games/prorata/v0`](p/moul/x/games/prorata) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/games/prorata/v0) | [✅](https://gno.land/p/moul/x/games/prorata/v0) | — |
| [`p/moul/x/grc20wrap/v0`](p/moul/x/grc20wrap) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/grc20wrap/v0) | [✅](https://gno.land/p/moul/x/grc20wrap/v0) | — |
| [`p/moul/x/merkle/v0`](p/moul/x/merkle) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/merkle/v0) | [✅](https://gno.land/p/moul/x/merkle/v0) | — |
| [`p/moul/x/mmr/v0`](p/moul/x/mmr) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/mmr/v0) | [✅](https://gno.land/p/moul/x/mmr/v0) | — |
| [`p/moul/x/pair/v0`](p/moul/x/pair) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/pair/v0) | [✅](https://gno.land/p/moul/x/pair/v0) | — |
| [`p/moul/x/plan9/memfs/v0`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/p/moul/x/plan9/memfs) 📦 🧊 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/plan9/memfs/v0) | [✅](https://gno.land/p/moul/x/plan9/memfs/v0) | — |
| [`p/moul/x/plan9/memfs/v1`](p/moul/x/plan9/memfs) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/plan9/memfs/v1) | — | — |
| [`p/moul/x/plan9/ninep/v0`](p/moul/x/plan9/ninep) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/plan9/ninep/v0) | [✅](https://gno.land/p/moul/x/plan9/ninep/v0) | — |
| [`p/moul/x/plan9/ns/v0`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/p/moul/x/plan9/ns) 📦 🧊 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/plan9/ns/v0) | [✅](https://gno.land/p/moul/x/plan9/ns/v0) | — |
| [`p/moul/x/plan9/ns/v1`](p/moul/x/plan9/ns) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/plan9/ns/v1) | — | — |
| [`p/moul/x/plan9/rc/v0`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/p/moul/x/plan9/rc) 📦 🧊 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/plan9/rc/v0) | [✅](https://gno.land/p/moul/x/plan9/rc/v0) | — |
| [`p/moul/x/plan9/rc/v1`](p/moul/x/plan9/rc) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/plan9/rc/v1) | — | — |
| [`p/moul/x/plan9/synfs/v0`](p/moul/x/plan9/synfs) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/plan9/synfs/v0) | [✅](https://gno.land/p/moul/x/plan9/synfs/v0) | — |
| [`p/moul/x/social/coin/v0`](p/moul/x/social/coin) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/social/coin/v0) | [✅](https://gno.land/p/moul/x/social/coin/v0) | — |
| [`p/moul/x/social/crew/v0`](p/moul/x/social/crew) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/social/crew/v0) | [✅](https://gno.land/p/moul/x/social/crew/v0) | — |
| [`p/moul/x/social/curated/v0`](p/moul/x/social/curated) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/social/curated/v0) | [✅](https://gno.land/p/moul/x/social/curated/v0) | — |
| [`p/moul/x/social/patron/v0`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/p/moul/x/social/patron) 📦 🧊 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/social/patron/v0) | [✅](https://gno.land/p/moul/x/social/patron/v0) | — |
| [`p/moul/x/social/patron/v1`](p/moul/x/social/patron) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/social/patron/v1) | — | — |
| [`p/moul/x/social/threads/v0`](p/moul/x/social/threads) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/social/threads/v0) | [✅](https://gno.land/p/moul/x/social/threads/v0) | — |
| [`p/moul/x/social/vouch/v0`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/p/moul/x/social/vouch) 📦 🧊 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/social/vouch/v0) | [✅](https://gno.land/p/moul/x/social/vouch/v0) | — |
| [`p/moul/x/social/vouch/v1`](p/moul/x/social/vouch) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/social/vouch/v1) | — | — |
| [`p/moul/x/storagecost/v0`](https://github.com/moul/gno-contracts/tree/96f8aef268ca00444bde83349a6d95c021cb71bf/p/moul/x/storagecost) 📦 🧊 | — | [✅](https://gno.land/p/moul/x/storagecost/v0) | — |
| [`p/moul/x/storagecost/v1`](p/moul/x/storagecost) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/storagecost/v1) | [✅](https://gno.land/p/moul/x/storagecost/v1) | — |
| [`p/moul/x/vm/bf/v0`](p/moul/x/vm/bf) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/vm/bf/v0) | [✅](https://gno.land/p/moul/x/vm/bf/v0) | — |
| [`p/moul/x/vm/riscv/v0`](p/moul/x/vm/riscv) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/vm/riscv/v0) | [✅](https://gno.land/p/moul/x/vm/riscv/v0) | — |
| [`p/moul/x/vm/vmkit/v0`](p/moul/x/vm/vmkit) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/vm/vmkit/v0) | [✅](https://gno.land/p/moul/x/vm/vmkit/v0) | — |
| [`p/moul/x/wesh/v0`](p/moul/x/wesh) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/wesh/v0) | [✅](https://gno.land/p/moul/x/wesh/v0) | — |
| [`p/moul/x/wiki/v0`](p/moul/x/wiki) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/wiki/v0) | [✅](https://gno.land/p/moul/x/wiki/v0) | — |
| [`p/moul/xdao/v0`](https://github.com/moul/gno-contracts/tree/d867ce001a6934a82c5e602c06e925829cf1bcbb/p/moul/xdao) 📦 🧊 | — | [✅](https://gno.land/p/moul/xdao/v0) | — |
| [`p/moul/xmath/v0`](https://github.com/moul/gno-contracts/tree/3d9206ae5f4656e8c33bb775fd349fb656ff9c07/p/moul/xmath) 📦 🧊 | — | [✅](https://gno.land/p/moul/xmath/v0) | — |
| [`p/moul/xmath/v1`](p/moul/xmath) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/xmath/v1) | [✅](https://gno.land/p/moul/xmath/v1) | — |
| [`p/moul/zones/v0`](p/moul/zones) 📦 | [✅](https://onyx.testnets.gno.land/p/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/zones/v0) | [✅](https://gno.land/p/moul/zones/v0) | — |
| [`r/moul/advent/v0`](https://github.com/moul/gno-contracts/tree/02a3d6ed89523a6cfe9e47cd7fb9f3e3c4f2fc8a/r/moul/advent) 🏛️ 🧊 | [✅](https://onyx.testnets.gno.land/r/g1f4k94fjje9tpeekkrnyv2qc7stwxdqp9vcfjg8/advent/v0) | — | — |
| [`r/moul/advent/v1`](https://github.com/moul/gno-contracts/tree/fe1b26fdd1b05327bbd5a2ceb2286bec00656fee/r/moul/advent) 🏛️ 🧊 | [✅](https://onyx.testnets.gno.land/r/g1f4k94fjje9tpeekkrnyv2qc7stwxdqp9vcfjg8/advent/v1) | — | — |
| [`r/moul/advent/v2`](https://github.com/moul/gno-contracts/tree/1bcfd36b97cb353b92fc00160352ba46e6cfbfc6/r/moul/advent) 🏛️ 🧊 | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/advent/v2) | — | — |
| [`r/moul/advent/v3`](r/moul/advent) 🏛️ | — | — | — |
| [`r/moul/affinity/examples/events/v0`](r/moul/affinity/examples/events) 🏛️ | — | — | — |
| [`r/moul/affinity/examples/iface/v0`](r/moul/affinity/examples/iface) 🏛️ | — | — | — |
| [`r/moul/affinity/examples/reader/v0`](r/moul/affinity/examples/reader) 🏛️ | — | — | — |
| [`r/moul/affinity/examples/scoped/v0`](r/moul/affinity/examples/scoped) 🏛️ | — | — | — |
| [`r/moul/affinity/examples/snapshot/v0`](r/moul/affinity/examples/snapshot) 🏛️ | — | — | — |
| [`r/moul/affinity/examples/teams/v0`](r/moul/affinity/examples/teams) 🏛️ | — | — | — |
| [`r/moul/affinity/gen1/v0`](r/moul/affinity/gen1) 🏛️ | — | — | — |
| [`r/moul/affinity/gen2/v0`](r/moul/affinity/gen2) 🏛️ | — | — | — |
| [`r/moul/agents/capwallet/v0`](r/moul/agents/capwallet) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/agents/capwallet/v0) | [✅](https://gno.land/r/moul/agents/capwallet/v0) | — |
| [`r/moul/agents/gnomem/v0`](r/moul/agents/gnomem) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/agents/gnomem/v0) | [✅](https://gno.land/r/moul/agents/gnomem/v0) | — |
| [`r/moul/agents/jury/v0`](r/moul/agents/jury) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/agents/jury/v0) | [✅](https://gno.land/r/moul/agents/jury/v0) | — |
| [`r/moul/agents/maintainer/v0`](r/moul/agents/maintainer) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/agents/maintainer/v0) | [✅](https://gno.land/r/moul/agents/maintainer/v0) | — |
| [`r/moul/agents/passport/v0`](r/moul/agents/passport) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/agents/passport/v0) | [✅](https://gno.land/r/moul/agents/passport/v0) | — |
| [`r/moul/agents/receipt/v0`](r/moul/agents/receipt) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/agents/receipt/v0) | [✅](https://gno.land/r/moul/agents/receipt/v0) | — |
| [`r/moul/agents/relay/v0`](r/moul/agents/relay) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/agents/relay/v0) | [✅](https://gno.land/r/moul/agents/relay/v0) | — |
| [`r/moul/blog`](r/moul/blog) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/blog) | [✅](https://gno.land/r/moul/blog) | — |
| [`r/moul/config/v0`](https://github.com/moul/gno-contracts/tree/bd1ff5de0053958282ac81f08ed8bfcb2081982c/r/moul/config) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/config/v0) | — |
| [`r/moul/config/v1`](r/moul/config) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/config/v1) | [✅](https://gno.land/r/moul/config/v1) | — |
| [`r/moul/demo/args/v0`](r/moul/demo/args) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/demo/args/v0) | [✅](https://gno.land/r/moul/demo/args/v0) | — |
| [`r/moul/demo/data/v0`](r/moul/demo/data) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/demo/data/v0) | [✅](https://gno.land/r/moul/demo/data/v0) | — |
| [`r/moul/demo/gnoface/v0`](r/moul/demo/gnoface) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/demo/gnoface/v0) | [✅](https://gno.land/r/moul/demo/gnoface/v0) | — |
| [`r/moul/demo/grc20/v0`](r/moul/demo/grc20) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/demo/grc20/v0) | [✅](https://gno.land/r/moul/demo/grc20/v0) | — |
| [`r/moul/demo/hello/v0`](r/moul/demo/hello) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/demo/hello/v0) | [✅](https://gno.land/r/moul/demo/hello/v0) | — |
| [`r/moul/demo/importdemo/v0`](r/moul/demo/importdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/demo/importdemo/v0) | [✅](https://gno.land/r/moul/demo/importdemo/v0) | — |
| [`r/moul/demo/microposts/v0`](r/moul/demo/microposts) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/demo/microposts/v0) | [✅](https://gno.land/r/moul/demo/microposts/v0) | — |
| [`r/moul/demo/millipede/v0`](r/moul/demo/millipede) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/demo/millipede/v0) | [✅](https://gno.land/r/moul/demo/millipede/v0) | — |
| [`r/moul/demo/render/v0`](https://github.com/moul/gno-contracts/tree/d1b0e4d7db74bfc19a72230919f7c3d310c56adc/r/moul/demo/render) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/demo/render/v0) | — |
| [`r/moul/demo/render/v1`](r/moul/demo/render) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/demo/render/v1) | — | — |
| [`r/moul/demo/vault/v0`](r/moul/demo/vault) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/demo/vault/v0) | [✅](https://gno.land/r/moul/demo/vault/v0) | — |
| [`r/moul/demo/wikicoin/v0`](r/moul/demo/wikicoin) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/demo/wikicoin/v0) | [✅](https://gno.land/r/moul/demo/wikicoin/v0) | — |
| [`r/moul/faucet/v0`](https://github.com/moul/gno-contracts/tree/a04bb0d9caf27fb01fe37c64629ce8c8ae4a77cf/r/moul/faucet) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/faucet/v0) | — |
| [`r/moul/faucet/v1`](r/moul/faucet) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/faucet/v1) | [✅](https://gno.land/r/moul/faucet/v1) | — |
| [`r/moul/forge/v0`](r/moul/forge) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/forge/v0) | [✅](https://gno.land/r/moul/forge/v0) | — |
| [`r/moul/gallery/v0`](r/moul/gallery) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/gallery/v0) | [✅](https://gno.land/r/moul/gallery/v0) | — |
| [`r/moul/gnopm/registry/v0`](r/moul/gnopm/registry) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/gnopm/registry/v0) | [✅](https://gno.land/r/moul/gnopm/registry/v0) | — |
| [`r/moul/gns/v0`](r/moul/gns) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/gns/v0) | [✅](https://gno.land/r/moul/gns/v0) | — |
| [`r/moul/grant/v0`](r/moul/grant) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/grant/v0) | [✅](https://gno.land/r/moul/grant/v0) | — |
| [`r/moul/hello/v0`](r/moul/hello) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/hello/v0) | [✅](https://gno.land/r/moul/hello/v0) | — |
| [`r/moul/home`](r/moul/home) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/home) | [✅](https://gno.land/r/moul/home) | — |
| [`r/moul/home/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/home) 🏛️ 🧊 | — | — | — |
| [`r/moul/outfmt/v0`](r/moul/outfmt) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/outfmt/v0) | [✅](https://gno.land/r/moul/outfmt/v0) | — |
| [`r/moul/pilot/v0`](r/moul/pilot) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/pilot/v0) | [✅](https://gno.land/r/moul/pilot/v0) | — |
| [`r/moul/present/v0`](r/moul/present) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/present/v0) | [✅](https://gno.land/r/moul/present/v0) | — |
| [`r/moul/reactions/v0`](r/moul/reactions) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/reactions/v0) | [✅](https://gno.land/r/moul/reactions/v0) | — |
| [`r/moul/releases/v0`](r/moul/releases) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/releases/v0) | — | — |
| [`r/moul/sapin/v0`](r/moul/sapin) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/sapin/v0) | [✅](https://gno.land/r/moul/sapin/v0) | — |
| [`r/moul/toolbox`](r/moul/toolbox) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/toolbox) | — | — |
| [`r/moul/toolbox/usernames`](r/moul/toolbox/usernames) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/toolbox/usernames) | — | — |
| [`r/moul/vesting/v0`](r/moul/vesting) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/vesting/v0) | [✅](https://gno.land/r/moul/vesting/v0) | — |
| [`r/moul/wrapping/v0`](r/moul/wrapping) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1f4k94fjje9tpeekkrnyv2qc7stwxdqp9vcfjg8/wrapping/v0) | — | — |
| [`r/moul/x/across/v0`](r/moul/x/across) 🏛️ | — | [✅](https://gno.land/r/moul/x/across/v0) | — |
| [`r/moul/x/allinone/devtools/v0`](r/moul/x/allinone/devtools) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/allinone/devtools/v0) | [✅](https://gno.land/r/moul/x/allinone/devtools/v0) | — |
| [`r/moul/x/allinone/textlab/v0`](r/moul/x/allinone/textlab) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/allinone/textlab/v0) | [✅](https://gno.land/r/moul/x/allinone/textlab/v0) | — |
| [`r/moul/x/amm/v0`](r/moul/x/amm) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/amm/v0) | [✅](https://gno.land/r/moul/x/amm/v0) | — |
| [`r/moul/x/compact/v0`](r/moul/x/compact) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/compact/v0) | [✅](https://gno.land/r/moul/x/compact/v0) | — |
| [`r/moul/x/daily/ahocorasickdemo/v0`](r/moul/x/daily/ahocorasickdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/ahocorasickdemo/v0) | — | — |
| [`r/moul/x/daily/asciiart/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/asciiart) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/asciiart/v0) | — |
| [`r/moul/x/daily/asciiart/v1`](r/moul/x/daily/asciiart) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/asciiart/v1) | [✅](https://gno.land/r/moul/x/daily/asciiart/v1) | — |
| [`r/moul/x/daily/b58demo/v0`](r/moul/x/daily/b58demo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/b58demo/v0) | [✅](https://gno.land/r/moul/x/daily/b58demo/v0) | — |
| [`r/moul/x/daily/ballot/v0`](r/moul/x/daily/ballot) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/ballot/v0) | [✅](https://gno.land/r/moul/x/daily/ballot/v0) | — |
| [`r/moul/x/daily/base32demo/v0`](https://github.com/moul/gno-contracts/tree/d1b0e4d7db74bfc19a72230919f7c3d310c56adc/r/moul/x/daily/base32demo) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/base32demo/v0) | — |
| [`r/moul/x/daily/base32demo/v1`](r/moul/x/daily/base32demo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/base32demo/v1) | — | — |
| [`r/moul/x/daily/bech32demo/v0`](r/moul/x/daily/bech32demo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/bech32demo/v0) | — | — |
| [`r/moul/x/daily/bellmanforddemo/v0`](r/moul/x/daily/bellmanforddemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/bellmanforddemo/v0) | — | — |
| [`r/moul/x/daily/bencodedemo/v0`](r/moul/x/daily/bencodedemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/bencodedemo/v0) | — | — |
| [`r/moul/x/daily/bidimapdemo/v0`](r/moul/x/daily/bidimapdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/bidimapdemo/v0) | [✅](https://gno.land/r/moul/x/daily/bidimapdemo/v0) | — |
| [`r/moul/x/daily/bitsetdemo/v0`](r/moul/x/daily/bitsetdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/bitsetdemo/v0) | [✅](https://gno.land/r/moul/x/daily/bitsetdemo/v0) | — |
| [`r/moul/x/daily/blog/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/blog) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/blog/v0) | — |
| [`r/moul/x/daily/blog/v1`](r/moul/x/daily/blog) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/blog/v1) | [✅](https://gno.land/r/moul/x/daily/blog/v1) | — |
| [`r/moul/x/daily/bloomfilter/v0`](r/moul/x/daily/bloomfilter) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/bloomfilter/v0) | [✅](https://gno.land/r/moul/x/daily/bloomfilter/v0) | — |
| [`r/moul/x/daily/bullscows/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/bullscows) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/bullscows/v0) | — |
| [`r/moul/x/daily/bullscows/v1`](r/moul/x/daily/bullscows) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/bullscows/v1) | [✅](https://gno.land/r/moul/x/daily/bullscows/v1) | — |
| [`r/moul/x/daily/calc/v0`](r/moul/x/daily/calc) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/calc/v0) | [✅](https://gno.land/r/moul/x/daily/calc/v0) | — |
| [`r/moul/x/daily/cliffvestingdemo/v0`](https://github.com/moul/gno-contracts/tree/d9879cdf25236a55f92c93fbb523faad01c1e7ae/r/moul/x/daily/cliffvestingdemo) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/cliffvestingdemo/v0) | — |
| [`r/moul/x/daily/cliffvestingdemo/v1`](r/moul/x/daily/cliffvestingdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/cliffvestingdemo/v1) | [✅](https://gno.land/r/moul/x/daily/cliffvestingdemo/v1) | — |
| [`r/moul/x/daily/closestguess/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/closestguess) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/closestguess/v0) | — |
| [`r/moul/x/daily/closestguess/v1`](r/moul/x/daily/closestguess) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/closestguess/v1) | [✅](https://gno.land/r/moul/x/daily/closestguess/v1) | — |
| [`r/moul/x/daily/coinflipduel/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/coinflipduel) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/coinflipduel/v0) | — |
| [`r/moul/x/daily/coinflipduel/v1`](r/moul/x/daily/coinflipduel) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/coinflipduel/v1) | [✅](https://gno.land/r/moul/x/daily/coinflipduel/v1) | — |
| [`r/moul/x/daily/collatz/v0`](https://github.com/moul/gno-contracts/tree/64ba64c0f83f22fcbb7c2f5887d4d5731462237d/r/moul/x/daily/collatz) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/collatz/v0) | — |
| [`r/moul/x/daily/collatz/v1`](r/moul/x/daily/collatz) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/collatz/v1) | [✅](https://gno.land/r/moul/x/daily/collatz/v1) | — |
| [`r/moul/x/daily/commitrevealdemo/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/commitrevealdemo) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/commitrevealdemo/v0) | — |
| [`r/moul/x/daily/commitrevealdemo/v1`](r/moul/x/daily/commitrevealdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/commitrevealdemo/v1) | [✅](https://gno.land/r/moul/x/daily/commitrevealdemo/v1) | — |
| [`r/moul/x/daily/connect4/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/connect4) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/connect4/v0) | — |
| [`r/moul/x/daily/connect4/v1`](r/moul/x/daily/connect4) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/connect4/v1) | [✅](https://gno.land/r/moul/x/daily/connect4/v1) | — |
| [`r/moul/x/daily/counter/v0`](r/moul/x/daily/counter) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/counter/v0) | [✅](https://gno.land/r/moul/x/daily/counter/v0) | — |
| [`r/moul/x/daily/countminsketchdemo/v0`](r/moul/x/daily/countminsketchdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/countminsketchdemo/v0) | [✅](https://gno.land/r/moul/x/daily/countminsketchdemo/v0) | — |
| [`r/moul/x/daily/cowsaydemo/v0`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/r/moul/x/daily/cowsaydemo) 🏛️ 🧊 | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/cowsaydemo/v0) | [✅](https://gno.land/r/moul/x/daily/cowsaydemo/v0) | — |
| [`r/moul/x/daily/cowsaydemo/v1`](r/moul/x/daily/cowsaydemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/cowsaydemo/v1) | — | — |
| [`r/moul/x/daily/crc32demo/v0`](https://github.com/moul/gno-contracts/tree/d1b0e4d7db74bfc19a72230919f7c3d310c56adc/r/moul/x/daily/crc32demo) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/crc32demo/v0) | — |
| [`r/moul/x/daily/crc32demo/v1`](r/moul/x/daily/crc32demo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/crc32demo/v1) | — | — |
| [`r/moul/x/daily/crondemo/v0`](r/moul/x/daily/crondemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/crondemo/v0) | — | — |
| [`r/moul/x/daily/crowdfund/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/crowdfund) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/crowdfund/v0) | — |
| [`r/moul/x/daily/crowdfund/v1`](r/moul/x/daily/crowdfund) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/crowdfund/v1) | [✅](https://gno.land/r/moul/x/daily/crowdfund/v1) | — |
| [`r/moul/x/daily/dice/v0`](r/moul/x/daily/dice) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/dice/v0) | [✅](https://gno.land/r/moul/x/daily/dice/v0) | — |
| [`r/moul/x/daily/dijkstrademo/v0`](r/moul/x/daily/dijkstrademo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/dijkstrademo/v0) | — | — |
| [`r/moul/x/daily/disjointsetdemo/v0`](r/moul/x/daily/disjointsetdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/disjointsetdemo/v0) | [✅](https://gno.land/r/moul/x/daily/disjointsetdemo/v0) | — |
| [`r/moul/x/daily/dutchauction/v0`](r/moul/x/daily/dutchauction) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/dutchauction/v0) | [✅](https://gno.land/r/moul/x/daily/dutchauction/v0) | — |
| [`r/moul/x/daily/eggling/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/eggling) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/eggling/v0) | — |
| [`r/moul/x/daily/eggling/v1`](r/moul/x/daily/eggling) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/eggling/v1) | [✅](https://gno.land/r/moul/x/daily/eggling/v1) | — |
| [`r/moul/x/daily/eightball/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/eightball) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/eightball/v0) | — |
| [`r/moul/x/daily/eightball/v1`](r/moul/x/daily/eightball) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/eightball/v1) | [✅](https://gno.land/r/moul/x/daily/eightball/v1) | — |
| [`r/moul/x/daily/englishauction/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/englishauction) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/englishauction/v0) | — |
| [`r/moul/x/daily/englishauction/v1`](r/moul/x/daily/englishauction) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/englishauction/v1) | [✅](https://gno.land/r/moul/x/daily/englishauction/v1) | — |
| [`r/moul/x/daily/erc1155/v0`](r/moul/x/daily/erc1155) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/erc1155/v0) | [✅](https://gno.land/r/moul/x/daily/erc1155/v0) | — |
| [`r/moul/x/daily/erc20/v0`](r/moul/x/daily/erc20) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/erc20/v0) | [✅](https://gno.land/r/moul/x/daily/erc20/v0) | — |
| [`r/moul/x/daily/erc721/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/erc721) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/erc721/v0) | — |
| [`r/moul/x/daily/erc721/v1`](r/moul/x/daily/erc721) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/erc721/v1) | [✅](https://gno.land/r/moul/x/daily/erc721/v1) | — |
| [`r/moul/x/daily/escrow/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/escrow) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/escrow/v0) | — |
| [`r/moul/x/daily/escrow/v1`](r/moul/x/daily/escrow) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/escrow/v1) | [✅](https://gno.land/r/moul/x/daily/escrow/v1) | — |
| [`r/moul/x/daily/faucet/v0`](r/moul/x/daily/faucet) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/faucet/v0) | [✅](https://gno.land/r/moul/x/daily/faucet/v0) | — |
| [`r/moul/x/daily/fenwickdemo/v0`](r/moul/x/daily/fenwickdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/fenwickdemo/v0) | [✅](https://gno.land/r/moul/x/daily/fenwickdemo/v0) | — |
| [`r/moul/x/daily/flatmapdemo/v0`](r/moul/x/daily/flatmapdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/flatmapdemo/v0) | [✅](https://gno.land/r/moul/x/daily/flatmapdemo/v0) | — |
| [`r/moul/x/daily/fractiondemo/v0`](r/moul/x/daily/fractiondemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/fractiondemo/v0) | [✅](https://gno.land/r/moul/x/daily/fractiondemo/v0) | — |
| [`r/moul/x/daily/geohashdemo/v0`](r/moul/x/daily/geohashdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/geohashdemo/v0) | — | — |
| [`r/moul/x/daily/globdemo/v0`](r/moul/x/daily/globdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/globdemo/v0) | — | — |
| [`r/moul/x/daily/governor/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/governor) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/governor/v0) | — |
| [`r/moul/x/daily/governor/v1`](r/moul/x/daily/governor) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/governor/v1) | [✅](https://gno.land/r/moul/x/daily/governor/v1) | — |
| [`r/moul/x/daily/guestbook/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/guestbook) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/guestbook/v0) | — |
| [`r/moul/x/daily/guestbook/v1`](r/moul/x/daily/guestbook) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/guestbook/v1) | [✅](https://gno.land/r/moul/x/daily/guestbook/v1) | — |
| [`r/moul/x/daily/handles/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/handles) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/handles/v0) | — |
| [`r/moul/x/daily/handles/v1`](r/moul/x/daily/handles) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/handles/v1) | [✅](https://gno.land/r/moul/x/daily/handles/v1) | — |
| [`r/moul/x/daily/hangman/v0`](r/moul/x/daily/hangman) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/hangman/v0) | [✅](https://gno.land/r/moul/x/daily/hangman/v0) | — |
| [`r/moul/x/daily/heapdemo/v0`](r/moul/x/daily/heapdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/heapdemo/v0) | [✅](https://gno.land/r/moul/x/daily/heapdemo/v0) | — |
| [`r/moul/x/daily/hexdumpdemo/v0`](r/moul/x/daily/hexdumpdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/hexdumpdemo/v0) | [✅](https://gno.land/r/moul/x/daily/hexdumpdemo/v0) | — |
| [`r/moul/x/daily/huffmandemo/v0`](r/moul/x/daily/huffmandemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/huffmandemo/v0) | — | — |
| [`r/moul/x/daily/humanizedemo/v0`](r/moul/x/daily/humanizedemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/humanizedemo/v0) | [✅](https://gno.land/r/moul/x/daily/humanizedemo/v0) | — |
| [`r/moul/x/daily/kingofdice/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/kingofdice) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/kingofdice/v0) | — |
| [`r/moul/x/daily/kingofdice/v1`](r/moul/x/daily/kingofdice) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/kingofdice/v1) | [✅](https://gno.land/r/moul/x/daily/kingofdice/v1) | — |
| [`r/moul/x/daily/kmpdemo/v0`](r/moul/x/daily/kmpdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/kmpdemo/v0) | [✅](https://gno.land/r/moul/x/daily/kmpdemo/v0) | — |
| [`r/moul/x/daily/kudos/v0`](r/moul/x/daily/kudos) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/kudos/v0) | [✅](https://gno.land/r/moul/x/daily/kudos/v0) | — |
| [`r/moul/x/daily/leaderboard/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/leaderboard) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/leaderboard/v0) | — |
| [`r/moul/x/daily/leaderboard/v1`](r/moul/x/daily/leaderboard) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/leaderboard/v1) | [✅](https://gno.land/r/moul/x/daily/leaderboard/v1) | — |
| [`r/moul/x/daily/levenshteindemo/v0`](https://github.com/moul/gno-contracts/tree/d1b0e4d7db74bfc19a72230919f7c3d310c56adc/r/moul/x/daily/levenshteindemo) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/levenshteindemo/v0) | — |
| [`r/moul/x/daily/levenshteindemo/v1`](r/moul/x/daily/levenshteindemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/levenshteindemo/v1) | — | — |
| [`r/moul/x/daily/life/v0`](r/moul/x/daily/life) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/life/v0) | [✅](https://gno.land/r/moul/x/daily/life/v0) | — |
| [`r/moul/x/daily/linktree/v0`](https://github.com/moul/gno-contracts/tree/64ba64c0f83f22fcbb7c2f5887d4d5731462237d/r/moul/x/daily/linktree) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/linktree/v0) | — |
| [`r/moul/x/daily/linktree/v1`](r/moul/x/daily/linktree) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/linktree/v1) | [✅](https://gno.land/r/moul/x/daily/linktree/v1) | — |
| [`r/moul/x/daily/lottery/v0`](r/moul/x/daily/lottery) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/lottery/v0) | [✅](https://gno.land/r/moul/x/daily/lottery/v0) | — |
| [`r/moul/x/daily/lru/v0`](r/moul/x/daily/lru) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/lru/v0) | [✅](https://gno.land/r/moul/x/daily/lru/v0) | — |
| [`r/moul/x/daily/luhndemo/v0`](https://github.com/moul/gno-contracts/tree/d1b0e4d7db74bfc19a72230919f7c3d310c56adc/r/moul/x/daily/luhndemo) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/luhndemo/v0) | — |
| [`r/moul/x/daily/luhndemo/v1`](r/moul/x/daily/luhndemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/luhndemo/v1) | — | — |
| [`r/moul/x/daily/markovdemo/v0`](r/moul/x/daily/markovdemo) 🏛️ | — | [✅](https://gno.land/r/moul/x/daily/markovdemo/v0) | — |
| [`r/moul/x/daily/memory/v0`](r/moul/x/daily/memory) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/memory/v0) | [✅](https://gno.land/r/moul/x/daily/memory/v0) | — |
| [`r/moul/x/daily/merkledrop/v0`](https://github.com/moul/gno-contracts/tree/5b5c3384dcdb1be75699cedb99e03d7be11e0312/r/moul/x/daily/merkledrop) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/merkledrop/v0) | — |
| [`r/moul/x/daily/merkledrop/v1`](r/moul/x/daily/merkledrop) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/merkledrop/v1) | [✅](https://gno.land/r/moul/x/daily/merkledrop/v1) | — |
| [`r/moul/x/daily/microblog/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/microblog) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/microblog/v0) | — |
| [`r/moul/x/daily/microblog/v1`](r/moul/x/daily/microblog) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/microblog/v1) | [✅](https://gno.land/r/moul/x/daily/microblog/v1) | — |
| [`r/moul/x/daily/moodstone/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/moodstone) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/moodstone/v0) | — |
| [`r/moul/x/daily/moodstone/v1`](r/moul/x/daily/moodstone) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/moodstone/v1) | [✅](https://gno.land/r/moul/x/daily/moodstone/v1) | — |
| [`r/moul/x/daily/multisetdemo/v0`](r/moul/x/daily/multisetdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/multisetdemo/v0) | [✅](https://gno.land/r/moul/x/daily/multisetdemo/v0) | — |
| [`r/moul/x/daily/multisig/v0`](r/moul/x/daily/multisig) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/multisig/v0) | [✅](https://gno.land/r/moul/x/daily/multisig/v0) | — |
| [`r/moul/x/daily/murmur3demo/v0`](r/moul/x/daily/murmur3demo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/murmur3demo/v0) | — | — |
| [`r/moul/x/daily/myersdiffdemo/v0`](r/moul/x/daily/myersdiffdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/myersdiffdemo/v0) | — | — |
| [`r/moul/x/daily/numguess/v0`](r/moul/x/daily/numguess) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/numguess/v0) | [✅](https://gno.land/r/moul/x/daily/numguess/v0) | — |
| [`r/moul/x/daily/orderedmapdemo/v0`](r/moul/x/daily/orderedmapdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/orderedmapdemo/v0) | [✅](https://gno.land/r/moul/x/daily/orderedmapdemo/v0) | — |
| [`r/moul/x/daily/piglatindemo/v0`](https://github.com/moul/gno-contracts/tree/d1b0e4d7db74bfc19a72230919f7c3d310c56adc/r/moul/x/daily/piglatindemo) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/piglatindemo/v0) | — |
| [`r/moul/x/daily/piglatindemo/v1`](r/moul/x/daily/piglatindemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/piglatindemo/v1) | — | — |
| [`r/moul/x/daily/pixelcanvas/v0`](r/moul/x/daily/pixelcanvas) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/pixelcanvas/v0) | [✅](https://gno.land/r/moul/x/daily/pixelcanvas/v0) | — |
| [`r/moul/x/daily/polls/v0`](https://github.com/moul/gno-contracts/tree/64ba64c0f83f22fcbb7c2f5887d4d5731462237d/r/moul/x/daily/polls) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/polls/v0) | — |
| [`r/moul/x/daily/polls/v1`](r/moul/x/daily/polls) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/polls/v1) | [✅](https://gno.land/r/moul/x/daily/polls/v1) | — |
| [`r/moul/x/daily/pullpaymentdemo/v0`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/r/moul/x/daily/pullpaymentdemo) 🏛️ 🧊 | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/pullpaymentdemo/v0) | [✅](https://gno.land/r/moul/x/daily/pullpaymentdemo/v0) | — |
| [`r/moul/x/daily/pullpaymentdemo/v1`](r/moul/x/daily/pullpaymentdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/pullpaymentdemo/v1) | — | — |
| [`r/moul/x/daily/quizstreak/v0`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/r/moul/x/daily/quizstreak) 🏛️ 🧊 | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/quizstreak/v0) | [✅](https://gno.land/r/moul/x/daily/quizstreak/v0) | — |
| [`r/moul/x/daily/quizstreak/v1`](r/moul/x/daily/quizstreak) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/quizstreak/v1) | — | — |
| [`r/moul/x/daily/quotes/v0`](r/moul/x/daily/quotes) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/quotes/v0) | [✅](https://gno.land/r/moul/x/daily/quotes/v0) | — |
| [`r/moul/x/daily/qvote/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/qvote) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/qvote/v0) | — |
| [`r/moul/x/daily/qvote/v1`](r/moul/x/daily/qvote) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/qvote/v1) | [✅](https://gno.land/r/moul/x/daily/qvote/v1) | — |
| [`r/moul/x/daily/ratelimitdemo/v0`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/r/moul/x/daily/ratelimitdemo) 🏛️ 🧊 | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/ratelimitdemo/v0) | [✅](https://gno.land/r/moul/x/daily/ratelimitdemo/v0) | — |
| [`r/moul/x/daily/ratelimitdemo/v1`](r/moul/x/daily/ratelimitdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/ratelimitdemo/v1) | — | — |
| [`r/moul/x/daily/reactions/v0`](r/moul/x/daily/reactions) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/reactions/v0) | [✅](https://gno.land/r/moul/x/daily/reactions/v0) | — |
| [`r/moul/x/daily/ringbufferdemo/v0`](r/moul/x/daily/ringbufferdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/ringbufferdemo/v0) | [✅](https://gno.land/r/moul/x/daily/ringbufferdemo/v0) | — |
| [`r/moul/x/daily/ringlog/v0`](r/moul/x/daily/ringlog) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/ringlog/v0) | [✅](https://gno.land/r/moul/x/daily/ringlog/v0) | — |
| [`r/moul/x/daily/rledemo/v0`](https://github.com/moul/gno-contracts/tree/d1b0e4d7db74bfc19a72230919f7c3d310c56adc/r/moul/x/daily/rledemo) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/rledemo/v0) | — |
| [`r/moul/x/daily/rledemo/v1`](r/moul/x/daily/rledemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/rledemo/v1) | — | — |
| [`r/moul/x/daily/romannumdemo/v0`](r/moul/x/daily/romannumdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/romannumdemo/v0) | [✅](https://gno.land/r/moul/x/daily/romannumdemo/v0) | — |
| [`r/moul/x/daily/rot13demo/v0`](r/moul/x/daily/rot13demo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/rot13demo/v0) | [✅](https://gno.land/r/moul/x/daily/rot13demo/v0) | — |
| [`r/moul/x/daily/rpgroom/v0`](r/moul/x/daily/rpgroom) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/rpgroom/v0) | [✅](https://gno.land/r/moul/x/daily/rpgroom/v0) | — |
| [`r/moul/x/daily/rps/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/rps) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/rps/v0) | — |
| [`r/moul/x/daily/rps/v1`](r/moul/x/daily/rps) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/rps/v1) | [✅](https://gno.land/r/moul/x/daily/rps/v1) | — |
| [`r/moul/x/daily/rpsduel/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/rpsduel) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/rpsduel/v0) | — |
| [`r/moul/x/daily/rpsduel/v1`](r/moul/x/daily/rpsduel) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/rpsduel/v1) | [✅](https://gno.land/r/moul/x/daily/rpsduel/v1) | — |
| [`r/moul/x/daily/rpsmatch/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/rpsmatch) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/rpsmatch/v0) | — |
| [`r/moul/x/daily/rpsmatch/v1`](r/moul/x/daily/rpsmatch) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/rpsmatch/v1) | [✅](https://gno.land/r/moul/x/daily/rpsmatch/v1) | — |
| [`r/moul/x/daily/rpsoracle/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/rpsoracle) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/rpsoracle/v0) | — |
| [`r/moul/x/daily/rpsoracle/v1`](r/moul/x/daily/rpsoracle) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/rpsoracle/v1) | [✅](https://gno.land/r/moul/x/daily/rpsoracle/v1) | — |
| [`r/moul/x/daily/semverdemo/v0`](r/moul/x/daily/semverdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/semverdemo/v0) | [✅](https://gno.land/r/moul/x/daily/semverdemo/v0) | — |
| [`r/moul/x/daily/sha1demo/v0`](r/moul/x/daily/sha1demo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/sha1demo/v0) | — | — |
| [`r/moul/x/daily/shuntingyarddemo/v0`](r/moul/x/daily/shuntingyarddemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/shuntingyarddemo/v0) | — | — |
| [`r/moul/x/daily/sievedemo/v0`](r/moul/x/daily/sievedemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/sievedemo/v0) | [✅](https://gno.land/r/moul/x/daily/sievedemo/v0) | — |
| [`r/moul/x/daily/soundexdemo/v0`](https://github.com/moul/gno-contracts/tree/d1b0e4d7db74bfc19a72230919f7c3d310c56adc/r/moul/x/daily/soundexdemo) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/soundexdemo/v0) | — |
| [`r/moul/x/daily/soundexdemo/v1`](r/moul/x/daily/soundexdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/soundexdemo/v1) | — | — |
| [`r/moul/x/daily/sparklinedemo/v0`](r/moul/x/daily/sparklinedemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/sparklinedemo/v0) | [✅](https://gno.land/r/moul/x/daily/sparklinedemo/v0) | — |
| [`r/moul/x/daily/splitter/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/splitter) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/splitter/v0) | — |
| [`r/moul/x/daily/splitter/v1`](r/moul/x/daily/splitter) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/splitter/v1) | [✅](https://gno.land/r/moul/x/daily/splitter/v1) | — |
| [`r/moul/x/daily/stack/v0`](r/moul/x/daily/stack) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/stack/v0) | [✅](https://gno.land/r/moul/x/daily/stack/v0) | — |
| [`r/moul/x/daily/staking/v0`](r/moul/x/daily/staking) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/staking/v0) | [✅](https://gno.land/r/moul/x/daily/staking/v0) | — |
| [`r/moul/x/daily/streak/v0`](https://github.com/moul/gno-contracts/tree/d1b0e4d7db74bfc19a72230919f7c3d310c56adc/r/moul/x/daily/streak) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/streak/v0) | — |
| [`r/moul/x/daily/streak/v1`](r/moul/x/daily/streak) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/streak/v1) | — | — |
| [`r/moul/x/daily/streaks/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/streaks) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/streaks/v0) | — |
| [`r/moul/x/daily/streaks/v1`](r/moul/x/daily/streaks) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/streaks/v1) | [✅](https://gno.land/r/moul/x/daily/streaks/v1) | — |
| [`r/moul/x/daily/tamagotchi/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/tamagotchi) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/tamagotchi/v0) | — |
| [`r/moul/x/daily/tamagotchi/v1`](r/moul/x/daily/tamagotchi) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/tamagotchi/v1) | [✅](https://gno.land/r/moul/x/daily/tamagotchi/v1) | — |
| [`r/moul/x/daily/tictactoe/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/tictactoe) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/tictactoe/v0) | — |
| [`r/moul/x/daily/tictactoe/v1`](r/moul/x/daily/tictactoe) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/tictactoe/v1) | [✅](https://gno.land/r/moul/x/daily/tictactoe/v1) | — |
| [`r/moul/x/daily/timecapsule/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/timecapsule) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/timecapsule/v0) | — |
| [`r/moul/x/daily/timecapsule/v1`](r/moul/x/daily/timecapsule) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/timecapsule/v1) | [✅](https://gno.land/r/moul/x/daily/timecapsule/v1) | — |
| [`r/moul/x/daily/timelock/v0`](r/moul/x/daily/timelock) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/timelock/v0) | [✅](https://gno.land/r/moul/x/daily/timelock/v0) | — |
| [`r/moul/x/daily/tipjar/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/tipjar) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/tipjar/v0) | — |
| [`r/moul/x/daily/tipjar/v1`](r/moul/x/daily/tipjar) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/tipjar/v1) | [✅](https://gno.land/r/moul/x/daily/tipjar/v1) | — |
| [`r/moul/x/daily/todos/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/todos) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/todos/v0) | — |
| [`r/moul/x/daily/todos/v1`](r/moul/x/daily/todos) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/todos/v1) | [✅](https://gno.land/r/moul/x/daily/todos/v1) | — |
| [`r/moul/x/daily/toposortdemo/v0`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/r/moul/x/daily/toposortdemo) 🏛️ 🧊 | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/toposortdemo/v0) | [✅](https://gno.land/r/moul/x/daily/toposortdemo/v0) | — |
| [`r/moul/x/daily/toposortdemo/v1`](r/moul/x/daily/toposortdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/toposortdemo/v1) | — | — |
| [`r/moul/x/daily/triedemo/v0`](https://github.com/moul/gno-contracts/tree/d1b0e4d7db74bfc19a72230919f7c3d310c56adc/r/moul/x/daily/triedemo) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/triedemo/v0) | — |
| [`r/moul/x/daily/triedemo/v1`](r/moul/x/daily/triedemo) 🏛️ | — | — | — |
| [`r/moul/x/daily/trivia/v0`](r/moul/x/daily/trivia) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/trivia/v0) | [✅](https://gno.land/r/moul/x/daily/trivia/v0) | — |
| [`r/moul/x/daily/urlshort/v0`](https://github.com/moul/gno-contracts/tree/4f2df83869b80470eb81c48a82fdbe82256b8113/r/moul/x/daily/urlshort) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/urlshort/v0) | — |
| [`r/moul/x/daily/urlshort/v1`](r/moul/x/daily/urlshort) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/urlshort/v1) | [✅](https://gno.land/r/moul/x/daily/urlshort/v1) | — |
| [`r/moul/x/daily/varintdemo/v0`](r/moul/x/daily/varintdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/varintdemo/v0) | — | — |
| [`r/moul/x/daily/vault/v0`](https://github.com/moul/gno-contracts/tree/64ba64c0f83f22fcbb7c2f5887d4d5731462237d/r/moul/x/daily/vault) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/daily/vault/v0) | — |
| [`r/moul/x/daily/vault/v1`](r/moul/x/daily/vault) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/vault/v1) | [✅](https://gno.land/r/moul/x/daily/vault/v1) | — |
| [`r/moul/x/daily/vestoken/v0`](r/moul/x/daily/vestoken) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/vestoken/v0) | [✅](https://gno.land/r/moul/x/daily/vestoken/v0) | — |
| [`r/moul/x/daily/wordle/v0`](r/moul/x/daily/wordle) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/wordle/v0) | [✅](https://gno.land/r/moul/x/daily/wordle/v0) | — |
| [`r/moul/x/daily/wrapped/v0`](r/moul/x/daily/wrapped) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/daily/wrapped/v0) | [✅](https://gno.land/r/moul/x/daily/wrapped/v0) | — |
| [`r/moul/x/framelab/probe/v0`](r/moul/x/framelab/probe) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/framelab/probe/v0) | [✅](https://gno.land/r/moul/x/framelab/probe/v0) | — |
| [`r/moul/x/games/idle/v0`](r/moul/x/games/idle) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/games/idle/v0) | [✅](https://gno.land/r/moul/x/games/idle/v0) | — |
| [`r/moul/x/games/lastwords/v0`](r/moul/x/games/lastwords) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/games/lastwords/v0) | [✅](https://gno.land/r/moul/x/games/lastwords/v0) | — |
| [`r/moul/x/grc20faucet/v0`](r/moul/x/grc20faucet) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/grc20faucet/v0) | [✅](https://gno.land/r/moul/x/grc20faucet/v0) | — |
| [`r/moul/x/grc20wrapdemo/v0`](r/moul/x/grc20wrapdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/grc20wrapdemo/v0) | [✅](https://gno.land/r/moul/x/grc20wrapdemo/v0) | — |
| [`r/moul/x/gsdash/v0`](r/moul/x/gsdash) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/gsdash/v0) | [✅](https://gno.land/r/moul/x/gsdash/v0) | — |
| [`r/moul/x/kitindexdemo/v0`](r/moul/x/kitindexdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/kitindexdemo/v0) | [✅](https://gno.land/r/moul/x/kitindexdemo/v0) | — |
| [`r/moul/x/moultest/v0`](r/moul/x/moultest) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/moultest/v0) | [✅](https://gno.land/r/moul/x/moultest/v0) | — |
| [`r/moul/x/nativeify/v0`](r/moul/x/nativeify) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/nativeify/v0) | [✅](https://gno.land/r/moul/x/nativeify/v0) | — |
| [`r/moul/x/nativereg/v0`](r/moul/x/nativereg) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/nativereg/v0) | [✅](https://gno.land/r/moul/x/nativereg/v0) | — |
| [`r/moul/x/pairreg/v0`](r/moul/x/pairreg) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/pairreg/v0) | [✅](https://gno.land/r/moul/x/pairreg/v0) | — |
| [`r/moul/x/pairs/aaa/v0`](r/moul/x/pairs/aaa) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/pairs/aaa/v0) | [✅](https://gno.land/r/moul/x/pairs/aaa/v0) | — |
| [`r/moul/x/pairs/aaabbb/v0`](r/moul/x/pairs/aaabbb) 🏛️ | — | [✅](https://gno.land/r/moul/x/pairs/aaabbb/v0) | — |
| [`r/moul/x/pairs/bbb/v0`](r/moul/x/pairs/bbb) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/pairs/bbb/v0) | [✅](https://gno.land/r/moul/x/pairs/bbb/v0) | — |
| [`r/moul/x/pilotdemo/v0`](r/moul/x/pilotdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/pilotdemo/v0) | [✅](https://gno.land/r/moul/x/pilotdemo/v0) | — |
| [`r/moul/x/plan9/dev/v0`](https://github.com/moul/gno-contracts/tree/998c902855ad5aea1ed9c8c71f0a0fee1985119f/r/moul/x/plan9/dev) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/plan9/dev/v0) | — |
| [`r/moul/x/plan9/dev/v1`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/r/moul/x/plan9/dev) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/plan9/dev/v1) | — |
| [`r/moul/x/plan9/dev/v2`](r/moul/x/plan9/dev) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/plan9/dev/v2) | — | — |
| [`r/moul/x/plan9/ns/v0`](https://github.com/moul/gno-contracts/tree/998c902855ad5aea1ed9c8c71f0a0fee1985119f/r/moul/x/plan9/ns) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/plan9/ns/v0) | — |
| [`r/moul/x/plan9/ns/v1`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/r/moul/x/plan9/ns) 🏛️ 🧊 | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/plan9/ns/v1) | [✅](https://gno.land/r/moul/x/plan9/ns/v1) | — |
| [`r/moul/x/plan9/ns/v2`](r/moul/x/plan9/ns) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/plan9/ns/v1) | — | — |
| [`r/moul/x/provable/v0`](r/moul/x/provable) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/provable/v0) | [✅](https://gno.land/r/moul/x/provable/v0) | — |
| [`r/moul/x/reaper/v0`](https://github.com/moul/gno-contracts/tree/72317f0ab9702651dfd50da24b9cc1599399e6a1/r/moul/x/reaper) 🏛️ 🧊 | — | [✅](https://gno.land/r/moul/x/reaper/v0) | — |
| [`r/moul/x/reaper/v1`](r/moul/x/reaper) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/reaper/v1) | [✅](https://gno.land/r/moul/x/reaper/v1) | — |
| [`r/moul/x/social/crews/v0`](r/moul/x/social/crews) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/social/crews/v0) | [✅](https://gno.land/r/moul/x/social/crews/v0) | — |
| [`r/moul/x/social/curated/v0`](r/moul/x/social/curated) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/social/curated/v0) | [✅](https://gno.land/r/moul/x/social/curated/v0) | — |
| [`r/moul/x/social/patron/v0`](r/moul/x/social/patron) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/social/patron/v0) | [✅](https://gno.land/r/moul/x/social/patron/v0) | — |
| [`r/moul/x/social/threads/v0`](r/moul/x/social/threads) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/social/threads/v0) | [✅](https://gno.land/r/moul/x/social/threads/v0) | — |
| [`r/moul/x/social/vouch/v0`](https://github.com/moul/gno-contracts/tree/afd7bedbfdf40e0efa86e514fa344c4aedd99b6b/r/moul/x/social/vouch) 🏛️ 🧊 | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/social/vouch/v0) | [✅](https://gno.land/r/moul/x/social/vouch/v0) | — |
| [`r/moul/x/social/vouch/v1`](r/moul/x/social/vouch) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/social/vouch/v0) | — | — |
| [`r/moul/x/upgrade/adminreg/facade/v0`](r/moul/x/upgrade/adminreg/facade) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/upgrade/adminreg/facade/v0) | [✅](https://gno.land/r/moul/x/upgrade/adminreg/facade/v0) | — |
| [`r/moul/x/upgrade/adminreg/impl/v0`](r/moul/x/upgrade/adminreg/impl/gen0) 🏛️ | — | [✅](https://gno.land/r/moul/x/upgrade/adminreg/impl/v0) | — |
| [`r/moul/x/upgrade/adminreg/impl/v1`](r/moul/x/upgrade/adminreg/impl/gen1) 🏛️ | — | [✅](https://gno.land/r/moul/x/upgrade/adminreg/impl/v1) | — |
| [`r/moul/x/upgrade/lazy/v0`](r/moul/x/upgrade/lazy/gen0) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/upgrade/lazy/v0) | [✅](https://gno.land/r/moul/x/upgrade/lazy/v0) | — |
| [`r/moul/x/upgrade/lazy/v1`](r/moul/x/upgrade/lazy/gen1) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/upgrade/lazy/v1) | [✅](https://gno.land/r/moul/x/upgrade/lazy/v1) | — |
| [`r/moul/x/upgrade/lock/v0`](r/moul/x/upgrade/lock/gen0) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/upgrade/lock/v0) | [✅](https://gno.land/r/moul/x/upgrade/lock/v0) | — |
| [`r/moul/x/upgrade/lock/v1`](r/moul/x/upgrade/lock/gen1) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/upgrade/lock/v1) | [✅](https://gno.land/r/moul/x/upgrade/lock/v1) | — |
| [`r/moul/x/upgrade/schema/facade/v0`](r/moul/x/upgrade/schema/facade) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/upgrade/schema/facade/v0) | [✅](https://gno.land/r/moul/x/upgrade/schema/facade/v0) | — |
| [`r/moul/x/upgrade/schema/impl/bad/v0`](r/moul/x/upgrade/schema/impl/bad) 🏛️ | — | [✅](https://gno.land/r/moul/x/upgrade/schema/impl/bad/v0) | — |
| [`r/moul/x/upgrade/schema/impl/v0`](r/moul/x/upgrade/schema/impl/gen0) 🏛️ | — | [✅](https://gno.land/r/moul/x/upgrade/schema/impl/v0) | — |
| [`r/moul/x/upgrade/schema/impl/v1`](r/moul/x/upgrade/schema/impl/gen1) 🏛️ | — | [✅](https://gno.land/r/moul/x/upgrade/schema/impl/v1) | — |
| [`r/moul/x/upgrade/selfreg/facade/v0`](r/moul/x/upgrade/selfreg/facade) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/upgrade/selfreg/facade/v0) | [✅](https://gno.land/r/moul/x/upgrade/selfreg/facade/v0) | — |
| [`r/moul/x/upgrade/selfreg/impl/v0`](r/moul/x/upgrade/selfreg/impl/gen0) 🏛️ | — | [✅](https://gno.land/r/moul/x/upgrade/selfreg/impl/v0) | — |
| [`r/moul/x/upgrade/selfreg/impl/v1`](r/moul/x/upgrade/selfreg/impl/gen1) 🏛️ | — | [✅](https://gno.land/r/moul/x/upgrade/selfreg/impl/v1) | — |
| [`r/moul/x/upgrade/store/logic/v0`](r/moul/x/upgrade/store/logic/gen0) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/upgrade/store/logic/v0) | [✅](https://gno.land/r/moul/x/upgrade/store/logic/v0) | — |
| [`r/moul/x/upgrade/store/logic/v1`](r/moul/x/upgrade/store/logic/gen1) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/upgrade/store/logic/v1) | [✅](https://gno.land/r/moul/x/upgrade/store/logic/v1) | — |
| [`r/moul/x/upgrade/store/root/v0`](r/moul/x/upgrade/store/root) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/upgrade/store/root/v0) | [✅](https://gno.land/r/moul/x/upgrade/store/root/v0) | — |
| [`r/moul/x/upgrade/wrap/v0`](r/moul/x/upgrade/wrap/gen0) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/upgrade/wrap/v0) | [✅](https://gno.land/r/moul/x/upgrade/wrap/v0) | — |
| [`r/moul/x/upgrade/wrap/v1`](r/moul/x/upgrade/wrap/gen1) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/upgrade/wrap/v1) | [✅](https://gno.land/r/moul/x/upgrade/wrap/v1) | — |
| [`r/moul/x/vm/bfdemo/v0`](r/moul/x/vm/bfdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/vm/bfdemo/v0) | [✅](https://gno.land/r/moul/x/vm/bfdemo/v0) | — |
| [`r/moul/x/vm/riscvdemo/v0`](r/moul/x/vm/riscvdemo) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/vm/riscvdemo/v0) | [✅](https://gno.land/r/moul/x/vm/riscvdemo/v0) | — |
| [`r/moul/x/wesh/v0`](r/moul/x/wesh) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/wesh/v0) | [✅](https://gno.land/r/moul/x/wesh/v0) | — |
| [`r/moul/x/wiki/v0`](r/moul/x/wiki) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/x/wiki/v0) | [✅](https://gno.land/r/moul/x/wiki/v0) | — |
| [`r/moul/zones/v0`](r/moul/zones) 🏛️ | [✅](https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/zones/v0) | [✅](https://gno.land/r/moul/zones/v0) | — |

_📦 pkg · 🏛️ realm · 🚧 draft · 🧊 superseded (no directory; pinned in `gnomod.lock`, still built)._

_Monorepo `src` vs our copy: 🟰 identical · ≈ identical `.gno` (meta differs) · 〜 identical `.gno` except tests · ✂️ `.gno` drifted._

_Deployment status: ✅ published from this repo · 🗄️ published from the monorepo · ⏳ queued for approval. The last check time is in the [catalog metadata](https://github.com/moul/gno-contracts/blob/metadata/contracts.json)._

<!-- END CONTRACTS TABLE -->

The table is generated from [`contracts.json`](./contracts.json) by `make readme`, on
`main` and never in a pull request. Descriptions and upload status are hand-authored or
queried, and preserved across regenerations.

A 🧊 row whose source link points at an old commit has no directory any more. Either a
newer version superseded it, or it was retired with no successor:
[`archive_obsolete/`](./archive_obsolete/README.md) lists the retired ones, why each went,
and what to use instead.

## Dependency graph

One node per package, pinned to its latest version — edges are re-pointed onto
the surviving nodes, so a package that only an older version depended on still
shows its link (generated into [`_assets/`](./_assets) by `make graph`):

![dependency graph (latest versions)](./_assets/graph-latest.svg)

The **full graph**, with every version as its own node, is at
[`_assets/graph.svg`](./_assets/graph.svg). Each package also has its own
`_assets/<pkgpath>/deps.svg`.

## Contributing / agents

This repo is built to be worked on by humans and coding agents alike.
[`AGENTS.md`](./AGENTS.md) is the guide: versioning, the workspace and vendor model, how to
add a contract, and the invariants CI enforces. [`CLAUDE.md`](./CLAUDE.md) is its
one-line-per-rule index, and [`.github/ci-internals.md`](./.github/ci-internals.md) covers CI itself.

## License

See [`LICENSE`](./LICENSE): the GNO Network General Public License, consistent with
`gnolang/gno`.

Third-party names and prior art the contracts borrow from (Plan 9, and anything
that follows it) are attributed in [`NOTICE`](./NOTICE.md).
