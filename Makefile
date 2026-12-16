# moul/gno-contracts: run `make help`.
#
# Every recipe here is one line. The logic lives in the Go tools, where it can
# be read, tested and given a flag: `go -C tools tool gnocontracts help` and
# `go -C tools tool gnopm -h` are the real interface, and the reasoning behind
# each step is a doc comment next to the code that does it.
#
# One variable matters: GNOROOT, a gnolang/gno checkout. It supplies the gno
# stdlibs and nothing else. Every external gno.land/* dependency is vendored
# under vendor/ and resolves from there, because the tools point the toolchain
# at a stdlib-only image of GNOROOT whose examples/ is empty.
#
# Two conventions: ARGS= passes flags straight through to the tool, PKG=
# narrows a target to the packages whose path contains it.

GNOCONTRACTS ?= go -C tools tool gnocontracts
GNOPM        ?= go -C tools tool gnopm
GNOHOME      ?= go -C tools tool gnohome
# Where `make home-push PRINT=1` writes the unsigned document. Without PRINT the
# tool picks its own path, keyed by chain id so two chains cannot collide.
HOME_TX      ?= /tmp/home.tx.json

.DEFAULT_GOAL := help
.PHONY: help lint test fmt guards toolcheck guard-examples guard-render bench bench-report \
	guard-readmes guard-private guard-untrusted-render guard-tables guard-tables-update audit-patterns audit-patterns-update gnovet gnovet-update review-advice \
	verify deps deps-chain bump-deps manifest readme readmes gen check \
	sync graph publish republish onyx-bundle status home-push home-packages report preview site perp-scenario perp-onyx web test-web clean

help: ## show this help
	@awk 'BEGIN{FS=":.*?## "} /^##@/{printf "\n%s\n",substr($$0,5)} /^[a-z][a-z-]*:.*?## /{printf "  %-14s %s\n",$$1,$$2}' $(MAKEFILE_LIST)

##@ The gate: green before every commit, and what CI runs

lint: ## gno lint every contract
	$(GNOCONTRACTS) gno lint $(ARGS) $(PKG)

test: guards ## run the guards, then gno test every contract
	$(GNOCONTRACTS) gno test $(ARGS) $(PKG)

fmt: ## gno fmt every contract in place
	$(GNOCONTRACTS) gno fmt $(ARGS) $(PKG)

# What a contributor runs before committing, so it holds every CI guard that
# reads nothing but this tree. Two CI steps stay out, both deliberately:
# `audit-patterns` takes 13s against 1.5s for `gnovet` and lives in its own
# workflow beside the upstream-drift step that needs a gno master checkout, and
# `guard-generated` takes a base and a head ref, so it only means anything on a
# pull request (.github/workflows/audit-patterns.yml, .github/workflows/ci.yml).
guards: toolcheck guard-examples guard-render guard-readmes guard-private guard-untrusted-render guard-tables gnovet ## every CI guard that reads only this tree

toolcheck: ## fail if this gno skips example tests, which would make them false-green
	@$(GNOCONTRACTS) gno toolcheck

guard-examples: ## fail if an Example* test pins no // Output: block
	@$(GNOCONTRACTS) guard-examples

guard-render: ## fail if a realm declares Render and no test calls it
	@$(GNOCONTRACTS) guard-render

guard-readmes: ## fail if a package ships a README that documents nothing; LIST=1 lists the undocumented
	@$(GNOCONTRACTS) guard-readmes $(if $(LIST),-list,)

guard-private: ## fail if a realm declares neither private = true nor why it is public
	@$(GNOCONTRACTS) guard-private

guard-untrusted-render: ## fail if a realm renders a caller's string without escaping it
	@$(GNOCONTRACTS) guard-untrusted-render

review-advice: ## should this diff get a Copilot code review? REVIEW or SKIP, with why; BASE=<ref>
	@$(GNOCONTRACTS) review-advice $(if $(BASE),-base $(BASE),) $(ARGS)

gnovet: ## this repo's own house rules, each one a code-review finding that happened; ARGS=-rules explains them
	@$(GNOCONTRACTS) gnovet $(ARGS)

gnovet-update: ## re-record the gnovet baseline from what the tree contains now
	@$(GNOCONTRACTS) gnovet -update

