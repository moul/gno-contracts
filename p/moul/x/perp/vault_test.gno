package perp

import (
	"testing"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

var (
	lp1 = testutils.TestAddress("lp1")
	lp2 = testutils.TestAddress("lp2")
)

// vaultMarket is a market at price 1000 with a 50-block cooldown, a vault
// seeded by lp1 with 10_000 (so 10_000 shares) and funded traders.
func vaultMarket(t *testing.T) *Market {
	t.Helper()
	p := testParams
	p.WithdrawCooldown = 50
	m, err := NewMarket("BTC-GNOT", p, 1000, 0)
	uassert.NoError(t, err)
	shares, err := m.VaultDeposit(lp1, 10_000, 0)
	uassert.NoError(t, err)
	uassert.Equal(t, int64(10_000), shares)
	uassert.NoError(t, m.Deposit(alice, 1000))
	uassert.NoError(t, m.Deposit(bob, 1000))
	return m
}

func TestVaultSharePriceAccruesPnL(t *testing.T) {
	m := vaultMarket(t)
	uassert.Equal(t, int64(PPM), m.SharePricePPM())

	// Alice goes long one BTC and loses 50: the vault is the winner.
	uassert.NoError(t, m.Open(alice, SizeUnit, 100, 0))
	uassert.NoError(t, m.SetPrice(950, 0))
	uassert.Equal(t, int64(10_050), m.NAV()) // unrealized, before the close
	_, err := m.Close(alice, 0)
	uassert.NoError(t, err)
	capital, _ := m.Vault()
	uassert.Equal(t, int64(10_050), capital)
	uassert.Equal(t, int64(1_005_000), m.SharePricePPM())

	// A second LP buys in at the new price: 10_050 mints 10_000 shares.
	shares, err := m.VaultDeposit(lp2, 10_050, 10)
	uassert.NoError(t, err)
	uassert.Equal(t, int64(10_000), shares)
	uassert.Equal(t, int64(20_000), m.TotalShares())

	// lp1 exits after the cooldown with the 50 profit, lp2 with what it paid.
	out, err := m.VaultWithdraw(lp1, 10_000, 50)
	uassert.NoError(t, err)
	uassert.Equal(t, int64(10_050), out)
	out, err = m.VaultWithdraw(lp2, 10_000, 60)
	uassert.NoError(t, err)
	uassert.Equal(t, int64(10_050), out)
	uassert.Equal(t, int64(0), m.TotalShares())
	uassert.Equal(t, 0, len(m.LPs()))
	// Everything left is the traders' (alice's 950 balance, bob's 1000).
	uassert.Equal(t, int64(1950), m.Held())
}

func TestVaultSharePriceIsMarkedToMarket(t *testing.T) {
	m := vaultMarket(t)
	// Alice is long and up 100: the vault owes it, NAV is 9_900 before any close.
	uassert.NoError(t, m.Open(alice, SizeUnit, 100, 0))
	uassert.NoError(t, m.SetPrice(1100, 0))
	uassert.Equal(t, int64(9_900), m.NAV())
	uassert.Equal(t, int64(990_000), m.SharePricePPM())

	// Buying in now is at the marked price: 990 buys 1_000 shares, not 990.
	shares, err := m.VaultDeposit(lp2, 990, 0)
	uassert.NoError(t, err)
	uassert.Equal(t, int64(1_000), shares)
}

func TestVaultRefusals(t *testing.T) {
	m := vaultMarket(t)
	runSteps(t, m, []step{
		{"zero deposit", func(m *Market) error { _, err := m.VaultDeposit(lp2, 0, 0); return err }, "must be positive"},
		{"zero shares", func(m *Market) error { _, err := m.VaultWithdraw(lp1, 0, 100); return err }, "must be positive"},
		{"more than owned", func(m *Market) error { _, err := m.VaultWithdraw(lp1, 10_001, 100); return err }, "exceed the balance"},
		{"not an LP", func(m *Market) error { _, err := m.VaultWithdraw(lp2, 1, 100); return err }, "exceed the balance"},
		{"cooldown", func(m *Market) error { _, err := m.VaultWithdraw(lp1, 1, 49); return err }, "cooldown"},
		{"cooldown over", func(m *Market) error { _, err := m.VaultWithdraw(lp1, 1, 50); return err }, ""},
		{"deposit restarts it", func(m *Market) error { _, err := m.VaultDeposit(lp1, 100, 60); return err }, ""},
		{"cooldown again", func(m *Market) error { _, err := m.VaultWithdraw(lp1, 1, 109); return err }, "cooldown"},
		{"cooldown over again", func(m *Market) error { _, err := m.VaultWithdraw(lp1, 1, 110); return err }, ""},
	})
}

func TestVaultReservedByOpenInterest(t *testing.T) {
	m := vaultMarket(t)
	uassert.NoError(t, m.Deposit(alice, 1000))
	// Five BTC long needs 5_000 of vault capital behind it.
	uassert.NoError(t, m.Open(alice, 5*SizeUnit, 500, 0))
	out, err := m.VaultWithdraw(lp1, 5_000, 50)
	uassert.NoError(t, err)
	uassert.Equal(t, int64(5_000), out)
	_, err = m.VaultWithdraw(lp1, 1, 50)
	uassert.ErrorContains(t, err, "reserved by open interest")

	// Once the position is gone the rest is free.
	_, err = m.Close(alice, 50)
	uassert.NoError(t, err)
	_, err = m.VaultWithdraw(lp1, 5_000, 50)
	uassert.NoError(t, err)
}

func TestVaultDustAndWipeout(t *testing.T) {
	m, err := NewMarket("BTC-GNOT", testParams, 1000, 0)
	uassert.NoError(t, err)
	_, err = m.VaultDeposit(lp1, 10, 0)
	uassert.NoError(t, err)
	uassert.NoError(t, m.FundVault(9_990)) // the share is now worth 1000
	_, err = m.VaultDeposit(lp2, 999, 0)
	uassert.ErrorContains(t, err, "too small")
	shares, err := m.VaultDeposit(lp2, 1000, 0)
	uassert.NoError(t, err)
	uassert.Equal(t, int64(1), shares)

	// A vault that lost everything takes no deposit: new money would only pay
	// for old losses.
	m = vaultMarket(t)
	uassert.NoError(t, m.Deposit(alice, 9_000))
	uassert.NoError(t, m.Open(alice, 10*SizeUnit, 1000, 0))
	uassert.NoError(t, m.SetPrice(2000, 0)) // the vault owes 10_000: all of it
	uassert.Equal(t, int64(0), m.NAV())
	_, err = m.VaultDeposit(lp2, 100, 0)
	uassert.ErrorContains(t, err, "no value")
}

func TestVaultParamsValidate(t *testing.T) {
	p := testParams
	p.WithdrawCooldown = -1
	uassert.ErrorContains(t, p.Validate(), "WithdrawCooldown")
}
