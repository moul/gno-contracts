# perpdemo

A one-market perpetual futures exchange (BTC-GNOT) on gno.land, the demo of
[`p/moul/x/perp`](../../../../p/moul/x/perp). A vault is the counterparty of every trade, the way
Hyperliquid's HLP is: no order book, no external market maker. Traders deposit ugnot, open a long
or a short at the oracle price with up to 10x leverage, close against the vault, and withdraw.
Anyone may liquidate a position whose equity falls below 5% of its notional. Funding moves every
100 blocks, paid by the crowded side, so the vault is paid for carrying the net skew.

| function | who | |
|---|---|---|
| `Deposit()` | a wallet, with `-send` | credit the free balance |
| `Withdraw(amount)` | anyone | send free balance back |
| `Open(size, margin)` | anyone | size in micro-BTC, negative is short |
| `Close()` | anyone | settle against the vault into the free balance |
| `Liquidate(trader)` | anyone | below maintenance: the caller keeps 25% of the remaining equity (free balance), the vault the rest; aborts on a healthy position |
| `VaultDeposit()` | a wallet, with `-send` | LP: put ugnot in the vault, mint shares at the share price |
| `VaultWithdraw(shares)` | anyone | LP: burn shares for their value, 20 blocks after the last deposit |
| `SetPrice(price)` | owner | the mocked oracle, ugnot per BTC |

The vault is priced on NAV: capital plus the traders' unrealized losses minus their gains, so
the vault's PnL accrues to the share price and nobody can buy in just before a losing trade
closes. A withdrawal cannot take the capital that the open interest needs behind it.

## Run it locally

```sh
make perp-scenario GNOROOT=/path/to/gnolang/gno   # the whole story, asserted, about 2 minutes
```

That builds gnodev and gnokey from `$GNOROOT`, starts a node on `127.0.0.1:36657`, and drives:
vault deposit, deposit, open a long, price +10%, close, withdraw, open a short, a refused
liquidation of a healthy position, price +8%, a keeper liquidation, the keeper's withdrawal
([scripts/perp-scenario.sh](../../../../scripts/perp-scenario.sh)).

To click around instead, with a gnodev built from the same gnolang/gno:

```sh
gnodev local -root $GNOROOT ./p/moul/x/perp ./r/moul/x/perpdemo
```

Open `http://127.0.0.1:8888/r/moul/x/perpdemo/v0`. The page lists the `gnokey` calls; seed the
vault first (`-func VaultDeposit -send 100000000ugnot`), since every trade needs a counterparty.

## What is mocked

- **The oracle.** The owner sets the price, labelled "demo oracle" in the code and on the page.
  A real market reads a signed price feed.
- **The quote asset.** Collateral is ugnot, so the market is BTC priced in GNOT. A USD market
  wants a bridged stablecoin, which is the IBC item below.
- **The vault.** One pool, one market. Shares are not transferable.

## Why gno

- The contract source is the on-chain artifact: every line above is readable in gnoweb at the
  realm path, and that is the code that runs.
- `Render()` is the UI: the market, vault and positions page needs no frontend and no indexer.
- Amounts are `int64` with explicit rounding, all products checked through 128 bits.

## Next: what gno adds

Checked against gnolang/gno master `62954e8` on 2026-12-15. No code here depends on any of these.

- **Account sessions**, delegated signing keys with spend limits and path restrictions
  ([gnolang/gno#5307](https://github.com/gnolang/gno/pull/5307), merged, `runtime.GetSessionInfo`
  on master): a trading session key scoped to this realm, one click per trade.
- **Realm transaction sponsorship**, `runtime.PayGas` and `PayStorage`
  ([gnolang/gno#5382](https://github.com/gnolang/gno/pull/5382), open, not on master): the
  exchange pays its traders' gas.
- **IBC bridge realms**: no IBC realm is in `examples/` on master yet (the earlier `r/aib/ibc`
  draft, [gnolang/gno#4655](https://github.com/gnolang/gno/pull/4655), was closed). They would
  bring BTC, ETH and a stablecoin in as collateral, the way Unit feeds Hyperliquid.
