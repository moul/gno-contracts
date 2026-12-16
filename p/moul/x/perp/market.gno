package perp

import (
	"errors"
	"sort"

	"gno.land/p/moul/xmath/v1"
)

// Market is one perpetual market with its own ledger: free balances, one
// position per trader, and a vault that is the counterparty of every trade,
// the way Hyperliquid's HLP is. It moves no coins: the realm holding it
// credits a deposit after receiving the coins and sends a withdrawal after
// Withdraw succeeds, so the quote units it counts always equal what the
// realm holds (Held).
//
// Every method that reads the price first accrues funding up to height.
type Market struct {
	symbol string
	params Params

	price        int64
	fundingIndex int64
	lastFunding  int64 // height funding was accrued to

	long, short int64 // open size on each side, both >= 0

	vault       int64 // vault capital, quote units
	vaultFunded int64 // net LP flows: deposits minus withdrawals, quote units

	// Vault shares: LPs own the vault pro rata, so the vault's PnL accrues
	// to the share price. A share is worth NAV / totalShares.
	totalShares int64
	shares      map[address]int64
	lastDeposit map[address]int64 // height of an LP's last deposit, for the cooldown

	balances  map[address]int64
	positions map[address]*Position
}

// NewMarket opens a market at price, with funding starting at height.
func NewMarket(symbol string, p Params, price, height int64) (*Market, error) {
	if err := p.Validate(); err != nil {
		return nil, err
	}
	if price <= 0 || price > MaxPrice {
		return nil, errors.New("perp: price must be within 1..MaxPrice")
	}
	return &Market{
		symbol:      symbol,
		params:      p,
		price:       price,
		lastFunding: height,
		shares:      map[address]int64{},
		lastDeposit: map[address]int64{},
		balances:    map[address]int64{},
		positions:   map[address]*Position{},
	}, nil
}

// Accrue moves the funding index forward by every whole interval elapsed
// since the last accrual, at the current price and skew.
func (m *Market) Accrue(height int64) {
	periods := (height - m.lastFunding) / m.params.FundingInterval
	if periods <= 0 {
		return
	}
	if periods > MaxAccrue {
		periods = MaxAccrue
	}
	rate := FundingRatePPM(m.long, m.short, m.params.MaxFundingPPM)
	m.fundingIndex = AccrueIndex(m.fundingIndex, m.price, rate, periods)
	m.lastFunding += periods * m.params.FundingInterval
}

// SetPrice is the oracle update. Funding accrues at the old price first.
func (m *Market) SetPrice(price, height int64) error {
	if price <= 0 || price > MaxPrice {
		return errors.New("perp: price must be within 1..MaxPrice")
	}
	m.Accrue(height)
	m.price = price
	return nil
}

// Deposit credits amount to trader's free balance.
func (m *Market) Deposit(trader address, amount int64) error {
	if amount <= 0 {
		return errors.New("perp: deposit must be positive")
	}
	m.balances[trader] += amount
	return nil
}

// Withdraw debits amount from trader's free balance. The caller sends it.
func (m *Market) Withdraw(trader address, amount int64) error {
	if amount <= 0 {
		return errors.New("perp: withdrawal must be positive")
	}
	if amount > m.balances[trader] {
		return errors.New("perp: withdrawal exceeds free balance")
	}
	m.balances[trader] -= amount
	if m.balances[trader] == 0 {
		delete(m.balances, trader)
	}
	return nil
}

// FundVault adds amount to the vault's capital without minting shares: a
// donation to whoever holds shares (or to the first LP, while none do). LPs
// use VaultDeposit.
func (m *Market) FundVault(amount int64) error {
	if amount <= 0 {
		return errors.New("perp: vault funding must be positive")
	}
	m.vault += amount
	m.vaultFunded += amount
	return nil
}

// NAV is what the vault is worth: its capital plus the traders' unrealized
// losses minus their unrealized gains, at the current price and index. It is
// floored at zero. Shares are priced on it, so an LP cannot step in just
// before a losing trade closes, or out just before a winning one.
func (m *Market) NAV() int64 {
	nav := m.vault + m.VaultUnrealized()
	if nav < 0 {
		return 0
	}
	return nav
}

