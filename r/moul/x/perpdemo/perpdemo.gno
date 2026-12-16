// Package perpdemo is a one-market perpetual futures exchange, a demo of the
// p/moul/x/perp library. A vault is the counterparty of every trade, the
// way Hyperliquid's HLP is: traders deposit ugnot, open a long or a short
// against it, close, withdraw; anyone may liquidate a position below
// maintenance margin. The oracle is mocked: the owner sets the price.
//
// The realm moves coins and names the caller; every number is the library's.
package perpdemo

import (
	"chain"
	"chain/banker"
	"chain/runtime"
	"chain/runtime/unsafe"
	"strconv"

	"gno.land/p/moul/kit/num/v0"
	"gno.land/p/moul/kit/ui/v0"
	"gno.land/p/moul/md/v0"
	"gno.land/p/moul/x/envelope/v0"
	"gno.land/p/moul/x/perp/v0"
	"gno.land/p/nt/ownable/v0"
)

const (
	denom = "ugnot"
	// startPrice is 50,000 GNOT per BTC, in ugnot.
	startPrice = 50_000_000_000
	// fallbackOwner owns the realm when init runs outside a transaction,
	// which only happens under gno test.
	fallbackOwner address = "g1manfred47kzduec920z88wfr64ylksmdcedlf5" // @moul
)

var params = perp.Params{
	MaxLeverage:     10,
	MaintenanceBps:  500, // 5%
	MaxFundingPPM:   100, // 0.01% per interval at full skew
	FundingInterval: 100, // blocks
	VaultLeverage:   1,

	WithdrawCooldown: 20,   // blocks
	KeeperRewardBps:  2500, // 25% of a liquidated position's remaining equity
}

var (
	owner  *ownable.Ownable
	market *perp.Market
)

func init() {
	deployer := unsafe.OriginCaller()
	if deployer == "" {
		deployer = fallbackOwner
	}
	owner = ownable.NewWithAddress(deployer)
	market = newMarket()
}

func newMarket() *perp.Market {
	m, err := perp.NewMarket("BTC-GNOT", params, startPrice, runtime.ChainHeight())
	must(err)
	return m
}

func must(err error) {
	if err != nil {
		panic(err.Error())
	}
}

// caller is the account that called us.
func caller(cur realm) address {
	if !cur.IsCurrent() {
		panic("spoofed realm")
	}
	return cur.Previous().Address()
}

// paid reads the ugnot attached to this call, from a wallet only: a realm in
// between would receive the coins itself and could call here repeatedly.
func paid(cur realm) (address, int64) {
	if !cur.IsCurrent() {
		panic("spoofed realm")
	}
	if !cur.Previous().IsUserCall() {
		panic("call this straight from a wallet, with -send")
	}
	return cur.Previous().Address(), envelope.Only(denom)
}

// Deposit credits the ugnot sent with the call to the caller's free balance.
func Deposit(cur realm) {
	who, amount := paid(cur)
	must(market.Deposit(who, amount))
	chain.Emit("Deposit", "trader", who.String(), "amount", strconv.FormatInt(amount, 10))
}

// Withdraw sends amount ugnot of the caller's free balance back to them.
func Withdraw(cur realm, amount int64) {
	who := caller(cur)
	must(market.Withdraw(who, amount))
	bnk := banker.NewBanker(banker.BankerTypeRealmSend, cur)
	bnk.SendCoins(cur.Address(), who, chain.NewCoins(chain.NewCoin(denom, amount)))
	chain.Emit("Withdraw", "trader", who.String(), "amount", strconv.FormatInt(amount, 10))
}

// VaultDeposit puts the ugnot sent with the call into the vault, the
// counterparty of every trade, and mints shares at the current share price.
// The vault's PnL accrues to that price. Shares are locked for
// params.WithdrawCooldown blocks after the last deposit.
func VaultDeposit(cur realm) {
	who, amount := paid(cur)
	shares, err := market.VaultDeposit(who, amount, runtime.ChainHeight())
	must(err)
	chain.Emit("VaultDeposit", "lp", who.String(), "amount", strconv.FormatInt(amount, 10),
		"shares", strconv.FormatInt(shares, 10))
}

// VaultWithdraw burns shares and sends their value in ugnot to the caller.
func VaultWithdraw(cur realm, shares int64) {
	who := caller(cur)
	amount, err := market.VaultWithdraw(who, shares, runtime.ChainHeight())
	must(err)
	bnk := banker.NewBanker(banker.BankerTypeRealmSend, cur)
	bnk.SendCoins(cur.Address(), who, chain.NewCoins(chain.NewCoin(denom, amount)))
	chain.Emit("VaultWithdraw", "lp", who.String(), "shares", strconv.FormatInt(shares, 10),
		"amount", strconv.FormatInt(amount, 10))
}

