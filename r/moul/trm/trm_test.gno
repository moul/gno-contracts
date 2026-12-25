package trm

import (
	"strings"
	"testing"

	ptrm "gno.land/p/moul/trm/v0"
	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

var (
	admin = testutils.TestAddress("admin")
	alice = testutils.TestAddress("alice")
	bob   = testutils.TestAddress("bob")
	carol = testutils.TestAddress("carol")
	dave  = testutils.TestAddress("dave")
	eve   = testutils.TestAddress("eve")   // the candidate
	frank = testutils.TestAddress("frank") // never a member
)

// genesis restarts the currency with who as its first member, the way init
// admits the MsgAddPackage signer (OriginCaller is empty under gno test).
func genesis(who address) {
	reset()
	admit(who, acct(who), synced)
}

// Switching accounts is written inline: testing.SetRealm only governs the
// crossing calls made from the frame that called it. The whole story is one
// test because the block clock resets between test functions.
func TestScenario(cur realm, t *testing.T) {
	genesis(admin)
	t0 := synced
	ref := ptrm.New(money.P, 0) // the library, tested on its own, as the oracle
	testing.SetRealm(testing.NewUserRealm(admin))
	for _, who := range []address{alice, bob, carol, dave} {
		Seed(cross(cur), who)
	}
	uassert.Equal(t, int64(5), MemberCount())
	uassert.AbortsContains(t, cur, "bootstrap is over", func() { Seed(cross(cur), eve) })

	// eve needs five certifications from members, each issuer once an hour.
	for _, who := range []address{admin, alice, bob, carol} {
		testing.SetRealm(testing.NewUserRealm(who))
		Certify(cross(cur), eve)
	}
	uassert.AbortsContains(t, cur, "one certification per hour", func() { Certify(cross(cur), frank) })
	testing.SetRealm(testing.NewUserRealm(eve))
	uassert.AbortsContains(t, cur, "4 valid certifications, 5 needed", func() { Join(cross(cur)) })
	uassert.AbortsContains(t, cur, "only a member may certify", func() { Certify(cross(cur), frank) })
	testing.SetRealm(testing.NewUserRealm(dave))
	Certify(cross(cur), eve)
	testing.SetRealm(testing.NewUserRealm(eve))
	Join(cross(cur))
	uassert.Equal(t, int64(6), MemberCount())
	uassert.Equal(t, int64(0), MonetaryMass())

	// The first reevaluation is due a week in, at the 168th hourly UD: 167 UDs
	// of 11.48 for 6 members make M = 1,150,296; c² * M = 2740.35 rounds to
	// 2740, / (6 members * 168 UDs per week) = 2, so the 168th UD is 11.50.
	testing.SkipHeights(168 * dtUD / 5) // 5 s blocks
	Reevaluate(cross(cur))
	share := int64(167*1148 + 1150)
	uassert.Equal(t, int64(1150), CurrentUD())
	uassert.Equal(t, 6*share, MonetaryMass())
	uassert.Equal(t, share, BalanceOf(alice))
	uassert.Equal(t, "167.70 DU", BalanceDU(alice))

	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.Equal(t, share, ClaimDU(cross(cur)))
	uassert.Equal(t, int64(0), ClaimDU(cross(cur)))
	Transfer(cross(cur), bob, 1000)
	TransferDU(cross(cur), frank, 1500) // 1.5 UD of 11.50
	uassert.Equal(t, share-1000-1725, BalanceOf(alice))
	uassert.Equal(t, share+1000, BalanceOf(bob)) // bob's unclaimed counts
	uassert.Equal(t, int64(1725), BalanceOf(frank))
	uassert.Equal(t, "1.50 DU", BalanceDU(frank))
	testing.SetRealm(testing.NewUserRealm(frank))
	uassert.AbortsContains(t, cur, "is not a member", func() { ClaimDU(cross(cur)) })
	uassert.True(t, strings.Contains(Render(frank.String()), "- balance: 17.25 TRMD, 1.50 DU\n- not a member: 0 of 5"))
	uassert.True(t, strings.HasSuffix(Render("[x](y)"), "\nNot an address.\n"))

	// alice renews with five fresh certifications; the others lapse.
	for _, who := range []address{admin, bob, carol, dave, eve} {
		testing.SetRealm(testing.NewUserRealm(who))
		Certify(cross(cur), alice)
	}
	testing.SetRealm(testing.NewUserRealm(alice))
	Renew(cross(cur))
	testing.SkipHeights((membership-168*dtUD)/5 + 1)
	Reevaluate(cross(cur))
	uassert.Equal(t, int64(1), MemberCount())
	uassert.True(t, CurrentUD() > 1150, "three more reevaluations")
	// The five lapsed at t0+30 days, so they counted in every UD before it and
	// carol, who never claimed, was paid all of them.
	ref.Tick(t0+membership-1, 6)
	uassert.Equal(t, ref.Unclaimed(1), BalanceOf(carol))
	ref.Tick(synced, 1)
	uassert.Equal(t, ref.Mass, MonetaryMass())
	// Every UD ever created is either minted or still owed to alice.
	uassert.Equal(t, MonetaryMass(), token.TotalSupply()+money.Unclaimed(accounts[alice].first))
}

func ExampleRender() {
	who := testutils.TestAddress("deployer")
	genesis(who)
	print(Render(who.String()))
	// Output:
	// # Universal dividend, a TRM demo
	//
	// A universal dividend (UD) is money created at a regular interval, the same amount for every member, so that every member co-creates the currency. Its amount follows the money per member, so no generation is favoured over another: see the [Relative Theory of Money](https://trm.creationmonetaire.info).
	//
	// - members (N): 1
	// - monetary mass (M): 0.00 TRMD
	// - current UD: 11.48 TRMD, created every hour, reevaluated every 7 days
	// - money per member (M/N): 0.00 DU
	// - as of 2009-02-13T23:31:30Z; `Reevaluate` brings it up to date
	//
	// ## g1v3jhqmr009jhyh6lta047h6lta047h6lur0t0x
	//
	// - balance: 0.00 TRMD, 0.00 DU
	// - member until 2009-03-15T23:31:30Z
}
