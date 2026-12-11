package graph

import (
	"strings"
	"testing"

	"gno.land/p/moul/lineage/v0"
	"gno.land/p/nt/uassert/v0"
)

// The pair keys of these tests: any 64 lowercase hex digits will do, the
// contract never sees how they were derived, nor the pair key at all.
var (
	pairAB = strings.Repeat("ab", 32)
	pairAC = strings.Repeat("ac", 32)
)

// commit stores from's commitment toward to under the pair key, and returns
// the tag.
func commit(t *testing.T, g *Graph, scope string, from, to address, w int, pair string, h int64) string {
	t.Helper()
	tag := CommitTag(scope, from, to, w, DirKey(pair, from, to))
	must(t, g.Commit(scope, from, tag, h))
	return tag
}

// The hashes are part of the protocol: a client computes them off chain, so
// a change to their input is a breaking change, pinned here. Cross-checked
// with coreutils:
//
//	printf 'affinity/dir/v0\n<pair>\n<alice>\n<bob>' | sha256sum
//	printf 'affinity/commit/v0\n\n<alice>\n<bob>\n70\n<dir>' | sha256sum
func TestPrivateHashesAreStable(t *testing.T) {
	dir := DirKey(pairAB, alice, bob)
	uassert.Equal(t, "5f7c1653b6e55d056eda09bdb8dc0389bc369f3d5f45843be8eb5064e7cdf117", dir)
	uassert.Equal(t, "a535529a2a771f8642e393f8bd4474bd5531bb05ad52b77d705cf026404b62a6", CommitTag("", alice, bob, 70, dir))
	uassert.NotEqual(t, dir, DirKey(pairAB, bob, alice), "the direction is part of the key")
	uassert.NotEqual(t, CommitTag("", alice, bob, 70, dir), CommitTag("x:", alice, bob, 70, dir),
		"the scope is part of the tag")
}

func TestPrivateStaysHiddenUntilAnswered(t *testing.T) {
	g := newRoot(t)
	tag := commit(t, g, "", alice, bob, 70, pairAB, 10)

	// Nothing the graph answers moves on a commitment.
	_, ok := g.Edge("", alice, bob)
	uassert.False(t, ok)
	uassert.Equal(t, 0, len(g.In("", bob, "", 0)))
	uassert.Equal(t, 1, len(g.Commitments("", alice)), "the existence is public, the content is not")
	uassert.Equal(t, tag, g.Commitments("", alice)[0].Tag)

	// bob answers with alice's direction key; wrong weights and wrong keys
	// find nothing.
	_, err := g.Reveal("", bob, alice, DirKey(pairAB, alice, bob), 69, 60, 11)
	uassert.Error(t, err)
	_, err = g.Reveal("", bob, alice, DirKey(pairAB, bob, alice), 70, 60, 11)
	uassert.Error(t, err, "bob's own direction key opens nothing of alice's")
	_, err = g.Reveal("", bob, alice, DirKey(pairAC, alice, bob), 70, 60, 11)
	uassert.Error(t, err)
	uassert.Equal(t, 1, len(g.Commitments("", alice)), "a refused reveal keeps the commitment")

	rv, err := g.Reveal("", bob, alice, DirKey(pairAB, alice, bob), 70, 60, 12)
	must(t, err)
	uassert.Equal(t, 2, len(rv.Edges))
	uassert.Equal(t, 60, g.Mutual("", alice, bob))
	e, _ := g.Edge("", alice, bob)
	uassert.Equal(t, 70, e.Weight)
	uassert.Equal(t, int64(12), e.Height)
	uassert.Equal(t, 0, len(g.Commitments("", alice)), "the answered commitment is consumed")

	// And it is an ordinary pair from then on: matchable.
	_, err = g.Propose("", alice, bob, 13)
	must(t, err)
}

// Both may commit: either one answers the other's, and a reveal never needs
// the revealer's own commitment, nor sends anything that opens it.
func TestPrivateBothCommitted(t *testing.T) {
	g := newRoot(t)
	commit(t, g, "", alice, bob, 70, pairAB, 1)
	bobTag := commit(t, g, "", bob, alice, 55, pairAB, 2)
	_, err := g.Reveal("", alice, bob, DirKey(pairAB, bob, alice), 55, 70, 3)
	must(t, err)
	uassert.Equal(t, 55, g.Mutual("", alice, bob))
	uassert.Equal(t, 1, len(g.Commitments("", alice)), "alice's own stays until she withdraws it")
	uassert.Equal(t, 0, len(g.Commitments("", bob)))
	uassert.Error(t, g.Withdraw("", bob, bobTag), "consumed")
}

