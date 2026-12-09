// Package affinity is the canonical affinity graph, second generation: the
// RICHER successor that never takes over.
//
// The first generation keeps running and keeps owning every edge. This realm
// owns only what the first one lacks, per-edge context tags and a per-person
// profile, in its own lineage map keyed like the first one's rows, and writes
// every base field THROUGH to it: the first generation registered this realm
// with AllowExtension, so a Set here is a Set there, attributed to the
// signer. Every consumer of the first generation sees the edge at once,
// whether or not it has ever heard of this one.
//
// Reader() is an affinity.Rich: the first generation's live graph joined with
// this realm's fields. A consumer of the plain affinity.Reader takes it
// unchanged; one that knows about Rich gets the tags and profiles too.
package affinity

import (
	"chain"
	"strings"

	"gno.land/p/moul/affinity/graph/v0"
	abi "gno.land/p/moul/affinity/v0"
	"gno.land/p/moul/lineage/v0"
	gen1 "gno.land/r/moul/affinity/gen1/v0"
)

// ext holds what the first generation does not: tags and profiles.
var ext = lineage.New()

// user is the wallet that called us. Only a wallet: the first generation
// attributes a forwarded write to the transaction's signer, which is only
// guaranteed to be our caller when nothing stands between them. A realm
// calling this one is refused, so no realm can make a user write here, or
// there, without that user calling this realm themselves.
func user(cur realm) address {
	// audit current_guard: safe, cur is the crossing function's own parameter,
	// which the runtime makes current on entry (gno AGENTS.md, interrealm).
	prev := cur.Previous()
	if !prev.IsUserCall() {
		panic("call affinity generation 2 straight from a wallet: it writes to generation 1 as the signer, so no realm may stand in between")
	}
	return prev.Address()
}

func must(err error) {
	if err != nil {
		panic(err.Error())
	}
}

// Set declares the caller's affinity for to in v1, and attaches tags (comma
// separated, a-z 0-9 -, at most graph.MaxTags) here. Zero removes the edge
// and its tags.
func Set(cur realm, scope string, to address, weight int, tags string) {
	from := user(cur)
	words, err := graph.ParseWords(tags, graph.MaxTags, graph.MaxTagLen)
	must(err)
	gen1.ExtSet(cross(cur), scope, to, weight)

	k := graph.EdgeKey(scope, from, to)
	if weight == 0 || len(words) == 0 {
		removed, err := ext.Delete(k)
		must(err)
		if removed {
			chain.Emit("TagsSet", "from", from.String(), "to", to.String(), "scope", scope, "tags", "")
		}
		return
	}
	e, _ := gen1.Reader().Edge(scope, from, to)
	must(ext.Set(k, graph.EncodeTags(e.Height, e.Weight, words)))
	chain.Emit("TagsSet", "from", from.String(), "to", to.String(), "scope", scope,
		"tags", strings.Join(words, ","))
}

// Remove withdraws the caller's affinity for to, in v1, and its tags here.
func Remove(cur realm, scope string, to address) {
	Set(cur, scope, to, 0, "")
}

// Propose asks v1 to match the caller with to.
func Propose(cur realm, scope string, to address) {
	user(cur)
	gen1.ExtPropose(cross(cur), scope, to)
}

// Unmatch dissolves the caller's match with other, in v1.
func Unmatch(cur realm, scope string, other address) {
	user(cur)
	gen1.ExtUnmatch(cross(cur), scope, other)
}

// SetProfile stores the caller's interests (comma separated, a-z 0-9 -, at
// most graph.MaxInterests) and a short bio (graph.MaxBio bytes, any text,
// escaped wherever it is shown).
func SetProfile(cur realm, interests, bio string) {
	who := user(cur)
	raw, err := graph.EncodeProfile(interests, bio)
	must(err)
	must(ext.Set(graph.ProfileKey(who), raw))
	chain.Emit("ProfileSet", "addr", who.String())
}

// ClearProfile deletes the caller's profile, returning its storage deposit.
func ClearProfile(cur realm) {
	who := user(cur)
	removed, err := ext.Delete(graph.ProfileKey(who))
	must(err)
	if removed {
		chain.Emit("ProfileCleared", "addr", who.String())
	}
}

// Reader is v1's live graph joined with this realm's fields: an
// affinity.Rich, returned as its concrete graph.Rich.
func Reader() graph.Rich { return rich() }

var _ abi.Rich = graph.Rich{}

func rich() graph.Rich {
	return graph.Enrich(gen1.Reader(), ext.View())
}

// Rows is how many rows this realm stores itself: tags and profiles only.
func Rows() int { return ext.LocalSize() }
