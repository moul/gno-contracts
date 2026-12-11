# web: the dapps dashboard

A static page that talks to the realms in this repo straight from the browser.
Published at <https://moul.github.io/gno-contracts/>.

- **Reads** go to the chain's JSON-RPC (`vm/qrender`, `vm/qeval`, `vm/qfuncs`,
  `vm/qfile`). Every public gno RPC sends `access-control-allow-origin: *`, so no
  server or proxy sits in between.
- **Writes** depend on who you are, set once in the header's **Connect** modal, which
  always shows the address the page acts for:
  - **Adena** ([adena.app](https://adena.app), suggested when it is missing). The page
    never sets gas: the wallet simulates the call and shows the fee before signing.
  - **gnokey CLI.** The Connect modal saves an address or key name on this browser. Every write opens a modal with the
    `gnokey maketx call` to paste, prefilled with the saved identity. The page
    runs the call through `.app/simulate` (no signature needed for a call) and fills
    in the measured gas plus 30% and a fee at twice the chain's floor. It never
    prints a gas figure it did not measure.
- **🧪 Dry run**, the header toggle: every write is simulated as the connected
  address instead of sent, and the result lands in a dashed yellow box: what the call
  would return or the panic it would hit, the gas and fee, the storage it would lock,
  and the events it would emit. Nothing is signed.
- **No build step, no dependency.** Plain ES modules; what is in this folder is what
  is served. [`lib/amino.js`](./lib/amino.js), the encoder simulation needs, is copied
  from [moul/gno4](https://github.com/moul/gno4/blob/main/web/amino.js), where it is
  tested byte for byte against gnokey.

## Run it locally

```bash
make web            # http://127.0.0.1:8080
make test-web       # the live apps under node, against a scripted chain (test/)
```

The `local` network targets a `gnodev` on `127.0.0.1:26657`.

## Every realm gets the generic view

`#/r/<path>[:<args>]` shows a realm three ways:

| tab | what |
|---|---|
| Render | the markdown `Render()` returns, links rewired to stay in the dashboard |
| Functions | every exported function: a read one becomes a `qeval` form, a crossing one (`cur realm` first) a wallet transaction |
| Source | every deployed file on one page, code first, then tests, then the rest |

The list of realms comes from `contracts.json` on `main`, filtered to what is
uploaded on the selected network.

## Custom apps

A realm with its own page carries a **⚡ live app** badge, on its card and in the
list, and sorts first. Today:

| realm | page | what it adds |
|---|---|---|
| `affinity/gen1` (onyx-1) | [`affinity.js`](./apps/affinity.js) | a seven-step story for a projector (← →, Present), the live web as a force-directed graph (clusters coloured, matches thick, one-sided dashed, vetoes hidden), a person's profile, ties, suggestions and matches, Set affinity, Propose, Join a team, the teams and events examples |
| `x/daily/counter/v0` | [`counter.js`](./apps/counter.js) | live value, Inc / Dec buttons |
| `x/daily/dice/v0` | [`dice.js`](./apps/dice.js) | the distribution as bars, Roll, your own rolls |
| `x/daily/hangman/v0` | [`hangman.js`](./apps/hangman.js) | gallows and word lifted from `Render`, an A to Z keyboard of `Guess` calls |
| `x/daily/eightball/v1` | [`eightball.js`](./apps/eightball.js) | a question box, the answer the transaction returned |

## Optimistic UI

A live app shows a write the moment it leaves, before the chain has it: the counter
moves, the die spins, the letter is marked, the 8-ball shakes, all styled as pending
with an "N pending" chip. "Leaves" is the wallet popup opening, or the visitor
clicking "I sent it" in the gnokey modal; a dry run never counts. Each refresh tells
[`lib/optimistic.js`](./lib/optimistic.js)'s queue what the chain now shows, and only
the visitor's own change settles the visitor's entry: a row of the realm's history with
their address on it (counter, 8-ball), their own `RollsOf` (dice). A realm-wide count
like `Total()` moves for everyone, so it never settles anything. Hangman's guesses carry
no address, so a letter settles on the letter. A rejected popup rolls the change back at
once. A change the chain never shows rolls back after 3 minutes, and says so. Nothing is
shown as pending before the page has read the realm once, or without a connected
address to attribute it to.

## Adding a demo

1. A line in [`apps/index.js`](./apps/index.js): `{ path, title, blurb }`. It shows on
   the front page and opens in the generic view.
2. When it deserves its own UI, write `apps/<name>.js` exporting
   `mount(el, { client, net, path, call, wallet })`, where
   `call(func, args, { send, onSubmit })` sends `send` (e.g. `"1000000ugnot"`) with the
   call and fires `onSubmit` as the transaction leaves. Return a cleanup function, and add
   `module: "<name>"` to its line. [`apps/counter.js`](./apps/counter.js) is the
   worked example: it polls `Value()` and turns `Inc` / `Dec` into buttons.
3. An app that drives several realms calls `callPath(pkgPath, func, args, { send,
   onSubmit })`. A package the catalog on `main` does not list yet names its live path
   per network with `onchain: { onyx: "gno.land/r/…" }`; its card then links to that
   network from any other.

## The affinity app

It reads onyx-1 only, where the affinity packages of PR 432 are live, from one
generation 2 address page per person (`vm/qrender`), crawled breadth first from the
hackathon's participants, the events' attendees and the connected address, at most 40
pages, one at a time, once a minute. The public onyx RPC rate-limits (a 429 without
CORS headers, which a browser reports as a CORS failure) and leaves some requests
hanging, so the client gives each of the two onyx RPCs 8 s before it asks the other,
every read has a 20 s deadline and three tries with backoff (the RPC's own retry time on a 429),
and a refresh that fails keeps the last web on screen, marked stale, with the time of
the next try (30 s, doubling to 5 min). The last good web is kept in `localStorage`, so
a projector that boots while the RPC refuses still has something to show. An RPC
can also fall behind: on 2026-12-11 `rpc.onyx` sat 5,900 blocks back, catching up,
and answered "package not found" for a realm published since. So the app asks
both RPCs for their `status` before reading (at most once per five minutes) and
asks one that is catching up, or 30 blocks behind the other, last; and any page
that gets "package not found" from one RPC asks the other before believing it
(`lib/gno.js`, `test/rpc.test.js`). Pure logic
lives in [`apps/affinity-data.js`](./apps/affinity-data.js) and the story in
[`apps/affinity-story.js`](./apps/affinity-story.js); `test/affinity.test.js` drives
all three.

## Deploy

`.github/workflows/web.yml` publishes this folder to the `gh-pages` branch on every
push to `main` that touches `web/`. The branch holds only the latest copy.