// A third party who copies a tag into their own commitments, or guesses a
// key, opens nothing: a reveal recomputes the tag from the other side's
// address, and only the other side can store a row there.
func TestPrivateCannotBeForged(t *testing.T) {
	g := newRoot(t)
	tag := commit(t, g, "", alice, bob, 70, pairAB, 10)
	must(t, g.Commit("", carol, tag, 10)) // carol copies alice's tag
	_, err := g.Reveal("", alice, carol, DirKey(pairAB, alice, bob), 70, 70, 11)
	uassert.Error(t, err, "carol's copy is not a tag for carol->alice")
	_, err = g.Reveal("", carol, alice, DirKey(pairAC, alice, carol), 70, 50, 11)
	uassert.Error(t, err, "alice never committed toward carol")
	_, ok := g.Edge("", alice, carol)
	uassert.False(t, ok)
	uassert.Equal(t, 1, len(g.Commitments("", alice)))
}

func TestPrivateExpiryAndSweep(t *testing.T) {
	g := newRoot(t)
	tag := commit(t, g, "", alice, bob, 70, pairAB, 100)

	uassert.Error(t, g.Sweep("", alice, tag, 100+CommitTTL), "still revealable")
	_, err := g.Reveal("", bob, alice, DirKey(pairAB, alice, bob), 70, 60, 100+CommitTTL+1)
	uassert.Error(t, err, "an expired commitment does not reveal")
	must(t, g.Sweep("", alice, tag, 100+CommitTTL+1))
	uassert.Equal(t, 0, len(g.Commitments("", alice)))
	uassert.Error(t, g.Sweep("", alice, tag, 100+CommitTTL+1), "gone")

	// A Commit clears its author's own expired rows on the way.
	commit(t, g, "", bob, alice, 60, pairAB, 100)
	commit(t, g, "", bob, carol, 40, pairAC, 100+CommitTTL+1)
	uassert.Equal(t, 1, len(g.Commitments("", bob)), "bob's expired one toward alice is gone")
}

func TestPrivateLimits(t *testing.T) {
	g := newRoot(t)
	var first string
	for i := 0; i < MaxCommits; i++ {
		tag := commit(t, g, "", alice, who(i), 50, pairAB, 1)
		if i == 0 {
			first = tag
		}
	}
	uassert.Error(t, g.Commit("", alice, CommitTag("", alice, bob, 50, pairAB), 1), "full")
	must(t, g.Commit("", alice, first, 2)) // renewing is not adding
	must(t, g.Withdraw("", alice, first))
	commit(t, g, "", alice, bob, 50, pairAB, 3)
	uassert.Equal(t, MaxCommits, len(g.Commitments("", alice)))

	uassert.Error(t, g.Commit("", alice, "nothex", 1))
	uassert.Error(t, g.Commit("", alice, strings.Repeat("AB", 32), 1), "uppercase is a second spelling")
	uassert.Error(t, g.Withdraw("", bob, first), "only your own")
	dir := DirKey(pairAB, alice, bob)
	_, err := g.Reveal("", bob, alice, dir, 50, -50, 4)
	uassert.Error(t, err, "a veto is public, never private")
	_, err = g.Reveal("", bob, alice, "short", 50, 50, 4)
	uassert.Error(t, err)
}

// A public statement wins over an older private one: a public veto refuses
// the reveal, a public positive edge is kept as it is.
func TestPublicWinsOverPrivate(t *testing.T) {
	g := newRoot(t)
	commit(t, g, "", alice, bob, 70, pairAB, 1)
	dir := DirKey(pairAB, alice, bob)
	set(t, g, "", alice, bob, -10, 2)
	_, err := g.Reveal("", bob, alice, dir, 70, 60, 3)
	uassert.Error(t, err)
	uassert.Equal(t, 1, len(g.Commitments("", alice)), "the veto keeps the commitment unanswered")

	set(t, g, "", alice, bob, 90, 4)
	rv, err := g.Reveal("", bob, alice, dir, 70, 60, 5)
	must(t, err)
	uassert.Equal(t, 1, len(rv.Edges), "only bob's edge was missing")
	e, _ := g.Edge("", alice, bob)
	uassert.Equal(t, 90, e.Weight, "alice's public edge stands")
	uassert.Equal(t, 60, g.Mutual("", alice, bob))
}

