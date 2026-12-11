package gen1

import (
	"strings"
	"testing"

	"gno.land/p/moul/affinity/graph/v0"
	"gno.land/p/nt/uassert/v0"
)

// Through the realm, every private write is the caller's: a commitment is
// stored under the caller, only its author withdraws it, anybody sweeps it
// once expired, and a paused graph takes none.
func TestPrivateThroughTheRealm(cur realm, t *testing.T) {
	reset()
	pair := strings.Repeat("ab", 32)
	tagA := graph.CommitTag("", alice, bob, 70, graph.DirKey(pair, alice, bob))

	testing.SetRealm(testing.NewUserRealm(alice))
	Commit(cross(cur), "", tagA)
	uassert.Equal(t, 1, len(Reader().Commitments("", alice)))

	testing.SetRealm(testing.NewUserRealm(stranger))
	uassert.AbortsContains(t, cur, "no such commitment", func() { Withdraw(cross(cur), "", tagA) })
	testing.SetRealm(testing.NewUserRealm(stranger))
	uassert.AbortsContains(t, cur, "revealable until", func() { Sweep(cross(cur), "", alice, tagA) })

	// bob answers with his own direction key instead of alice's: nothing.
	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.AbortsContains(t, cur, "no matching commitment", func() {
		Reveal(cross(cur), "", alice, graph.DirKey(pair, bob, alice), 70, 60, "")
	})

	testing.SkipHeights(graph.CommitTTL + 1)
	testing.SetRealm(testing.NewUserRealm(stranger))
	Sweep(cross(cur), "", alice, tagA)
	uassert.Equal(t, 0, len(Reader().Commitments("", alice)))

	testing.SetRealm(testing.NewUserRealm(alice))
	Commit(cross(cur), "", tagA)
	Withdraw(cross(cur), "", tagA)
	uassert.Equal(t, 0, Rows())

	testing.SetRealm(testing.NewUserRealm(Owner()))
	Pause(cross(cur), testHeir)
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "paused", func() { Commit(cross(cur), "", tagA) })
}
