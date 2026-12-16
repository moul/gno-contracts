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
	// A perpetual futures exchange on gno.land, in the style of Hyperliquid. An LP vault takes the other side of every trade and its PnL accrues to the share price. Collateral is ugnot. The source of every number below is readable on chain: `gno.land/p/moul/x/perp/v0` and this realm.
	//
	// **DEMO ORACLE.** The price is not a market feed: the realm owner sets it by hand with `SetPrice`. Nothing here is audited or meant for real money.
	//
	// ## Markets
	// | market | demo oracle price | funding / 100 blocks | long OI | short OI | open interest | max leverage |
	// | --- | --- | --- | --- | --- | --- | --- |
	// | BTC-GNOT | 50000 GNOT per BTC | 0% | 0 BTC | 0 BTC | 0 GNOT | 10x |
	//
	// ## Vault
	// TVL is capital plus the traders' unrealized losses minus their gains. A share is worth TVL / shares, starting at 1. Shares unlock 20 blocks after an LP's last deposit.
	//
	// | TVL (NAV) | capital | net LP deposits | realized PnL | unrealized PnL | shares | share price |
	// | --- | --- | --- | --- | --- | --- | --- |
	// | 0 GNOT | 0 GNOT | 0 GNOT | 0 GNOT | 0 GNOT | 0 | 1 |
	//
	// ## Liquidity providers
	// *No LP yet: the first `VaultDeposit` opens the market.*
	//
	// ## Positions
	// *No open position.*
	//
	// ## How to try it
	// Sizes are micro-BTC (1000000 is one BTC), amounts are ugnot. Seed the vault with 100 GNOT, deposit 10 GNOT, go long 0.0005 BTC (25 GNOT notional) on 5 GNOT margin, then close and withdraw (add `-remote <rpc>` off a local gnodev):
	//
	// ```sh
	// CALL="gnokey maketx call -pkgpath gno.land/r/moul/x/perpdemo/v0 -gas-fee 1000000ugnot -gas-wanted 5000000 -broadcast -chainid dev"
	// $CALL -func VaultDeposit -send 100000000ugnot mykey
	// $CALL -func Deposit -send 10000000ugnot mykey
	// $CALL -func Open -args 500 -args 5000000 mykey
	// $CALL -func Close mykey
	// $CALL -func Withdraw -args 10000000 mykey
	// $CALL -func VaultWithdraw -args <shares> mykey
	// ```
	// Short with a negative size. A position whose equity falls below 5% of its notional can be liquidated by anyone with `-func Liquidate -args <address>`: the caller keeps 25% of what remains of the margin, in their free balance, and the vault gets the rest.
}

// ExampleRender_positions shows a long in profit and a short near liquidation.
func ExampleRender_positions() {
	reset()
	_, err := market.VaultDeposit(bob, 100_000_000, 0)
	must(err)
	must(market.Deposit(alice, 10_000_000))
	must(market.Deposit(bob, 5_000_000))
	must(market.Open(alice, 1000, 10_000_000, 0))
	must(market.Open(bob, -500, 5_000_000, 0))
	must(market.SetPrice(54_000_000_000, 0))
	print(renderMarket() + renderVault() + renderLPs() + renderPositions())
	// Output:
	// ## Markets
	// | market | demo oracle price | funding / 100 blocks | long OI | short OI | open interest | max leverage |
	// | --- | --- | --- | --- | --- | --- | --- |
	// | BTC-GNOT | 54000 GNOT per BTC | 0.0033% | 0.001 BTC | 0.0005 BTC | 81 GNOT | 10x |
	//
	// ## Vault
	// TVL is capital plus the traders' unrealized losses minus their gains. A share is worth TVL / shares, starting at 1. Shares unlock 20 blocks after an LP's last deposit.
	//
	// | TVL (NAV) | capital | net LP deposits | realized PnL | unrealized PnL | shares | share price |
	// | --- | --- | --- | --- | --- | --- | --- |
	// | 98 GNOT | 100 GNOT | 100 GNOT | 0 GNOT | -2 GNOT | 100 | 0.98 |
	//
	// ## Liquidity providers
	// | LP | shares | value |
	// | --- | --- | --- |
	// | `g1vfhkyh…vdhu` | 100 | 98 GNOT |
	//
	// ## Positions
	// | trader | side | size | entry | margin | equity | liquidatable |
	// | --- | --- | --- | --- | --- | --- | --- |
	// | `g1v9kxjc…40gh` | long | 0.001 BTC | 50000 GNOT | 10 GNOT | 14 GNOT | no |
	// | `g1vfhkyh…vdhu` | short | -0.0005 BTC | 50000 GNOT | 5 GNOT | 3 GNOT | no |
}