func TestPublicKeys(t *testing.T) {
	g := newRoot(t)
	k := strings.Repeat("0f", 32)
	must(t, g.SetPublicKey(alice, k))
	got, ok := g.View().PublicKey(alice)
	uassert.True(t, ok)
	uassert.Equal(t, k, got)
	uassert.Error(t, g.SetPublicKey(alice, "0F"))
	for _, low := range lowOrder {
		uassert.Error(t, g.SetPublicKey(bob, low), low)
		high := low[:62] + string("89abcdef"[low[62]-'0']) + low[63:]
		uassert.Error(t, g.SetPublicKey(bob, high), high)
	}

	child, err := NewChild("x:", g.View(), Options{})
	must(t, err)
	uassert.Error(t, child.SetPublicKey(bob, k), "keys are global")
	got, _ = child.PublicKey(alice)
	uassert.Equal(t, k, got, "a child reads its parent's keys")

	must(t, g.SetPublicKey(alice, ""))
	_, ok = child.PublicKey(alice)
	uassert.False(t, ok)
}

// A paused generation strands no commitment once its heir exposes the five
// private calls: an heir graph answers every one of them while the rows
// still sit in the paused parent, and a later Migrate never brings back what
// the heir already withdrew, swept or consumed (Absorb keeps the heir's own
// rows, tombstones included). What the five calls need from an heir realm is
// in r/moul/affinity/README.md.
func TestHeirAnswersEveryPrivateCall(t *testing.T) {
	parent := newRoot(t)
	key := strings.Repeat("0f", 32)
	must(t, parent.SetPublicKey(alice, key))
	commit(t, parent, "", alice, bob, 70, pairAB, 10)
	carolTag := commit(t, parent, "", carol, bob, 40, pairAC, 10)
	daveTag := commit(t, parent, "", dave, bob, 30, pairAC, 1)
	must(t, parent.Pause("gno.land/r/heir"))
	uassert.Error(t, parent.Withdraw("", carol, carolTag), "a paused graph refuses its own private calls")

	heir, err := NewChild("", parent.View(), Options{Heir: true})
	must(t, err)
	now := int64(1 + CommitTTL + 1) // dave's (block 1) has expired, alice's (block 10) has not
	must(t, heir.SetPublicKey(bob, key))
	must(t, heir.Withdraw("", carol, carolTag))
	must(t, heir.Sweep("", dave, daveTag, now))
	erinTag := commit(t, heir, "", erin, bob, 20, pairAC, now)
	_, err = heir.Reveal("", bob, alice, DirKey(pairAB, alice, bob), 70, 80, now)
	must(t, err)
	check := func(when string) {
		uassert.Equal(t, 70, heir.Mutual("", alice, bob), when)
		for _, a := range []address{alice, carol, dave} {
			uassert.Equal(t, 0, len(heir.Commitments("", a)), when+": "+a.String())
		}
		uassert.Equal(t, 1, len(heir.Commitments("", erin)), when)
		uassert.Equal(t, erinTag, heir.Commitments("", erin)[0].Tag, when)
		for _, a := range []address{alice, bob} {
			got, ok := heir.PublicKey(a)
			uassert.True(t, ok && got == key, when)
		}
	}
	check("before the migration")

	for {
		rows, err := parent.Migrate("gno.land/r/heir", lineage.MaxMigrate)
		must(t, err)
		if len(rows) == 0 {
			break
		}
		_, err = heir.Absorb(rows)
		must(t, err)
	}
	uassert.Equal(t, 0, parent.LocalSize())
	check("after the migration")
}

// Commitments are rows like any other: a child that owns its scopes hides
// its parent's there, and an heir receives them by Migrate and answers them.
func TestPrivateComposesWithLineage(t *testing.T) {
	parent := newRoot(t)
	commit(t, parent, "x:", alice, bob, 70, pairAB, 1)
	child, err := NewChild("x:", parent.View(), Options{})
	must(t, err)
	uassert.Equal(t, 0, len(child.Commitments("x:", alice)), "masked in the child's own scope")

	commit(t, parent, "", alice, bob, 70, pairAB, 1)
	must(t, parent.Pause("gno.land/r/heir"))
	heir, err := NewChild("", parent.View(), Options{Heir: true})
	must(t, err)
	for {
		rows, err := parent.Migrate("gno.land/r/heir", lineage.MaxMigrate)
		must(t, err)
		if len(rows) == 0 {
			break
		}
		_, err = heir.Absorb(rows)
		must(t, err)
	}
	uassert.Equal(t, 0, parent.LocalSize())
	_, err = heir.Reveal("", bob, alice, DirKey(pairAB, alice, bob), 70, 80, 3)
	must(t, err)
	uassert.Equal(t, 70, heir.Mutual("", alice, bob))
	uassert.Equal(t, 1, len(heir.Commitments("x:", alice)), "the other scope's commitment came along")
}
