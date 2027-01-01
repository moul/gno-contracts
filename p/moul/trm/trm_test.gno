package trm

import (
	"testing"

	"gno.land/p/nt/uassert/v0"
)

const day = 86_400

// G1-sized: 5000 members and 200,000,000.00 G1 already issued.
const (
	m0 = 20_000_000_000
	n0 = 5000
)

func TestTickG1(t *testing.T) {
	g := G1()
	tests := []struct {
		name                string
		now, ud, mass, next int64
	}{
		{"no time elapsed", g.FirstUD - 1, 1148, m0, 1},
		{"first UD", g.FirstUD, 1148, m0 + 1148*n0, 2},
		{"one day", g.FirstUD + day, 1148, m0 + 2*1148*n0, 3},
		{"last UD before the reevaluation", g.FirstUD + 13*day, 1148, m0 + 14*1148*n0, 15},
		// Due 2026-03-21T17:00Z, applied at the 2026-03-22T12:00Z creation:
		// c²*M = 47,837,521.949 rounds to 47,837,522, / (5000 * 182) = 52.
		{"crossing one reevaluation", g.FirstUD + 14*day, 1200, m0 + 14*1148*n0 + 1200*n0, 16},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			m := New(g, m0)
			m.Tick(tc.now, n0)
			uassert.Equal(t, tc.ud, m.UD)
			uassert.Equal(t, tc.mass, m.Mass)
			uassert.Equal(t, tc.next, m.Index)
		})
	}
}

// c² * M rounds to the nearest unit before the division, as a Perbill does.
func TestReevalRounding(t *testing.T) {
	p := Params{UD0: 100, FirstUD: 10, FirstReeval: 10, DtUD: 1, DtReeval: 1, C2: C2G1}
	for _, tc := range []struct{ mass, ud int64 }{
		{209, 100}, // c²*M = 0.4979
		{210, 101}, // c²*M = 0.5003
	} {
		m := New(p, tc.mass)
		m.Tick(10, 1)
		uassert.Equal(t, tc.ud, m.UD)
	}
}

type tick struct{ until, n int64 }

// TestLazyMatchesStepwise checks Tick and Unclaimed against the naive model:
// one tick per UD period, every created UD recorded and summed by hand.
func TestLazyMatchesStepwise(t *testing.T) {
	g := G1()
	end := g.FirstUD + 3652*day // ten years, twenty reevaluations
	tests := []struct {
		name  string
		ticks []tick
	}{
		{"long idle gap", []tick{{end, 5000}}},
		{"N changing between ticks", []tick{
			{g.FirstUD + 100*day - 1, 5000},
			{g.FirstUD + 400*day - 1, 5100},
			{end, 4900},
		}},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			lazy := New(g, m0)
			for _, tk := range tc.ticks {
				lazy.Tick(tk.until, tk.n)
			}

			ref := New(g, m0)
			uds := []int64{0} // uds[i] is the UD of index i
			for ref.NextUD <= end {
				n := nAt(tc.ticks, ref.NextUD)
				before := ref.Mass
				ref.Tick(ref.NextUD, n)
				uds = append(uds, (ref.Mass-before)/n)
			}

			uassert.Equal(t, ref.UD, lazy.UD)
			uassert.Equal(t, ref.Mass, lazy.Mass)
			uassert.Equal(t, ref.Index, lazy.Index)
			uassert.Equal(t, ref.NextUD, lazy.NextUD)
			uassert.Equal(t, ref.NextReeval, lazy.NextReeval)
			uassert.Equal(t, 21, len(lazy.Past))
			uassert.True(t, lazy.UD > 1148, "the UD grew")

			for _, from := range []int64{1, 2, 15, 16, 17, 500, 1999, lazy.Index - 1, lazy.Index, lazy.Index + 3} {
				var naive int64
				for i := from; i < lazy.Index; i++ {
					naive += uds[i]
				}
				uassert.Equal(t, naive, lazy.Unclaimed(from))
			}
		})
	}
}

func nAt(ticks []tick, at int64) int64 {
	for _, tk := range ticks {
		if at <= tk.until {
			return tk.n
		}
	}
	panic("past the last tick")
}

// UDs older than the oldest kept reevaluation are forfeited, as in Duniter.
func TestPastIsBounded(t *testing.T) {
	m := New(Params{UD0: 100, DtUD: 1, DtReeval: 1, C2: C2G1}, 0)
	m.Tick(2*MaxPastReevals, 3)
	uassert.Equal(t, MaxPastReevals, len(m.Past))
	uassert.Equal(t, m.Unclaimed(m.Past[0].Index), m.Unclaimed(1))
}

func TestDU(t *testing.T) {
	for _, tc := range []struct {
		amount, ud int64
		want       string
	}{
		{0, 1148, "0.00 DU"},
		{574, 1148, "0.50 DU"},
		{1148, 1148, "1.00 DU"},
		{14167, 1148, "12.34 DU"},
		{14166, 1148, "12.33 DU"}, // 12.3397, toward zero
	} {
		uassert.Equal(t, tc.want, DU(tc.amount, tc.ud))
	}
}

func TestNewRefusesBadParams(cur realm, t *testing.T) {
	uassert.PanicsContains(t, cur, "invalid params", func() {
		New(Params{UD0: 1, DtUD: 10, DtReeval: 5}, 0)
	})
}