// VaultDeposit adds amount to the vault's capital and mints shares to lp at
// the current share price, rounded down. The first deposit mints one share
// per quote unit. It returns the shares minted.
func (m *Market) VaultDeposit(lp address, amount, height int64) (int64, error) {
	m.Accrue(height)
	if amount <= 0 {
		return 0, errors.New("perp: deposit must be positive")
	}
	minted := amount
	if m.totalShares > 0 {
		nav := m.NAV()
		if nav <= 0 {
			return 0, errors.New("perp: vault has no value, it cannot take deposits")
		}
		minted = xmath.MulDiv(amount, m.totalShares, nav)
		if minted <= 0 {
			return 0, errors.New("perp: deposit too small to mint a share")
		}
	}
	m.vault += amount
	m.vaultFunded += amount
	m.totalShares += minted
	m.shares[lp] += minted
	m.lastDeposit[lp] = height
	return minted, nil
}

// VaultWithdraw burns shares of lp and returns what they are worth, rounded
// down, out of the vault's capital. The caller sends it. It refuses while the
// LP's last deposit is younger than WithdrawCooldown blocks, and when it would
// leave the vault too small for the open interest it backs.
func (m *Market) VaultWithdraw(lp address, shares, height int64) (int64, error) {
	m.Accrue(height)
	switch {
	case shares <= 0:
		return 0, errors.New("perp: shares must be positive")
	case shares > m.shares[lp]:
		return 0, errors.New("perp: shares exceed the balance")
	case height < m.lastDeposit[lp]+m.params.WithdrawCooldown:
		return 0, errors.New("perp: shares are in cooldown after the last deposit")
	}
	amount := xmath.MulDiv(shares, m.NAV(), m.totalShares)
	switch {
	case amount <= 0:
		return 0, errors.New("perp: shares are worth nothing")
	case amount > m.vault:
		return 0, errors.New("perp: vault capital is below what the shares are worth")
	case m.vault-amount < m.requiredCapital():
		return 0, errors.New("perp: vault capital is reserved by open interest")
	}
	m.vault -= amount
	m.vaultFunded -= amount
	m.totalShares -= shares
	m.shares[lp] -= shares
	if m.shares[lp] == 0 {
		delete(m.shares, lp)
		delete(m.lastDeposit, lp)
	}
	return amount, nil
}

// requiredCapital is the vault capital that the net open interest needs.
func (m *Market) requiredCapital() int64 {
	return xmath.MulDivUp(Notional(m.long-m.short, m.price), 1, m.params.VaultLeverage)
}

// Open locks margin from trader's free balance into a new position of size.
// One position per trader: close it before opening another.
func (m *Market) Open(trader address, size, margin, height int64) error {
	m.Accrue(height)
	switch {
	case size == 0 || abs(size) > MaxSize:
		return errors.New("perp: size must be non-zero and at most MaxSize")
	case m.positions[trader] != nil:
		return errors.New("perp: trader already has a position, close it first")
	case margin <= 0 || margin > m.balances[trader]:
		return errors.New("perp: margin must be positive and within free balance")
	case margin < m.params.InitialMargin(size, m.price):
		return errors.New("perp: margin below initial margin, leverage too high")
	}
	// A trade that shrinks the vault's exposure is always welcome.
	net := m.long - m.short + size
	if abs(net) > abs(m.long-m.short) && xmath.MulDivUp(Notional(net, m.price), 1, m.params.VaultLeverage) > m.vault {
		return errors.New("perp: vault cannot take that much net exposure")
	}
	if err := m.Withdraw(trader, margin); err != nil {
		return err
	}
	m.positions[trader] = &Position{
		Size:         size,
		Entry:        m.price,
		Margin:       margin,
		FundingIndex: m.fundingIndex,
	}
	m.addOI(size)
	return nil
}

// Close settles trader's position at the current price against the vault
// and credits the result to the free balance. It returns the trader's gain,
// negative for a loss. A loss is capped at the margin; a gain is capped at
// the vault's capital, which is all the counterparty has.
func (m *Market) Close(trader address, height int64) (int64, error) {
	m.Accrue(height)
	pos := m.positions[trader]
	if pos == nil {
		return 0, errors.New("perp: no position")
	}
	gain := pos.PnL(m.price) + pos.Funding(m.fundingIndex)
	if gain < -pos.Margin {
		gain = -pos.Margin
	}
	if gain > m.vault {
		gain = m.vault
	}
	m.vault -= gain
	if out := pos.Margin + gain; out > 0 {
		m.balances[trader] += out
	}
	m.remove(trader, pos)
	return gain, nil
}

