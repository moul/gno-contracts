package graph

import (
	"testing"

	"gno.land/p/nt/uassert/v0"
)

func TestDecay(t *testing.T) {
	const H = HalfLife
	cases := []struct {
		x        int
		age, hl  int64
		expected int
	}{
		{10000, 0, H, 10000},
		{10000, H / 2, H, 7500}, // linear between whole half-lives
		{10000, H, H, 5000},
		{10000, 2 * H, H, 2500},
		{10000, 3*H + H/2, H, 937},
		{10000, 20 * H, H, 0},
		{10000, 5 * H, 0, 10000}, // no half-life, no decay
		{10000, -5, H, 10000},    // a height from the future counts as fresh
		{7000, 122, H, 7000},     // a few blocks never move a weight: rounded
	}
	for _, c := range cases {
		uassert.Equal(t, c.expected, decay(c.x, c.age, c.hl))
	}
}

// An old tie ranks below a fresh one of the same weight, a rewrite at the
// same weight makes a tie fresh again, and the declared weights never move.
func TestDecayRanksFreshTiesFirst(t *testing.T) {
	g := newRoot(t)
	now := int64(3 * HalfLife)
	both(t, g, "", alice, bob, 80, 80) // at height 1: three half-lives old
	set(t, g, "", alice, carol, 80, now)
	set(t, g, "", carol, alice, 80, now)
	set(t, g, "", bob, dave, 100, now)
	set(t, g, "", dave, bob, 100, now)
	set(t, g, "", carol, erin, 90, now)
	set(t, g, "", erin, carol, 90, now)

	got := g.View().SuggestAt("", alice, 0, now)
	uassert.Equal(t, 2, len(got))
	uassert.Equal(t, erin, got[0].Addr, "through carol, a fresh tie")
	uassert.Equal(t, dave, got[1].Addr, "through bob, an old one")
	uassert.Equal(t, 80, g.Mutual("", alice, bob), "Mutual reports what was declared")

	set(t, g, "", bob, alice, 80, now) // bob says it again: fresh on his side only
	e, _ := g.read().edge("", alice, bob)
	uassert.Equal(t, now, e.rh, "alice's row carries bob's new height")
	set(t, g, "", alice, bob, 80, now)
	got = g.View().SuggestAt("", alice, 0, now)
	uassert.Equal(t, dave, got[0].Addr, "both sides refreshed: bob's 100 tie to dave leads")

	off, err := NewRoot("", Options{HalfLife: -1})
	must(t, err)
	uassert.Equal(t, int64(0), off.hl)
	_, err = NewRoot("", Options{HalfLife: MaxHalfLife + 1})
	uassert.Error(t, err)
}

// Four half-lives on, every tie is worth a sixteenth: each path's product
// rounds to a Score of 0, and the ranking must still follow the products
// (loop-2 review: dividing per term ranked such a graph by address alone).
// strong is whichever of the two candidates has the larger address, so an
// address tie-break would put it last.
func TestAgedSuggestionsStillRank(t *testing.T) {
	g := newRoot(t)
	strong, weak := carol, frank
	if strong < weak {
		strong, weak = weak, strong
	}
	both(t, g, "", alice, bob, 100, 100)
	both(t, g, "", bob, strong, 100, 100)
	both(t, g, "", alice, dave, 50, 50)
	both(t, g, "", dave, weak, 40, 40)
	got := g.View().SuggestAt("", alice, 0, 1+4*HalfLife)
	uassert.Equal(t, 2, len(got))
	uassert.Equal(t, strong, got[0].Addr)
	uassert.Equal(t, 0, got[0].Score, "shown rounded")
}

// A child decays like its parent unless told otherwise; an heir always does.
func TestChildrenInheritTheHalfLife(t *testing.T) {
	root, err := NewRoot("", Options{HalfLife: 1000})
	must(t, err)
	child, err := NewChild("x:", root.View(), Options{})
	must(t, err)
	uassert.Equal(t, int64(1000), child.hl)
	own, err := NewChild("y:", root.View(), Options{HalfLife: 50})
	must(t, err)
	uassert.Equal(t, int64(50), own.hl)
	_, err = NewChild("", root.View(), Options{Heir: true, HalfLife: 50})
	uassert.Error(t, err, "an heir keeps its parent's half-life")
}
