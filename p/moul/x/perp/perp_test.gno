package perp

import (
	"testing"

	"gno.land/p/nt/uassert/v0"
)

var testParams = Params{
	MaxLeverage:     10,
	MaintenanceBps:  500,
	MaxFundingPPM:   100,
	FundingInterval: 100,
	VaultLeverage:   1,
}

func TestParamsValidate(t *testing.T) {
	tests := []struct {
		name string
		edit func(p *Params)
		want string
	}{
		{"ok", func(p *Params) {}, ""},
		{"no leverage", func(p *Params) { p.MaxLeverage = 0 }, "MaxLeverage"},
		{"no maintenance", func(p *Params) { p.MaintenanceBps = 0 }, "MaintenanceBps"},
		{"maintenance at initial", func(p *Params) { p.MaintenanceBps = 1000 }, "below initial"},
		{"funding above 100%", func(p *Params) { p.MaxFundingPPM = PPM + 1 }, "MaxFundingPPM"},
		{"zero interval", func(p *Params) { p.FundingInterval = 0 }, "FundingInterval"},
		{"no vault", func(p *Params) { p.VaultLeverage = 0 }, "VaultLeverage"},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			p := testParams
			tc.edit(&p)
			err := p.Validate()
			if tc.want == "" {
				uassert.NoError(t, err)
				return
			}
			uassert.ErrorContains(t, err, tc.want)
		})
	}
}

func TestMargins(t *testing.T) {
	tests := []struct {
		name                     string
		size, price              int64
		notional, initial, maint int64
	}{
		{"one unit long", SizeUnit, 1000, 1000, 100, 50},
		{"one unit short", -SizeUnit, 1000, 1000, 100, 50},
		{"rounds up", 1, 1000, 1, 1, 1},
		{"half unit", SizeUnit / 2, 3, 2, 1, 1},
		{"max size", MaxSize, 5_000_000_000, 5629499534213120000, 562949953421312000, 281474976710656000},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			uassert.Equal(t, tc.notional, Notional(tc.size, tc.price))
			uassert.Equal(t, tc.initial, testParams.InitialMargin(tc.size, tc.price))
			uassert.Equal(t, tc.maint, testParams.MaintenanceMargin(tc.size, tc.price))
		})
	}
}

func TestPnLFundingEquity(t *testing.T) {
	tests := []struct {
		name                 string
		pos                  Position
		mark, index          int64
		pnl, funding, equity int64
		liquidatable         bool
	}{
		{"long up", Position{SizeUnit, 1000, 100, 0}, 1100, 0, 100, 0, 200, false},
		{"long down", Position{SizeUnit, 1000, 100, 0}, 900, 0, -100, 0, 0, true},
		{"short down", Position{-SizeUnit, 1000, 100, 0}, 900, 0, 100, 0, 200, false},
		{"short up", Position{-SizeUnit, 1000, 100, 0}, 1060, 0, -60, 0, 40, true},
		{"long at maintenance", Position{SizeUnit, 1000, 100, 0}, 1000 - 47, 0, -47, 0, 53, false},
		{"long pays funding", Position{SizeUnit, 1000, 100, 0}, 1000, 30, 0, -30, 70, false},
		{"short earns funding", Position{-SizeUnit, 1000, 100, 0}, 1000, 30, 0, 30, 130, false},
		{"loss rounds down", Position{1, 1000, 100, 0}, 999, 0, -1, 0, 99, false},
		{"gain rounds down", Position{1, 1000, 100, 0}, 1999, 0, 0, 0, 100, false},
		{"bad debt", Position{SizeUnit, 1000, 100, 0}, 800, 0, -200, 0, -100, true},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			uassert.Equal(t, tc.pnl, tc.pos.PnL(tc.mark))
			uassert.Equal(t, tc.funding, tc.pos.Funding(tc.index))
			uassert.Equal(t, tc.equity, tc.pos.Equity(tc.mark, tc.index))
			uassert.Equal(t, tc.liquidatable, testParams.Liquidatable(tc.pos, tc.mark, tc.index))
		})
	}
}

func TestFunding(t *testing.T) {
	rates := []struct {
		long, short, want int64
	}{
		{0, 0, 0},
		{100, 0, 100},
		{0, 100, -100},
		{300, 100, 50},
		{100, 300, -50},
		{100, 100, 0},
		{2, 1, 33},
	}
	for _, tc := range rates {
		uassert.Equal(t, tc.want, FundingRatePPM(tc.long, tc.short, 100))
	}
	indexes := []struct {
		index, price, rate, periods, want int64
	}{
		{0, 1_000_000, 100, 1, 100},
		{0, 1_000_000, -100, 3, -300},
		{50, 1_000_000, 0, 9, 50},
		{0, 1000, 1, 1, 0},
	}
	for _, tc := range indexes {
		uassert.Equal(t, tc.want, AccrueIndex(tc.index, tc.price, tc.rate, tc.periods))
	}
}