// Open opens a position of size micro-BTC (negative is short), locking
// margin ugnot of the caller's free balance, at the oracle price.
func Open(cur realm, size, margin int64) {
	who := caller(cur)
	must(market.Open(who, size, margin, runtime.ChainHeight()))
	chain.Emit("Open", "trader", who.String(), "size", strconv.FormatInt(size, 10),
		"margin", strconv.FormatInt(margin, 10), "price", strconv.FormatInt(market.Price(), 10))
}

// Close settles the caller's position against the vault, into the free
// balance. It returns the gain in ugnot, negative for a loss.
func Close(cur realm) int64 {
	who := caller(cur)
	gain, err := market.Close(who, runtime.ChainHeight())
	must(err)
	chain.Emit("Close", "trader", who.String(), "gain", strconv.FormatInt(gain, 10))
	return gain
}

// Liquidate closes trader's position when it is below maintenance margin.
// Anyone may call it: the caller, the keeper, gets params.KeeperRewardBps of
// the equity that remains, into their free balance (Withdraw it); the rest of
// the margin goes to the vault. It aborts on a healthy position. It returns
// the reward in ugnot.
func Liquidate(cur realm, trader address) int64 {
	keeper := caller(cur)
	reward, err := market.Liquidate(trader, keeper, runtime.ChainHeight())
	must(err)
	chain.Emit("Liquidate", "trader", trader.String(), "keeper", keeper.String(),
		"reward", strconv.FormatInt(reward, 10))
	return reward
}

// SetPrice is the mocked oracle: the owner sets ugnot per BTC.
func SetPrice(cur realm, price int64) {
	owner.AssertOwnedBy(caller(cur))
	must(market.SetPrice(price, runtime.ChainHeight()))
	chain.Emit("SetPrice", "price", strconv.FormatInt(price, 10))
}

// Render shows the market, the vault, the open positions and how to trade.
// untrusted-render: no caller string is stored, only addresses and int64s.
func Render(_ string) string {
	return md.H1("Perp DEX demo: "+market.Symbol()) +
		md.Paragraph("A perpetual futures market on gno.land. The vault takes the other side of every trade; "+
			"the oracle is mocked (the owner sets the price). Collateral is ugnot.") +
		renderMarket() + renderVault() + renderPositions() + renderHowTo()
}

func renderMarket() string {
	long, short := market.OpenInterest()
	t := ui.NewTable("oracle price", "funding / 100 blocks", "long OI", "short OI", "max leverage")
	t.Row(num.GNOTf(market.Price())+" per BTC", ppm(market.FundingRatePPM()),
		btc(long), btc(short), strconv.FormatInt(params.MaxLeverage, 10)+"x")
	return md.H2("Market") + t.String() + "\n"
}

func renderVault() string {
	capital, funded := market.Vault()
	t := ui.NewTable("capital", "contributed", "realized PnL", "unrealized PnL")
	t.Row(num.GNOTf(capital), num.GNOTf(funded), num.GNOTf(capital-funded), num.GNOTf(market.VaultUnrealized()))
	return md.H2("Vault") + t.String() + "\n"
}

func renderPositions() string {
	mark := market.Price()
	t := ui.NewTable("trader", "side", "size", "entry", "margin", "equity", "liquidatable")
	for _, a := range market.Traders() {
		p, _ := market.Position(a)
		side := "long"
		if p.Size < 0 {
			side = "short"
		}
		liq := "no"
		if params.Liquidatable(p, mark, market.FundingIndex()) {
			liq = "**yes**"
		}
		t.Row(ui.Addr(a), side, btc(p.Size), num.GNOTf(p.Entry), num.GNOTf(p.Margin),
			num.GNOTf(p.Equity(mark, market.FundingIndex())), liq)
	}
	return md.H2("Positions") + t.OrEmpty("No open position.") + "\n"
}

func renderHowTo() string {
	return md.H2("How to try it") +
		md.Paragraph("Sizes are micro-BTC (1000000 is one BTC), amounts are ugnot. "+
			"Deposit 10 GNOT, go long 0.0005 BTC (25 GNOT notional) on 5 GNOT margin, then close and withdraw "+
			"(add `-remote <rpc>` off a local gnodev):") +
		md.LanguageCodeBlock("sh", "CALL=\"gnokey maketx call -pkgpath gno.land/r/moul/x/perpdemo/v0 "+
			"-gas-fee 1000000ugnot -gas-wanted 5000000 -broadcast -chainid "+runtime.ChainID()+"\"\n"+
			"$CALL -func Deposit -send 10000000ugnot mykey\n"+
			"$CALL -func Open -args 500 -args 5000000 mykey\n"+
			"$CALL -func Close mykey\n"+
			"$CALL -func Withdraw -args 10000000 mykey") +
		md.Paragraph("Short with a negative size. A position whose equity falls below "+
			strconv.FormatInt(params.MaintenanceBps/100, 10)+"% of its notional can be closed by anyone with "+
			"`-func Liquidate -args <address>`.")
}

// btc formats micro-BTC.
func btc(size int64) string { return num.Dec(size, 6) + " BTC" }

// ppm formats a rate in parts per million as a percentage.
func ppm(rate int64) string { return num.Dec(rate, 4) + "%" }
