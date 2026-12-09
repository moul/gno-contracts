// Package affinity is the canonical affinity graph, first generation: a web
// of AFFINITY, not of trust, that any realm can read instantly, attach its own
// scoped copy to, or succeed.
//
// People declare how they feel about each other (-100..100, per scope), and
// only what is mutual counts: discovery walks mutual ties two hops out,
// clusters form by label propagation over them, and a match list of
// MatchSlots fills by incremental deferred acceptance. Everything is in the
// graph package; this realm wires it to the chain and decides who may do what.
//
// # Reading it, from another realm
//
//	r := affinity.Reader()        // an affinity.Reader, read-only
//	r.Suggest("", addr, 5)        // people addr may like
//
// # Building on it
//
// Two ways, each tested (DESIGN.md beside the affinity package):
//
//   - FOLLOW: graph.NewChild("yours:", affinity.Reader(), graph.Options{})
//     reads every scope outside "yours:" live from here and owns "yours:"
//     outright.
//   - EXTEND: the owner registers a richer successor with AllowExtension;
//     that realm then writes base edges here on behalf of the transaction's
//     signer, so this realm and everything reading it stay current.
//
// No snapshots: the graph sits on a B+ tree, about 4.4x cheaper per row
// than the copy-on-write tree a snapshot needs. A realm that wants the graph
// as it was copies the rows it needs (examples/snapshot runs its own
// snapshotting graph), or reads a frozen generation, which never changes.
//
// And the owner's two exits: Pause(heir), after which the heir may only free
// and migrate rows, and Freeze(), after which nobody writes anything, ever.
package affinity

import (
	"chain"
	"chain/runtime"
	"chain/runtime/unsafe"
	"strconv"

	"gno.land/p/moul/affinity/graph/v0"
	abi "gno.land/p/moul/affinity/v0"
	"gno.land/p/moul/lineage/v0"
	"gno.land/p/nt/ownable/v0"
)

var (
	g = mustGraph()

	// owner holds the lifecycle powers: pause, resume, freeze, register a
	// successor. It is set to the deployer in init, and kept
	// unexported: an exported *Ownable is a mutation handle on it.
	owner *ownable.Ownable

	// extension is the one realm allowed to write on the signer's behalf.
	extension string
)

func mustGraph() *graph.Graph {
	gr, err := graph.NewRoot("", graph.Options{})
	if err != nil {
		panic(err.Error())
	}
	return gr
}

// fallbackOwner owns the realm when init runs with no transaction around it,
// which happens under gno test and in filetests only (measured: OriginCaller
// is empty there). On a chain init always runs inside the MsgAddPackage.
const fallbackOwner address = "g1manfred47kzduec920z88wfr64ylksmdcedlf5" // @moul

// init makes whoever deployed this realm its owner. init runs once, inside
// the MsgAddPackage transaction, so the signer is the deployer and nobody
// else: the one moment OriginCaller is an identity rather than a phishing
// vector. Not hardcoded, so the same source owns itself on every chain it is
// published to (on a testnet the deployer is not the mainnet namespace owner).
func init() {
	deployer := unsafe.OriginCaller()
	if deployer == "" {
		deployer = fallbackOwner
	}
	owner = ownable.NewWithAddress(deployer)
}

// Owner is who holds the lifecycle powers.
func Owner() address { return owner.Owner() }

// TransferOwnership hands the lifecycle powers to newOwner.
func TransferOwnership(cur realm, newOwner address) {
	caller(cur)
	must(owner.TransferOwnership(0, cur, newOwner))
}

// caller is the realm that called us. No cur.IsCurrent() guard: the runtime
// makes cur the current realm on entry, so it is always true here (gno's
// AGENTS.md, interrealm section).
func caller(cur realm) realm {
	// audit current_guard: safe, cur is this crossing function's own parameter,
	// which the runtime makes current on entry (gno AGENTS.md, interrealm).
	return cur.Previous()
}

func must(err error) {
	if err != nil {
		panic(err.Error())
	}
}

// Events. Everything the graph derives can be rebuilt from them alone:
//
//	AffinitySet  from to scope weight via    via is the extension path, or ""
//	Matched      a b scope score
//	Unmatched    a b scope reason            reason: unmatch, dissolved, bumped
//	Relabeled    addr scope label
//	Extension, Paused, Resumed, Frozen, Freed, Migrated: the lifecycle

func emitChange(scope string, from, to address, ch graph.Change) {
	if ch.Unmatched {
		emitUnmatched(scope, from, to, "dissolved")
	}
	emitLabels(scope, ch.Relabeled)
}

func emitUnmatched(scope string, a, b address, reason string) {
	chain.Emit("Unmatched", "a", a.String(), "b", b.String(), "scope", scope, "reason", reason)
}

func emitLabels(scope string, who []address) {
	for _, a := range who {
		chain.Emit("Relabeled", "addr", a.String(), "scope", scope, "label", g.Cluster(scope, a).String())
	}
}

func write(scope string, from, to address, weight int, via string) {
	ch, err := g.Write(scope, from, to, weight, runtime.ChainHeight())
	must(err)
	chain.Emit("AffinitySet", "from", from.String(), "to", to.String(), "scope", scope,
		"weight", strconv.Itoa(weight), "via", via)
	emitChange(scope, from, to, ch)
}

// Set declares the caller's affinity for to in scope, -100..100. Zero removes
// it; a negative weight keeps to away from every suggestion, cluster and
// match involving the caller.
func Set(cur realm, scope string, to address, weight int) {
	write(scope, caller(cur).Address(), to, weight, "")
}

