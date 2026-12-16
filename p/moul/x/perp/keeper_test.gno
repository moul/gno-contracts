package perp

import (
	"testing"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

var carol = testutils.TestAddress("carol")

// keeperMarket pays keepers 25% of a liquidated position's remaining equity.
// Price 1000, vault 10_000, alice has 1000 free, carol none.
func keeperMarket(t *testing.T) *Market {
	t.Helper()
	p := testParams
	p.KeeperRewardBps = 2500
	m, err := NewMarket("BTC-GNOT", p, 1000, 0)
	uassert.NoError(t, err)
	uassert.NoError(t, m.FundVault(10_000))
	uassert.NoError(t, m.Deposit(alice, 1000))
	return m
}

func TestKeeperReward(t *testing.T) {
	tests := []struct {
		name   string
		price  int64
		reward int64 // paid to carol
		vault  int64 // vault capital after
	}{
		// Alice is long 1 BTC on 100 margin. At 940 equity is 40, under the
		// 47 maintenance: carol takes 25% of 40, the vault the other 90.
		{"remaining equity is split", 940, 10, 10_090},
		// At 800 equity is -100: nothing remains, the vault keeps the margin
		// and paid nothing out.
		{"bad debt pays no reward", 800, 0, 10_100},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			m := keeperMarket(t)
			uassert.NoError(t, m.Open(alice, SizeUnit, 100, 0))
			uassert.NoError(t, m.SetPrice(tc.price, 0))
			reward, err := m.Liquidate(alice, carol, 0)
			uassert.NoError(t, err)
			uassert.Equal(t, tc.reward, reward)
			uassert.Equal(t, tc.reward, m.Balance(carol))
			capital, _ := m.Vault()
			uassert.Equal(t, tc.vault, capital)
			// Every unit is still somewhere: alice 900, carol, vault.
			uassert.Equal(t, int64(10_000+1000), m.Held())
			_, open := m.Position(alice)
			uassert.False(t, open)
		})
	}
}

func TestKeeperCannotLiquidateHealthy(t *testing.T) {
	m := keeperMarket(t)
	uassert.NoError(t, m.Open(alice, SizeUnit, 100, 0))
	for _, price := range []int64{1000, 1100, 960, 950} {
		uassert.NoError(t, m.SetPrice(price, 0))
		reward, err := m.Liquidate(alice, carol, 0)
		uassert.ErrorContains(t, err, "above maintenance")
		uassert.Equal(t, int64(0), reward)
		uassert.Equal(t, int64(0), m.Balance(carol))
		_, open := m.Position(alice)
		uassert.True(t, open, "position must survive")
	}
	capital, _ := m.Vault()
	uassert.Equal(t, int64(10_000), capital)

	_, err := m.Liquidate(bob, carol, 0)
	uassert.ErrorContains(t, err, "no position")
}

func TestKeeperRewardParams(t *testing.T) {
	p := testParams
	p.KeeperRewardBps = BpsDenom + 1
	uassert.ErrorContains(t, p.Validate(), "KeeperRewardBps")
	p.KeeperRewardBps = -1
	uassert.ErrorContains(t, p.Validate(), "KeeperRewardBps")
	p.KeeperRewardBps = BpsDenom
	uassert.NoError(t, p.Validate())
}
