package perpdemo

import (
	"chain"
	"chain/banker"
	"testing"

	"gno.land/p/nt/ownable/v0"
	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

var (
	realmAddr = chain.PackageAddress("gno.land/r/moul/x/perpdemo/v0")
	admin     = testutils.TestAddress("admin")
	alice     = testutils.TestAddress("alice")
	bob       = testutils.TestAddress("bob")
)

func reset() {
	owner = ownable.NewWithAddress(admin)
	market = newMarket()
}

// send stages amount ugnot as the next call's envelope, already credited to
// the realm the way the chain does before the call runs.
func send(amount int64) {
	coins := chain.Coins{{denom, amount}}
	testing.IssueCoins(realmAddr, coins)
	testing.SetOriginSend(coins)
}

func TestTradeRoundTrip(cur realm, t *testing.T) {
	reset()

	send(100_000_000)
	testing.SetRealm(testing.NewUserRealm(admin))
	FundVault(cross(cur))

	send(10_000_000)
	testing.SetRealm(testing.NewUserRealm(alice))
	Deposit(cross(cur))
	testing.SetRealm(testing.NewUserRealm(alice))
	Open(cross(cur), 500, 5_000_000) // 0.0005 BTC long, 5x

	testing.SetRealm(testing.NewUserRealm(admin))
	SetPrice(cross(cur), 55_000_000_000) // +10%

	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.Equal(t, int64(2_500_000), Close(cross(cur)))
	uassert.Equal(t, int64(12_500_000), market.Balance(alice))

	testing.SetRealm(testing.NewUserRealm(alice))
	Withdraw(cross(cur), 12_500_000)
	uassert.Equal(t, int64(12_500_000), banker.NewReadonlyBanker().GetCoins(alice).AmountOf(denom))
	uassert.Equal(t, int64(97_500_000), market.Held())
}

func TestLiquidate(cur realm, t *testing.T) {
	reset()
	send(100_000_000)
	testing.SetRealm(testing.NewUserRealm(admin))
	FundVault(cross(cur))
	send(5_000_000)
	testing.SetRealm(testing.NewUserRealm(alice))
	Deposit(cross(cur))
	testing.SetRealm(testing.NewUserRealm(alice))
	Open(cross(cur), -1000, 5_000_000) // 0.001 BTC short, 10x

	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.AbortsContains(t, cur, "above maintenance", func() { Liquidate(cross(cur), alice) })

	testing.SetRealm(testing.NewUserRealm(admin))
	SetPrice(cross(cur), 54_000_000_000) // +8%, equity 1 GNOT < 2.7 GNOT maintenance

	testing.SetRealm(testing.NewUserRealm(bob))
	Liquidate(cross(cur), alice)
	_, open := market.Position(alice)
	uassert.False(t, open)
	capital, _ := market.Vault()
	uassert.Equal(t, int64(105_000_000), capital)
}

func TestRefusals(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "ownable", func() { SetPrice(cross(cur), 1) })
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "-send", func() { Deposit(cross(cur)) })
	testing.SetRealm(testing.NewCodeRealm("gno.land/r/test/relay"))
	uassert.AbortsContains(t, cur, "straight from a wallet", func() { Deposit(cross(cur)) })
	testing.SetRealm(testing.NewUserRealm(alice))
	uassert.AbortsContains(t, cur, "exceeds free balance", func() { Withdraw(cross(cur), 1) })
}

func ExampleRender() {
	reset()
	print(Render(""))
	// Output:
}
