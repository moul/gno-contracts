// Package trm is the monetary arithmetic of a universal dividend currency, as
// described by the Relative Theory of Money (TRM, https://trm.creationmonetaire.info)
// and implemented by Duniter v2 for the G1 (pallet-universal-dividend).
//
// A universal dividend (UD) of the same amount is created for every member
// each DtUD seconds. Every DtReeval seconds the UD is reevaluated:
//
//	UD(next) = UD + c² * (M/N) / (DtReeval/DtUD)
//
// where M is the monetary mass and N the member count at that moment. Each
// creation adds UD*N to M. The reevaluation runs at the first UD creation at
// or after its due time, once per creation, before that UD is created,
// exactly as Duniter v2 does it.
//
// Nothing here holds realm state: a realm keeps a *Money, calls Tick with the
// time and its member count, and mints Unclaimed when a member claims. Live
// demo: gno.land/r/moul/trm/v0.
//
// Integers only. Amounts are in the smallest unit of the currency (centi-G1
// for the G1). int64 holds 9.2e18 units; the G1 monetary mass is around 1e11
// centi-G1. The one product that could leave int64 early, c² * M, goes
// through xmath.MulDiv's 128-bit intermediate.
package trm

import (
	"gno.land/p/moul/kit/num/v0"
	"gno.land/p/moul/xmath/v1"
)

// C2G1 is the G1's c², in parts per billion: (1.1^0.5 - 1)², that is a 10%
// yearly growth target applied as two half-year steps.
const C2G1 = 2_382_304

// MaxPastReevals bounds Money.Past. A member who has not claimed since before
// the oldest kept reevaluation loses the UDs created before it, as in Duniter.
const MaxPastReevals = 160

const billion = 1_000_000_000

// Params fixes a currency. Times are unix seconds, durations seconds.
type Params struct {
	UD0         int64 // first UD amount
	FirstUD     int64 // when the first UD is created
	FirstReeval int64 // when the first reevaluation is due
	DtUD        int64 // between two UD creations
	DtReeval    int64 // between two reevaluations, at least DtUD
	C2          int64 // c², parts per billion
}

// G1 returns the G1 parameters of Duniter v2.
func G1() Params {
	return Params{
		UD0:         1148,       // 11.48 G1
		FirstUD:     1772971200, // 2026-03-08T12:00:00Z
		FirstReeval: 1774112400, // 2026-03-21T17:00:00Z
		DtUD:        86_400,     // one day
		DtReeval:    15_778_800, // half a year of 365.25 days
		C2:          C2G1,
	}
}

// Reeval records that UDs from Index on are worth UD.
type Reeval struct {
	Index int64
	UD    int64
}

// Money is the state of a currency. Index is the index of the next UD to
// create; the first UD has index 1.
type Money struct {
	P          Params
	UD         int64 // current UD
	Mass       int64 // monetary mass M
	Index      int64
	NextUD     int64
	NextReeval int64
	Past       []Reeval // oldest first, at most MaxPastReevals
}

// New starts a currency with an initial monetary mass (zero for a new one).
func New(p Params, mass int64) *Money {
	if p.UD0 <= 0 || p.DtUD <= 0 || p.DtReeval < p.DtUD || p.C2 < 0 || p.C2 > billion || mass < 0 {
		panic("trm: invalid params")
	}
	return &Money{
		P: p, UD: p.UD0, Mass: mass, Index: 1,
		NextUD: p.FirstUD, NextReeval: p.FirstReeval,
		Past: []Reeval{{1, p.UD0}},
	}
}

// Tick applies, in order, every UD creation and reevaluation due at or before
// now, with n members. It is exact as long as n only changes between ticks:
// tick to the moment just before a membership change, then change it.
// It costs one step per reevaluation crossed, not one per UD.
func (m *Money) Tick(now, n int64) {
	dt := m.P.DtUD
	for m.NextUD <= now {
		if m.NextReeval <= m.NextUD {
			m.reeval(n)
			m.NextReeval += m.P.DtReeval
		}
		// Every UD up to now, stopping before the creation the next
		// reevaluation is due at.
		k := (now-m.NextUD)/dt + 1
		if j := (m.NextReeval - m.NextUD + dt - 1) / dt; j < k {
			k = j
		}
		if k < 1 {
			k = 1 // a late reevaluation waits for the next creation
		}
		m.Mass += k * m.UD * n
		m.Index += k
		m.NextUD += k * dt
	}
}

// reeval is Duniter's formula. c² * M is a Perbill product there, which rounds
// to the nearest unit with ties down; the division that follows truncates.
// An empty currency divides by one member, as Duniter does.
func (m *Money) reeval(n int64) {
	if n < 1 {
		n = 1
	}
	cm := xmath.MulDiv(m.P.C2, m.Mass, billion)
	if m.P.C2*(m.Mass%billion)%billion > billion/2 {
		cm++
	}
	m.UD += cm / (n * (m.P.DtReeval / m.P.DtUD))
	m.Past = append(m.Past, Reeval{m.Index, m.UD})
	if len(m.Past) > MaxPastReevals {
		m.Past = m.Past[1:]
	}
}

// Unclaimed is the sum of the UDs created with an index in [from, Index), the
// amount owed to a member whose first unclaimed UD is from. It walks Past
// backwards, so it costs one step per reevaluation, not one per UD.
func (m *Money) Unclaimed(from int64) int64 {
	var sum int64
	end := m.Index
	for i := len(m.Past) - 1; i >= 0 && end > from; i-- {
		start := m.Past[i].Index
		if start < from {
			start = from
		}
		if start < end {
			sum += (end - start) * m.Past[i].UD
			end = start
		}
	}
	return sum
}

// DU expresses amount relatively, in UDs with two decimals: "12.34 DU".
// Rounds toward zero.
func DU(amount, ud int64) string {
	return num.DecFixed(xmath.MulDiv(amount, 100, ud), 2) + " DU"
}