// Liquidate closes trader's position once its equity is below maintenance
// margin. Anyone may call it: keeper is paid KeeperRewardBps of the equity
// that remains, into its free balance, and the vault gets the rest of the
// margin. Equity at or below zero pays no reward: it was already the vault's
// loss. It returns the reward.
func (m *Market) Liquidate(trader, keeper address, height int64) (int64, error) {
	m.Accrue(height)
	pos := m.positions[trader]
	if pos == nil {
		return 0, errors.New("perp: no position")
	}
	if !m.params.Liquidatable(*pos, m.price, m.fundingIndex) {
		return 0, errors.New("perp: position is above maintenance margin")
	}
	var reward int64
	if equity := pos.Equity(m.price, m.fundingIndex); equity > 0 {
		reward = xmath.MulDiv(equity, m.params.KeeperRewardBps, BpsDenom)
		if reward > pos.Margin {
			reward = pos.Margin
		}
	}
	m.vault += pos.Margin - reward
	if reward > 0 {
		m.balances[keeper] += reward
	}
	m.remove(trader, pos)
	return reward, nil
}

func (m *Market) addOI(size int64) {
	if size > 0 {
		m.long += size
	} else {
		m.short -= size
	}
}

func (m *Market) remove(trader address, pos *Position) {
	if pos.Size > 0 {
		m.long -= pos.Size
	} else {
		m.short += pos.Size
	}
	delete(m.positions, trader)
}

// Symbol is the market's name.
func (m *Market) Symbol() string { return m.symbol }

// Params are the market's risk settings.
func (m *Market) Params() Params { return m.params }

// Price is the last oracle price.
func (m *Market) Price() int64 { return m.price }

// FundingIndex is the cumulative funding index.
func (m *Market) FundingIndex() int64 { return m.fundingIndex }

// FundingRatePPM is the rate the next interval accrues at, at today's skew.
func (m *Market) FundingRatePPM() int64 {
	return FundingRatePPM(m.long, m.short, m.params.MaxFundingPPM)
}

// OpenInterest is the open size on each side, in micro base units.
func (m *Market) OpenInterest() (long, short int64) { return m.long, m.short }

// Vault is the vault's capital and what was contributed to it, so
// capital-funded is its realized PnL.
func (m *Market) Vault() (capital, funded int64) { return m.vault, m.vaultFunded }

// TotalShares is the number of vault shares outstanding.
func (m *Market) TotalShares() int64 { return m.totalShares }

// Shares is lp's vault shares.
func (m *Market) Shares(lp address) int64 { return m.shares[lp] }

// SharePricePPM is what one share is worth, in millionths of a quote unit:
// PPM (one quote unit) before anything is deposited or while the vault is
// 1:1, rounded down.
func (m *Market) SharePricePPM() int64 {
	if m.totalShares == 0 {
		return PPM
	}
	return xmath.MulDiv(m.NAV(), PPM, m.totalShares)
}

// LPs lists every address holding vault shares, sorted.
func (m *Market) LPs() []address {
	out := make([]address, 0, len(m.shares))
	for a := range m.shares {
		out = append(out, a)
	}
	sort.Sort(addrs(out))
	return out
}

// VaultUnrealized is the vault's unrealized PnL at the current price and
// index: minus the traders' unrealized gains, before any cap.
func (m *Market) VaultUnrealized() int64 {
	var sum int64
	for _, pos := range m.positions {
		sum -= pos.PnL(m.price) + pos.Funding(m.fundingIndex)
	}
	return sum
}

// Balance is trader's free balance.
func (m *Market) Balance(trader address) int64 { return m.balances[trader] }

// Position is trader's open position, if any.
func (m *Market) Position(trader address) (Position, bool) {
	pos := m.positions[trader]
	if pos == nil {
		return Position{}, false
	}
	return *pos, true
}

// Traders lists every address holding a position, sorted.
func (m *Market) Traders() []address {
	out := make([]address, 0, len(m.positions))
	for a := range m.positions {
		out = append(out, a)
	}
	sort.Sort(addrs(out))
	return out
}

// Held is the sum of every quote unit the market accounts for: free
// balances, locked margin and vault capital. It must equal what the realm
// holds for this market.
func (m *Market) Held() int64 {
	sum := m.vault
	for _, b := range m.balances {
		sum += b
	}
	for _, pos := range m.positions {
		sum += pos.Margin
	}
	return sum
}

type addrs []address

func (a addrs) Len() int           { return len(a) }
func (a addrs) Less(i, j int) bool { return a[i] < a[j] }
func (a addrs) Swap(i, j int)      { a[i], a[j] = a[j], a[i] }
