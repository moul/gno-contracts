# trm

The monetary arithmetic of a universal dividend currency, as the Relative Theory of
Money ([TRM](https://trm.creationmonetaire.info)) defines it and Duniter v2 implements it
for the G1. Pure: the caller keeps a `*Money`, supplies the time and the member count.

```go
m := trm.New(trm.G1(), 0)
m.Tick(now, members)      // every UD and reevaluation due by now, in order
owed := m.Unclaimed(from) // UDs of index from..m.Index-1
trm.DU(owed, m.UD)        // "12.34 DU"
```

The rule, Duniter v2's `pallet-universal-dividend`:

- a UD is created every `DtUD`, adding `UD * N` to the monetary mass M;
- every `DtReeval`, at the first creation at or after it is due and before that UD is
  created, `UD += c² * (M/N) / (DtReeval/DtUD)`, with `c² * M` rounded to the nearest unit
  (a Perbill product) and the division truncated;
- `Past` keeps the last 160 reevaluations, so `Unclaimed` costs one step per
  reevaluation and UDs older than the oldest one kept are forfeited.

`G1()` carries the G1 parameters: UD(0) = 11.48 G1 (1148 centi-G1), first UD
2026-03-08T12:00Z, first reevaluation 2026-03-21T17:00Z, daily creation, reevaluation
every 182.625 days (182 UDs), c² = 2,382,304 per billion, that is (1.1^0.5 - 1)².

`Tick` is exact as long as N only changes between ticks: tick to just before a membership
change, then apply it. The tests reproduce the G1 schedule and check `Tick` and
`Unclaimed` against a day-by-day model over ten years.

Live demo: [`r/moul/trm/v0`](../../../r/moul/trm).