audit-patterns: ## run the upstream audit-pattern rules over every contract; fails on a hit the baseline does not record
	@$(GNOCONTRACTS) audit-patterns $(ARGS)

audit-patterns-update: ## re-record the audit-pattern baseline from what the tree contains now
	@$(GNOCONTRACTS) audit-patterns -update

guard-tables: ## fail if a package builds a markdown table by hand instead of using p/moul/kit/ui
	@$(GNOCONTRACTS) guard-tables

guard-tables-update: ## re-record which packages still build tables by hand
	@$(GNOCONTRACTS) guard-tables -update

verify: ## fail if gnomod.lock is stale or a pinned version no longer reproduces
	$(GNOPM) verify

##@ Benchmarks

bench: ## measure what a construct costs; see gnobench/README.md
	$(MAKE) -C gnobench bench

bench-report: ## regenerate gnobench/reports/ from the committed results
	$(MAKE) -C gnobench report

##@ Dependencies

deps: ## vendor the external gno.land deps that are missing (reads the real GNOROOT/examples)
	$(GNOCONTRACTS) vendor

deps-chain: ## vendor the missing deps, falling back to mainnet for what lives only on a chain
	$(GNOCONTRACTS) vendor -from-chain https://rpc.gno.land

bump-deps: ## re-vendor EVERY external dep from GNOROOT/examples: the deliberate "bump gno" step
	$(GNOCONTRACTS) vendor -refresh

##@ Generated on main, never in a pull request

manifest: ## refresh contracts.json from the contract trees
	$(GNOCONTRACTS) manifest

readme: ## regenerate the contracts table in README.md
	$(GNOCONTRACTS) readme

readmes: ## refresh the generated footer of every package README
	$(GNOCONTRACTS) readmes

graph: ## write per-package and global dependency graphs into _assets/ (svg/png need graphviz)
	$(GNOCONTRACTS) graph

home-packages: ## regenerate r/moul/home's packages slot from contracts.json
	@$(GNOHOME) packages > r/moul/home/content/packages.md

gen: manifest readme readmes home-packages ## manifest + README table + package READMEs + the home packages slot

check: ## fail if contracts.json or the README table is stale
	$(GNOCONTRACTS) check

##@ The chain

publish: ## publish what the chain is missing, in dependency order; PRINT=1 plans without acting, KEY= names the gnokey key, PKG= filters
	$(GNOPM) publish $(if $(PRINT),-print,) $(if $(KEY),-key $(KEY),) $(PKG)

# A bare `make republish` only PLANS: every live private realm that drifted would be
# redeployed, and a redeploy resets its state (faucet, forge, vesting, grant, ...). Name what
# you mean with PKG=<substring>, or say ALL=1.
#
# It is also SLOW, and that is not a bug to wait out. Comparing one package to the chain is a
# read of its gnomod.toml, a read of its file list, then one per file, so a bare run is
# thousands of round trips: tens of minutes against rpc.gno.land, whose limiter sustains about
# 90 reads a minute. `make republish PKG=moul/home PRINT=1` answers in well under one.
#
# PKG= alone SIGNS: -print is added only when neither PKG= nor ALL= is set, so naming a package
# removes it. Add PRINT=1 to keep planning.
republish: ## replace live PRIVATE realms whose source drifted from the chain (resets their state); no PKG= and no ALL=1 only plans; slow without PKG=; KEY= names the gnokey key
	$(GNOPM) publish -republish $(if $(or $(PRINT),$(if $(or $(PKG),$(ALL)),,1)),-print,) $(if $(KEY),-key $(KEY),) $(PKG)

