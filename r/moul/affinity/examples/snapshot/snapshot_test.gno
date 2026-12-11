package snapshot

import (
	"testing"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

var (
	alice = testutils.TestAddress("alice")
	bob   = testutils.TestAddress("bob")
)

// A write after a close is invisible through that round, and only the last
// Keep rounds stay readable.
func TestRoundsPinTheStandings(cur realm, t *testing.T) {
	testing.SetRealm(testing.NewUserRealm(alice))
	Set(cross(cur), bob, 80)
	testing.SetRealm(testing.NewUserRealm(bob))
	Set(cross(cur), alice, 60)
	Close(cross(cur))
	uassert.AbortsContains(t, cur, "the round runs until block", func() { Close(cross(cur)) })

	Set(cross(cur), alice, -10)
	r1, ok := Round(1)
	uassert.True(t, ok)
	uassert.Equal(t, 60, r1.Mutual("", alice, bob), "round 1 closed before the veto")
	uassert.Equal(t, 0, Live().Mutual("", alice, bob))

	for i := 0; i < Keep; i++ {
		testing.SkipHeights(RoundBlocks)
		Close(cross(cur))
	}
	_, ok = Round(1)
	uassert.False(t, ok, "round 1 was dropped to keep the last Keep")
	last, ok := Round(Keep + 1)
	uassert.True(t, ok)
	uassert.Equal(t, 0, last.Mutual("", alice, bob))
	uassert.Equal(t, Keep, g.Snapshots())
}

func ExampleRender() {
	print(Render(""))
	// Output:
	// # A contest, in rounds
	// Declare affinities here; anyone closes a round once 100 blocks have passed, and its standings are pinned. Rounds closed: 5. Append `:<address>` to compare an address at the last close and now.
	//
	// [Declare an affinity](/r/moul/affinity/examples/snapshot/v0$help&func=Set&to=&weight=50) · [Close the round](/r/moul/affinity/examples/snapshot/v0$help&func=Close)
}
