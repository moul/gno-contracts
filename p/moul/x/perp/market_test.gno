package perp

import (
	"testing"

	"gno.land/p/nt/testutils/v0"
	"gno.land/p/nt/uassert/v0"
)

var (
	alice = testutils.TestAddress("alice")
	bob   = testutils.TestAddress("bob")
)

// step is one market operation and the error it must produce, if any.
type step struct {
	name string
	do   func(m *Market) error
	err  string
}

func runSteps(t *testing.T, m *Market, steps []step) {
	t.Helper()
	for _, s := range steps {
		err := s.do(m)
		if s.err == "" {
			if err != nil {
				t.Fatalf("%s: unexpected error %v", s.name, err)
			}
			continue
		}
		if err == nil {
			t.Fatalf("%s: want error %q, got none", s.name, s.err)
		}
		uassert.ErrorContains(t, err, s.err, s.name)
	}
}

func newTestMarket(t *testing.T) *Market {
	t.Helper()
	m, err := NewMarket("BTC-GNOT", testParams, 1000, 0)
	uassert.NoError(t, err)
	uassert.NoError(t, m.FundVault(10_000))
	uassert.NoError(t, m.Deposit(alice, 1000))
	uassert.NoError(t, m.Deposit(bob, 1000))
	return m
}

func TestMarketRefusals(t *testing.T) {
	m := newTestMarket(t)
	runSteps(t, m, []step{
		{"zero deposit", func(m *Market) error { return m.Deposit(alice, 0) }, "deposit must be positive"},
		{"overdraw", func(m *Market) error { return m.Withdraw(alice, 1001) }, "exceeds free balance"},
		{"zero size", func(m *Market) error { return m.Open(alice, 0, 100, 0) }, "non-zero"},
		{"oversize", func(m *Market) error { return m.Open(alice, MaxSize+1, 100, 0) }, "MaxSize"},
		{"margin above balance", func(m *Market) error { return m.Open(alice, SizeUnit, 1001, 0) }, "within free balance"},
		{"11x", func(m *Market) error { return m.Open(alice, SizeUnit, 99, 0) }, "leverage too high"},
		{"top up", func(m *Market) error { return m.Deposit(alice, 1000) }, ""},
		{"vault too small", func(m *Market) error { return m.Open(alice, 11*SizeUnit, 2000, 0) }, "net exposure"},
		{"10x", func(m *Market) error { return m.Open(alice, SizeUnit, 100, 0) }, ""},
		{"second position", func(m *Market) error { return m.Open(alice, SizeUnit, 100, 0) }, "already has a position"},
		{"healthy", func(m *Market) error { _, err := m.Liquidate(alice, bob, 0); return err }, "above maintenance"},
		{"nobody", func(m *Market) error { _, err := m.Close(bob, 0); return err }, "no position"},
		{"zero price", func(m *Market) error { return m.SetPrice(0, 0) }, "within 1..MaxPrice"},
		{"absurd price", func(m *Market) error { return m.SetPrice(MaxPrice+1, 0) }, "within 1..MaxPrice"},
		{"idle for ages", func(m *Market) error { return m.SetPrice(MaxPrice, 1<<62) }, ""},
	})
	uassert.Equal(t, int64(13_000), m.Held())
}

func TestMarketCloseAndLiquidate(t *testing.T) {
	tests := []struct {
		name      string
		size      int64
		margin    int64
		price     int64
		liquidate bool
		balance   int64 // alice's free balance after
		vault     int64 // vault capital after
	}{
		{"long wins", SizeUnit, 200, 1100, false, 1100, 9900},
		{"long loses", SizeUnit, 200, 950, false, 950, 10_050},
		{"short wins", -SizeUnit, 200, 900, false, 1100, 9900},
		{"loss capped at margin", SizeUnit, 100, 800, false, 900, 10_100},
		{"liquidated keeps nothing", SizeUnit, 100, 940, true, 900, 10_100},
		{"gain capped at vault", 10 * SizeUnit, 1000, 3000, false, 11_000, 0},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			m := newTestMarket(t)
			uassert.NoError(t, m.Open(alice, tc.size, tc.margin, 0))
			uassert.NoError(t, m.SetPrice(tc.price, 0))
			if tc.liquidate {
				_, err := m.Liquidate(alice, bob, 0)
				uassert.NoError(t, err)
			} else {
				_, err := m.Close(alice, 0)
				uassert.NoError(t, err)
			}
			uassert.Equal(t, tc.balance, m.Balance(alice))
			capital, _ := m.Vault()
			uassert.Equal(t, tc.vault, capital)
			uassert.Equal(t, int64(12_000), m.Held())
			long, short := m.OpenInterest()
			uassert.Equal(t, int64(0), long+short)
		})
	}
}

func TestMarketFunding(t *testing.T) {
	m, err := NewMarket("BTC-GNOT", testParams, 1_000_000, 0)
	uassert.NoError(t, err)
	uassert.NoError(t, m.FundVault(3_000_000))
	uassert.NoError(t, m.Deposit(alice, 300_000))
	uassert.NoError(t, m.Deposit(bob, 100_000))
	// Alice long 3, bob short 1: skew is half of max, 50 ppm per interval.
	uassert.NoError(t, m.Open(alice, 3*SizeUnit, 300_000, 0))
	uassert.NoError(t, m.Open(bob, -SizeUnit, 100_000, 0))
	uassert.Equal(t, int64(50), m.FundingRatePPM())

	// 250 blocks is two whole intervals: the index moves 2 * 50 ppm of 1e6.
	m.Accrue(250)
	uassert.Equal(t, int64(100), m.FundingIndex())
	uassert.Equal(t, int64(200), m.VaultUnrealized())

	gain, err := m.Close(alice, 250)
	uassert.NoError(t, err)
	uassert.Equal(t, int64(-300), gain)
	gain, err = m.Close(bob, 250)
	uassert.NoError(t, err)
	uassert.Equal(t, int64(100), gain)
	// The vault held the net long skew and earned the difference.
	capital, funded := m.Vault()
	uassert.Equal(t, int64(200), capital-funded)
}

func TestTradersSorted(t *testing.T) {
	m := newTestMarket(t)
	uassert.NoError(t, m.Open(bob, SizeUnit, 100, 0))
	uassert.NoError(t, m.Open(alice, -SizeUnit, 100, 0))
	got := m.Traders()
	uassert.Equal(t, 2, len(got))
	uassert.True(t, got[0] < got[1])
}