// Remove withdraws the caller's affinity for to in scope.
func Remove(cur realm, scope string, to address) {
	write(scope, caller(cur).Address(), to, 0, "")
}

// Propose asks to match the caller with to. Accepted when both have a free
// slot or a weakest match this pair's mutual affinity beats; the displaced
// match is dissolved. Refused, with the reason, otherwise.
func Propose(cur realm, scope string, to address) {
	propose(scope, caller(cur).Address(), to)
}

func propose(scope string, from, to address) {
	out, err := g.Propose(scope, from, to, runtime.ChainHeight())
	must(err)
	for i, victim := range out.Bumped {
		emitUnmatched(scope, victim, out.Lost[i], "bumped")
	}
	chain.Emit("Matched", "a", from.String(), "b", to.String(), "scope", scope,
		"score", strconv.Itoa(out.Score))
}

// Unmatch dissolves the caller's match with other.
func Unmatch(cur realm, scope string, other address) {
	unmatch(scope, caller(cur).Address(), other)
}

func unmatch(scope string, a, b address) {
	must(g.Unmatch(scope, a, b))
	emitUnmatched(scope, a, b, "unmatch")
}

// Refresh recomputes the caller's cluster label from their ties' current
// labels, without writing an edge.
func Refresh(cur realm, scope string) {
	ch, err := g.Refresh(scope, caller(cur).Address())
	must(err)
	emitLabels(scope, ch.Relabeled)
}

// Extension writes: the registered successor forwards its users' writes.

// signer is the address an extension write is attributed to.
//
// OriginCaller is the transaction signer, and using it as an identity is the
// classic confused deputy: any realm the user calls could act as them. It is
// acceptable here for exactly three reasons, all required:
//
//  1. Only the ONE realm the owner registered with AllowExtension reaches
//     this, checked off the crossing frame, so no other realm can.
//  2. That realm's code was read before it was registered, and it refuses any
//     call that did not come straight from a user (IsUserCall), so the signer
//     is precisely the person who called it.
//  3. The only thing attributed is the signer's OWN edge. There is no
//     address parameter: an extension can never write for anybody else.
func signer(cur realm) address {
	prev := caller(cur)
	if extension == "" || prev.PkgPath() != extension {
		panic("unauthorized: " + prev.PkgPath() + " is not the registered extension")
	}
	return unsafe.OriginCaller()
}

// ExtSet is Set, called by the registered extension for the signer.
func ExtSet(cur realm, scope string, to address, weight int) {
	write(scope, signer(cur), to, weight, extension)
}

// ExtPropose is Propose, called by the registered extension for the signer.
func ExtPropose(cur realm, scope string, to address) {
	propose(scope, signer(cur), to)
}

// ExtUnmatch is Unmatch, called by the registered extension for the signer.
func ExtUnmatch(cur realm, scope string, other address) {
	unmatch(scope, signer(cur), other)
}

// Owner powers.

func assertOwner(cur realm) {
	if !owner.OwnedBy(caller(cur).Address()) {
		panic("unauthorized: only the owner may do this")
	}
}

// AllowExtension registers the realm path of a richer successor allowed to
// write base edges here for its users. "" revokes it.
func AllowExtension(cur realm, realmPath string) {
	assertOwner(cur)
	extension = realmPath
	chain.Emit("Extension", "path", realmPath)
}

// Pause stops every write and names heir, a realm path, as the one realm that
// may free and migrate rows. Resume undoes it until the heir has acted.
func Pause(cur realm, heir string) {
	assertOwner(cur)
	must(g.Pause(heir))
	chain.Emit("Paused", "heir", heir)
}

// Resume reopens a paused graph, while the heir has taken nothing yet.
func Resume(cur realm) {
	assertOwner(cur)
	must(g.Resume())
	chain.Emit("Resumed")
}

// Freeze makes the graph immutable forever. Nobody writes again, the owner
// included, and any number of realms may build on it.
func Freeze(cur realm) {
	assertOwner(cur)
	must(g.Freeze())
	chain.Emit("Frozen")
}

// Heir powers: free and migrate, nothing else.

func heirPath(cur realm) string {
	return caller(cur).PkgPath()
}

// Free deletes one row on the heir's behalf, returning its storage deposit to
// whoever signs. A raw row power: an heir frees rows it has already replaced
// with its own, since freeing an edge row here leaves its twin index row.
func Free(cur realm, key string) {
	must(g.Free(heirPath(cur), key))
	chain.Emit("Freed", "heir", heirPath(cur), "key", key)
}

// Migrate hands the heir up to n rows (lineage.MaxMigrate at most) and
// deletes them here, in the same call. The heir stores what it receives.
func Migrate(cur realm, n int) []lineage.Entry {
	entries, err := g.Migrate(heirPath(cur), n)
	must(err)
	chain.Emit("Migrated", "to", heirPath(cur), "rows", strconv.Itoa(len(entries)))
	return entries
}

// Reads. None takes a realm token: a read is borrowed, costs no transaction,
// and answers the same whoever asks.

// Reader is the live, read-only graph, for any realm: an affinity.Reader,
// returned as its concrete graph.View so graph.NewChild takes it as is.
func Reader() graph.View { return g.View() }

var _ abi.Reader = graph.View{}

// State is "live", "paused" or "frozen".
func State() string { return g.State().String() }

// Heir is the realm named by Pause, or "".
func Heir() string { return g.Heir() }

// Extension is the registered successor, or "".
func Extension() string { return extension }

// Rows is how many rows this realm stores.
func Rows() int { return g.LocalSize() }
