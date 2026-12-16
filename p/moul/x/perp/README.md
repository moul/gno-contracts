# perp

The arithmetic of a perpetual futures market in `int64`, plus `Market`, a ledger built on it.
Live demo: [`r/moul/x/perpdemo`](../../../../r/moul/x/perpdemo).

| | |
|---|---|
| `Params` | max leverage, maintenance margin (bps), max funding rate (ppm per interval), funding interval (blocks), vault leverage |
| `Notional`, `InitialMargin`, `MaintenanceMargin` | what a position is worth and must post, rounded up |
| `Position.PnL`, `Funding`, `Equity` | the trader's gain at a mark price and funding index, rounded down |
| `Liquidatable` | equity below maintenance margin |
| `FundingRatePPM`, `AccrueIndex` | a skew-driven funding rate: `max * (long - short) / (long + short)`, longs pay when long-heavy |
| `Market` | free balances, one position per trader, and a vault that takes the other side of every trade |

Sizes are micro base units, signed (positive long). Prices are quote units per whole base unit.
Every product goes through a 128-bit intermediate (`xmath.MulDiv`), so nothing wraps silently.
Every rounding favours the protocol.

`Market` moves no coins: the realm holding it credits a deposit after receiving the coins and
sends a withdrawal after `Withdraw` succeeds, so `Held()` always equals what the realm holds.
A loss is capped at the margin and a gain at the vault's capital; liquidation hands the whole
margin to the vault. Not here yet: vault shares, partial liquidation, a keeper reward, more than
one position per trader.
