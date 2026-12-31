// Package perp is the arithmetic of a perpetual futures market, in int64:
// positions long and short, initial and maintenance margin, PnL, a funding
// rate driven by open-interest skew, and the liquidation threshold. Market,
// in market.gno, is the ledger built on it: trader balances, one position
// per trader, and a vault that takes the other side of every trade.
//
// Live demo: r/moul/x/perpdemo, in this repository.
//
// Units. A size is in micro base units (SizeUnit is one whole unit), signed:
// positive is long, negative is short. A price is quote units per whole base
// unit. Margin, PnL, funding and every balance are quote units. Every
// product goes through a 128-bit intermediate (xmath.MulDiv), and every
// rounding favours the protocol: what a trader gains rounds down, what a
// trader must post rounds up.
package perp

import (
	"errors"

	"gno.land/p/moul/xmath/v1"
)

const (
	// SizeUnit is one whole base unit, in the micro units a size counts.
	SizeUnit = 1_000_000
	// BpsDenom is 100% in basis points.
	BpsDenom = 10_000
	// PPM is 100% in parts per million, the unit of a funding rate.
	PPM = 1_000_000
	// MaxSize bounds a single position, so that no sum of sizes or product
	// in this package can leave an int64.
	MaxSize = 1 << 50
	// MaxPrice bounds an oracle price, so that funding can accrue for
	// millions of idle intervals without the index leaving an int64: an
	// overflow there would abort every later call, the price update included.
	MaxPrice = 1_000_000_000_000
	// MaxAccrue is the most funding intervals one accrual applies. A market
	// idle for longer catches up over the next calls instead of overflowing.
	MaxAccrue = 1_000_000
)

// Params are a market's risk settings.
type Params struct {
	MaxLeverage     int64 // initial margin is notional / MaxLeverage
	MaintenanceBps  int64 // maintenance margin, in bps of notional
	MaxFundingPPM   int64 // funding rate per interval when OI is all on one side
	FundingInterval int64 // blocks per funding period
	VaultLeverage   int64 // net open interest may reach vault capital * this

	// WithdrawCooldown is how many blocks an LP's shares stay locked after
	// their last deposit.
	WithdrawCooldown int64
	// KeeperRewardBps is the share, in bps, of a liquidated position's
	// remaining equity that goes to whoever liquidates it; the rest of the
	// margin goes to the vault.
	KeeperRewardBps int64
}

// Validate refuses settings under which a position could be opened already
// liquidatable, or funding could never accrue.
func (p Params) Validate() error {
	switch {
	case p.MaxLeverage < 1:
		return errors.New("perp: MaxLeverage must be at least 1")
	case p.MaintenanceBps < 1:
		return errors.New("perp: MaintenanceBps must be positive")
	case p.MaxLeverage*p.MaintenanceBps >= BpsDenom:
		return errors.New("perp: maintenance margin must stay below initial margin")
	case p.MaxFundingPPM < 0 || p.MaxFundingPPM > PPM:
		return errors.New("perp: MaxFundingPPM must be within 0..1000000")
	case p.FundingInterval < 1:
		return errors.New("perp: FundingInterval must be at least one block")
	case p.VaultLeverage < 1:
		return errors.New("perp: VaultLeverage must be at least 1")
	case p.WithdrawCooldown < 0:
		return errors.New("perp: WithdrawCooldown must not be negative")
	case p.KeeperRewardBps < 0 || p.KeeperRewardBps > BpsDenom:
		return errors.New("perp: KeeperRewardBps must be within 0..10000")
	}
	return nil
}

// Position is one trader's exposure.
type Position struct {
	Size         int64 // micro base units, positive long, negative short
	Entry        int64 // price at open
	Margin       int64 // collateral locked, in quote units
	FundingIndex int64 // the market's funding index at open
}

// Notional is |size| * price, rounded up.
func Notional(size, price int64) int64 {
	return xmath.MulDivUp(abs(size), price, SizeUnit)
}

// InitialMargin is the least margin that opens size at price.
func (p Params) InitialMargin(size, price int64) int64 {
	return xmath.MulDivUp(Notional(size, price), 1, p.MaxLeverage)
}

// MaintenanceMargin is the equity below which the position is liquidatable.
func (p Params) MaintenanceMargin(size, price int64) int64 {
	return xmath.MulDivUp(Notional(size, price), p.MaintenanceBps, BpsDenom)
}

// PnL is the trader's gain at mark, negative for a loss, rounded down.
func (pos Position) PnL(mark int64) int64 {
	return mulDivFloor(pos.Size, mark-pos.Entry, SizeUnit)
}

// Funding is what the trader gained from funding since open, negative when
// the trader paid, rounded down. index is the market's index now.
func (pos Position) Funding(index int64) int64 {
	return mulDivFloor(pos.Size, pos.FundingIndex-index, SizeUnit)
}

// Equity is margin plus PnL plus funding. It may be negative: that is bad
// debt, a loss beyond the margin that the counterparty absorbs.
func (pos Position) Equity(mark, index int64) int64 {
	return pos.Margin + pos.PnL(mark) + pos.Funding(index)
}

// Liquidatable reports whether equity has fallen below maintenance margin.
func (p Params) Liquidatable(pos Position, mark, index int64) bool {
	return pos.Equity(mark, index) < p.MaintenanceMargin(pos.Size, mark)
}

// FundingRatePPM is the funding rate per interval for the given open
// interest, in ppm of price: maxPPM scaled by the skew (long-short)/(long+short).
// Positive means longs pay shorts. The counterparty of every trade holds the
// net skew, so the funding the crowded side pays is what it earns for that.
func FundingRatePPM(long, short, maxPPM int64) int64 {
	if long < 0 || short < 0 {
		panic("perp: negative open interest")
	}
	if long+short == 0 {
		return 0
	}
	return mulDivTrunc(long-short, maxPPM, long+short)
}

// AccrueIndex moves the funding index by periods intervals at ratePPM of
// price. Longs pay as the index rises, shorts pay as it falls.
func AccrueIndex(index, price, ratePPM, periods int64) int64 {
	return index + mulDivTrunc(mulDivTrunc(price, ratePPM, PPM), periods, 1)
}

func abs(v int64) int64 {
	if v < 0 {
		return -v
	}
	return v
}

// mulDivFloor is a*b/c rounded toward negative infinity, for c > 0.
func mulDivFloor(a, b, c int64) int64 {
	if (a < 0) != (b < 0) && a != 0 && b != 0 {
		return -xmath.MulDivUp(abs(a), abs(b), c)
	}
	return xmath.MulDiv(abs(a), abs(b), c)
}

// mulDivTrunc is a*b/c rounded toward zero, for c > 0.
func mulDivTrunc(a, b, c int64) int64 {
	q := xmath.MulDiv(abs(a), abs(b), c)
	if (a < 0) != (b < 0) {
		return -q
	}
	return q
}