# The affinity chain on onyx-1, under a signer namespace: what PR #432 published. It writes
# .cache/onyx-bundle/deploy.sh and never signs. Every path the first publish took is immutable
# there (a private realm's too, for this purpose: republishing it in place would reset it), so
# to republish give each package already on onyx a new major, all at once (one left behind
# makes the run stop half-published): ARGS="$(ONYX_REPUBLISH)". Checked against onyx-1 on
# 2026-12-10: lineage, affinity, graph, reader, iface, scoped and snapshot are live at v0 and v1
# under ONYX_NS, rich, page, gen1 and gen2 at v0; teams and events are fresh.
ONYX_REPUBLISH = -version p/moul/lineage=v2 -version p/moul/affinity=v2 -version p/moul/affinity/rich=v1 -version p/moul/affinity/graph=v2 -version p/moul/affinity/page=v1 -version r/moul/affinity/gen1=v1 -version r/moul/affinity/gen2=v1 -version r/moul/affinity/examples/reader=v2 -version r/moul/affinity/examples/iface=v2 -version r/moul/affinity/examples/scoped=v2 -version r/moul/affinity/examples/snapshot=v2
#
# What the 3dc8394 publish (2026-12-10) left live under ONYX_NS, for a partial bundle that
# uploads only what changed and imports the rest from there: ARGS="$(ONYX_LIVE) -version ..."
# with AFFINITY_PKGS= naming the changed packages and ONYX_CALLS= empty.
ONYX_LIVE = -live p/moul/lineage=v2 -live p/moul/affinity=v2 -live p/moul/affinity/rich=v1 -live p/moul/affinity/graph=v2 -live p/moul/affinity/page=v1 -live r/moul/affinity/gen1=v1 -live r/moul/affinity/gen2=v1
ONYX_NS       ?= g1jutn0scfag6kp4cty4z3j35nz4jln9lr926j6z
AFFINITY_PKGS ?= p/moul/lineage p/moul/affinity p/moul/affinity/rich p/moul/affinity/graph p/moul/affinity/page p/moul/affinity/teams r/moul/affinity/gen1 r/moul/affinity/gen2 r/moul/affinity/examples/reader r/moul/affinity/examples/scoped r/moul/affinity/examples/snapshot r/moul/affinity/examples/iface r/moul/affinity/examples/teams r/moul/affinity/examples/events
ONYX_OUT      ?= $(CURDIR)/.cache/onyx-bundle
ONYX_CALLS    ?= -call 'r/moul/affinity/gen1:AllowExtension:@r/moul/affinity/gen2'
onyx-bundle: ## write an onyx-1 deploy script for the affinity chain under ONYX_NS; never signs
	go -C tools tool onyxbundle -root $(CURDIR) -ns $(ONYX_NS) -out $(ONYX_OUT) $(ONYX_CALLS) $(ARGS) $(AFFINITY_PKGS)

PERP_PKGS ?= p/moul/x/perp r/moul/x/perpdemo
perp-onyx: ## write an onyx-1 deploy script for the perp demo under ONYX_NS=<your address>; never signs
	go -C tools tool onyxbundle -root $(CURDIR) -ns $(ONYX_NS) -out $(CURDIR)/.cache/onyx-perp $(PERP_PKGS)

status: ## refresh on-chain upload status for every network; needs gnokey
	$(GNOCONTRACTS) status $(if $(NET),-net $(NET),)

home-push: ## push r/moul/home to match content/: sets what differs, deletes what is gone, one signature; PRINT=1 writes the document instead of signing
	$(GNOHOME) tx -prune $(if $(PRINT),-batch $(HOME_TX),-run)

sync: ## report drift vs the gnolang/gno monorepo (needs GNOROOT)
	$(GNOCONTRACTS) sync

##@ Pull requests and previews

# `@`-prefixed: this recipe's stdout IS the comment body CI posts, so an echoed
# command line would land at the top of every pull request comment (it did).
report: ## render the sticky PR comment body from the diff; BASE=<ref>
	@mkdir -p .cache
	@$(GNOPM) tool ci > .cache/gnopm-ci.md 2>/dev/null || true
	@$(GNOCONTRACTS) pr $(if $(BASE),-base $(BASE),) -gnopm-report .cache/gnopm-ci.md

preview: ## render what ARGS selects into _preview/, e.g. ARGS="./r/moul/home"
	$(GNOCONTRACTS) preview -out _preview $(ARGS)

site: ## render EVERY package into _site/, what the main workflow publishes
	$(GNOCONTRACTS) preview -all -out _site

perp-scenario: ## drive the perp demo under gnodev, end to end (needs GNOROOT, about 2 minutes)
	GNOROOT="$(GNOROOT)" bash scripts/perp-scenario.sh

web: ## serve the dapps dashboard (web/) on http://127.0.0.1:8080
	python3 -m http.server -b 127.0.0.1 -d web 8080

test-web: ## test the dashboard's live apps under node, against a scripted chain
	node --test web/test/*.test.js

clean: ## remove the GNOROOT view, the gnopm assembly, the previews and the caches
	rm -rf bin .gnoroot-view .gnopm .cache _preview _site
