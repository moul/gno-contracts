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
	VaultDeposit(cross(cur))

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
	VaultDeposit(cross(cur))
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
	// Equity is 1 GNOT: the keeper gets 25% of it, the vault the other 4.75.
	uassert.Equal(t, int64(250_000), Liquidate(cross(cur), alice))
	_, open := market.Position(alice)
	uassert.False(t, open)
	capital, _ := market.Vault()
	uassert.Equal(t, int64(104_750_000), capital)
	uassert.Equal(t, int64(250_000), market.Balance(bob))
}

func TestVaultShares(cur realm, t *testing.T) {
	reset()
	send(100_000_000)
	testing.SetRealm(testing.NewUserRealm(bob))
	VaultDeposit(cross(cur))
	uassert.Equal(t, int64(100_000_000), market.Shares(bob))

	testing.SetRealm(testing.NewUserRealm(bob))
	uassert.AbortsContains(t, cur, "cooldown", func() { VaultWithdraw(cross(cur), 1) })

	testing.SkipHeights(params.WithdrawCooldown)
	testing.SetRealm(testing.NewUserRealm(bob))
	VaultWithdraw(cross(cur), 40_000_000)
	uassert.Equal(t, int64(40_000_000), banker.NewReadonlyBanker().GetCoins(bob).AmountOf(denom))
	uassert.Equal(t, int64(60_000_000), market.Shares(bob))
	uassert.Equal(t, int64(60_000_000), market.Held())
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
	// # Perp DEX demo: BTC-GNOT
	// A perpetual futures market on gno.land. The vault takes the other side of every trade; the oracle is mocked (the owner sets the price). Collateral is ugnot.
	//
	// ## Market
	// | oracle price | funding / 100 blocks | long OI | short OI | max leverage |
	// | --- | --- | --- | --- | --- |
	// | 50000 GNOT per BTC | 0% | 0 BTC | 0 BTC | 10x |
	//
	// ## Vault
	// | capital | contributed | realized PnL | unrealized PnL |
	// | --- | --- | --- | --- |
	// | 0 GNOT | 0 GNOT | 0 GNOT | 0 GNOT |
	//
	// ## Positions
	// *No open position.*
	//
	// ## How to try it
	// Sizes are micro-BTC (1000000 is one BTC), amounts are ugnot. Deposit 10 GNOT, go long 0.0005 BTC (25 GNOT notional) on 5 GNOT margin, then close and withdraw (add `-remote <rpc>` off a local gnodev):
	//
	// ```sh
	// CALL="gnokey maketx call -pkgpath gno.land/r/moul/x/perpdemo/v0 -gas-fee 1000000ugnot -gas-wanted 5000000 -broadcast -chainid dev"
	// $CALL -func Deposit -send 10000000ugnot mykey
	// $CALL -func Open -args 500 -args 5000000 mykey
	// $CALL -func Close mykey
	// $CALL -func Withdraw -args 10000000 mykey
	// ```
	// Short with a negative size. A position whose equity falls below 5% of its notional can be closed by anyone with `-func Liquidate -args <address>`.
}

// ExampleRender_positions shows a long in profit and a short near liquidation.
func ExampleRender_positions() {
	reset()
	must(market.FundVault(100_000_000))
	must(market.Deposit(alice, 10_000_000))
	must(market.Deposit(bob, 5_000_000))
	must(market.Open(alice, 1000, 10_000_000, 0))
	must(market.Open(bob, -500, 5_000_000, 0))
	must(market.SetPrice(54_000_000_000, 0))
	print(renderMarket() + renderVault() + renderPositions())
	// Output:
	// ## Market
	// | oracle price | funding / 100 blocks | long OI | short OI | max leverage |
	// | --- | --- | --- | --- | --- |
	// | 54000 GNOT per BTC | 0.0033% | 0.001 BTC | 0.0005 BTC | 10x |
	//
	// ## Vault
	// | capital | contributed | realized PnL | unrealized PnL |
	// | --- | --- | --- | --- |
	// | 100 GNOT | 100 GNOT | 0 GNOT | -2 GNOT |
	//
	// ## Positions
	// | trader | side | size | entry | margin | equity | liquidatable |
	// | --- | --- | --- | --- | --- | --- | --- |
	// | `g1v9kxjc…40gh` | long | 0.001 BTC | 50000 GNOT | 10 GNOT | 14 GNOT | no |
	// | `g1vfhkyh…vdhu` | short | -0.0005 BTC | 50000 GNOT | 5 GNOT | 3 GNOT | no |
}
