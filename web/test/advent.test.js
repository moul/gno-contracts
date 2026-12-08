import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { Client, NETWORKS, NetworkError, QueryError, RateLimitError, retryAfterSeconds } from "../lib/gno.js";

const harness = join(dirname(fileURLToPath(import.meta.url)), "advent-harness.js");
const run = (...args) => JSON.parse(execFileSync(process.execPath, [harness, ...args], { encoding: "utf8" }));
const step = (report, label) => report.steps.find((s) => s.label === label);
const tmp = mkdtempSync(join(tmpdir(), "advent-"));
process.on("exit", () => rmSync(tmp, { recursive: true, force: true }));

const onyx429 = () => new Response(
  JSON.stringify({ error: { code: -32000, message: "Per-IP rate limit exceeded; retry after 600 seconds." } }),
  { status: 429 });

test("retryAfterSeconds reads the header, then the message, then a default", () => {
  for (const [header, message, want] of [
    ["120", "", 120],
    [null, "Per-IP rate limit exceeded; retry after 600 seconds.", 600],
    [new Date(Date.now() + 90_000).toUTCString(), "", 90],
    [null, "slow down", 300],
  ]) assert.ok(Math.abs(retryAfterSeconds(header, message) - want) <= 1, `${header} ${message}`);
});

test("a 429 throws RateLimitError and locks the client out without asking again", async (t) => {
  NETWORKS.ratetest = { chainId: "x", rpc: "https://rate.test", web: "" };
  let asked = 0;
  t.mock.method(globalThis, "fetch", async () => { asked++; return onyx429(); });
  const client = new Client("ratetest");
  const err = await client.eval("gno.land/r/x", "A()").catch((e) => e);
  assert.ok(err instanceof RateLimitError && err instanceof QueryError);
  assert.ok(Math.abs(err.retryAt - (Date.now() + 600_000)) < 2000);
  assert.equal(await new Client("ratetest").render("gno.land/r/x").catch((e) => e.constructor), RateLimitError);
  assert.equal(asked, 1);
  assert.ok(client.retryAt > Date.now());
});

test("a -32000 rate-limit body is a RateLimitError even with HTTP 200; other -32000 are not", async (t) => {
  NETWORKS.ratetest2 = { chainId: "x", rpc: "https://rate2.test", web: "" };
  const bodies = [
    { error: { code: -32000, message: "Internal error", data: "boom" } },
    { error: { code: -32000, message: "Per-IP rate limit exceeded; retry after 30 seconds." } },
  ];
  t.mock.method(globalThis, "fetch", async () => new Response(JSON.stringify(bodies.shift())));
  const client = new Client("ratetest2");
  assert.equal((await client.eval("p", "A()").catch((e) => e)).constructor, QueryError);
  const err = await client.eval("p", "A()").catch((e) => e);
  assert.ok(err instanceof RateLimitError);
  assert.ok(Math.abs(err.retryAt - (Date.now() + 30_000)) < 2000);
});

test("a client with several RPCs moves on from a 429, a network error and a 5xx", async (t) => {
  NETWORKS.fallbacktest = { chainId: "x", rpcs: ["https://f1.test", "https://f2.test", "https://f3.test", "https://f4.test"], web: "" };
  const asked = [];
  const ok = { result: { response: { ResponseBase: { Error: null, Data: btoa("(1 int)"), Log: "" } } } };
  t.mock.method(globalThis, "fetch", async (url) => {
    asked.push(url);
    if (url.includes("f1")) return onyx429();
    if (url.includes("f2")) throw new TypeError("Failed to fetch");
    if (url.includes("f3")) return new Response("bad gateway", { status: 502 });
    return new Response(JSON.stringify(ok));
  });
  const client = new Client("fallbacktest");
  assert.equal(await client.eval("p", "A()"), "(1 int)");
  assert.deepEqual(asked, ["https://f1.test", "https://f2.test", "https://f3.test", "https://f4.test"]);
  assert.equal(client.endpoint, "https://f4.test");
  asked.length = 0;
  await client.eval("p", "A()");
  assert.deepEqual(asked, ["https://f4.test"]); // the one that answered goes first
});

test("a client whose RPCs all fail says how: 429 everywhere, or unreachable", async (t) => {
  NETWORKS.alltest = { chainId: "x", rpcs: ["https://g1.test", "https://g2.test"], web: "" };
  NETWORKS.downtest = { chainId: "x", rpcs: ["https://h1.test", "https://h2.test"], web: "" };
  t.mock.method(globalThis, "fetch", async (url) => {
    if (url.startsWith("https://h")) throw new TypeError("Failed to fetch");
    return onyx429();
  });
  const limited = await new Client("alltest").eval("p", "A()").catch((e) => e);
  assert.ok(limited instanceof RateLimitError, limited.message);
  assert.deepEqual(limited.endpoints, ["g1.test", "g2.test"]);
  const down = await new Client("downtest").eval("p", "A()").catch((e) => e);
  assert.ok(down instanceof NetworkError && !(down instanceof RateLimitError), down.message);
  assert.deepEqual(down.endpoints, ["h1.test", "h2.test"]);
});

test("healthy page: one bundled call per poll, at most one a minute", () => {
  const r = run("healthy");
  assert.equal(r.loadCalls, 4); // snapshot + 3 Attempts pages for first-solve bonuses
  assert.equal(step(r, "+60s").rpc, 5);
  assert.equal(step(r, "+10min").rpc, 14);
  assert.match(r.exprs[0], /^Calendar\(\)\+".*"\+Leaders\(\)\+".*"\+Progress\("g1\w+"\)$/);
});

test("Onyx plays on v3 and links the v1 season", () => {
  const load = step(run("healthy", "--only-load"), "load");
  assert.equal(load.realmLink, "https://onyx.testnets.gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/advent/v3");
  assert.equal(load.seasonOne, "https://onyx.testnets.gno.land/r/g1f4k94fjje9tpeekkrnyv2qc7stwxdqp9vcfjg8/advent/v1");
});

test("reload with a warm cache: bonuses come from storage, not from paging Attempts", () => {
  const storage = join(tmp, "healthy.json");
  run("healthy", "--save", storage);
  const r = run("healthy", "--storage", storage);
  assert.equal(r.loadCalls, 1);
  assert.equal(step(r, "load").indexer, 0);
});

test("every RPC rate limited: one call each, a plain 429 with a countdown, silence, then recovery", () => {
  const r = run("ratelimited");
  const load = step(r, "load");
  assert.deepEqual([load.rpc, load.a, load.b], [2, 1, 1]);
  assert.match(load.chainStatus, /^Onyx RPC is rate limiting us \(HTTP 429\)\. Tried rpc-a\.onyx\.test, rpc-b\.onyx\.test\. Retrying in 10m 02s \(at \d\d:\d\d\)\.$/);
  assert.ok(!load.doors.includes("Locked"), load.doors.join());
  assert.match(step(r, "+60s").chainStatus, /Retrying in 9m 02s/); // the countdown is live
  assert.equal(step(r, "+10min").rpc, 2);
  const after = step(r, "+20min");
  assert.equal(after.refused, 2);
  assert.equal(after.open, "4/24");
  assert.equal(after.chainStatus, "");
});

test("rate limited with a cached calendar: last good doors, marked stale, never Locked", () => {
  const storage = join(tmp, "warm.json");
  run("healthy", "--save", storage);
  const load = step(run("cached-ratelimited", "--storage", storage), "load");
  assert.equal(load.open, "4/24");
  assert.equal(load.doors[0], "4 attempts · 3 solves");
  assert.ok(!load.doors.includes("Locked"), load.doors.join());
  assert.match(load.chainStatus, /^Onyx RPC is rate limiting us \(HTTP 429\)\..* Showing the last calendar read, stale since \d\d:\d\d\.$/);
  assert.match(load.leaderStatus, /^Scoreboard as of \d\d:\d\d; Onyx RPC is rate limiting us \(HTTP 429\)\.$/);
  assert.match(load.progress, /Showing your last synced progress/);
  assert.equal(load.leaderRows.filter((row) => row.className.startsWith("leader-row")).length, 3);
});

test("leaderboard: a short board shows everyone, the viewer marked in place, and the total", () => {
  const rows = step(run("healthy", "--only-load"), "load").leaderRows;
  assert.deepEqual(rows.map((row) => row.className), ["leader-row", "leader-row", "leader-row leader-you", "leader-total"]);
  assert.equal(rows.at(-1).text, "3 players in total");
});

test("leaderboard: top ten only, then the viewer's own rank as an extra row", () => {
  const rows = step(run("crowded", "--only-load"), "load").leaderRows;
  const ranked = rows.filter((row) => row.className.startsWith("leader-row"));
  assert.equal(ranked.length, 11);
  assert.ok(ranked.slice(0, 10).every((row) => !row.className.includes("leader-extra") && !row.text.includes("you")));
  assert.equal(ranked[10].className, "leader-row leader-you leader-extra");
  assert.match(ranked[10].text, /^15g1manfred…dlf5 · you2 points$/);
  assert.equal(rows.at(-1).className, "leader-total");
  assert.equal(rows.at(-1).text, "15 players in total");
});

test("leaderboard: every address links to its Gnoscope profile on Onyx, in a new tab", () => {
  const rows = step(run("crowded", "--only-load"), "load").leaderRows.filter((row) => row.className.startsWith("leader-row"));
  for (const row of rows) {
    assert.match(row.title, /^g1\w+$/);
    assert.equal(row.href, `https://gnoscope.com/address/${row.title}?network=onyx`);
    assert.equal(row.target, "_blank");
    assert.equal(row.rel, "noopener");
    assert.ok(row.text.includes(`${row.title.slice(0, 9)}…${row.title.slice(-4)}`), row.text);
    assert.ok(row.linkClass.split(" ").includes("ext-link"), row.linkClass);
  }
});

// The owner's ask: an address link is blue like the gnotx repo link. Both carry
// .ext-link, styled once in the shared sheet, and the advent sheet must not
// override it back to its gold or inherited ink.
test("links: player addresses and the gnotx repo share one link style", async () => {
  const { readFile } = await import("node:fs/promises");
  const shared = await readFile(new URL("../style.css", import.meta.url), "utf8");
  const advent = await readFile(new URL("../advent/style.css", import.meta.url), "utf8");
  const gnokeySrc = await readFile(new URL("../lib/gnokey.js", import.meta.url), "utf8");
  assert.match(gnokeySrc, /<a class="ext-link" href="\$\{GNOTX_REPO\}"/);
  for (const state of ["", ":hover", ":focus-visible"]) {
    const rule = shared.match(new RegExp(`\\.ext-link${state}[^{]*\\{([^}]*)\\}`))?.[1] || "";
    assert.match(rule, /color: LinkText/, `.ext-link${state}`);
  }
  assert.match(shared.match(/\.ext-link:focus-visible \{([^}]*)\}/)[1], /outline: 2px solid/);
  assert.doesNotMatch(advent, /\.(player|ext)-link[^{]*\{[^}]*color/);
});

test("a reload during a lockout does not ask the RPC at all", () => {
  const storage = join(tmp, "locked.json");
  run("ratelimited", "--only-load", "--save", storage);
  const r = run("ratelimited", "--only-load", "--storage", storage);
  assert.equal(r.loadCalls, 0);
  assert.match(step(r, "load").chainStatus, /rate limiting us \(HTTP 429\)/);
});

test("first RPC rate limited, second answers: no outage, and the second is remembered", () => {
  const r = run("fallback");
  const load = step(r, "load");
  assert.equal(load.chainStatus, "");
  assert.equal(load.open, "4/24");
  assert.equal(load.a, 1); // asked once, then left alone for its lockout
  assert.equal(step(r, "+10min").a, 1);
  assert.match(load.stored, /"preferred":"https:\/\/rpc-b\.onyx\.test:443"/);
  const storage = join(tmp, "fallback.json");
  run("fallback", "--only-load", "--save", storage);
  const again = run("healthy", "--only-load", "--storage", storage);
  assert.deepEqual([step(again, "load").a, step(again, "load").b], [0, 1]); // a reload starts at the one that worked
});

test("first RPC unreachable, second answers: no outage", () => {
  const load = step(run("fallback-down"), "load");
  assert.equal(load.chainStatus, "");
  assert.equal(load.open, "4/24");
  assert.deepEqual([load.a, load.b], [1, 4]);
});

test("every RPC unreachable: says network or CORS, not 429, and keeps the cached calendar marked stale", () => {
  const cold = step(run("down"), "load");
  assert.match(cold.chainStatus, /^Onyx RPC is unreachable from this browser \(network error or CORS refusal\)\. Tried rpc-a\.onyx\.test, rpc-b\.onyx\.test\. Retrying in 2m 00s/);
  assert.doesNotMatch(cold.chainStatus, /429/);
  const storage = join(tmp, "warm-down.json");
  run("healthy", "--save", storage);
  const warm = step(run("cached-down", "--storage", storage), "load");
  assert.equal(warm.open, "4/24");
  assert.equal(warm.doors[0], "4 attempts · 3 solves");
  assert.match(warm.chainStatus, /unreachable.* Showing the last calendar read, stale since \d\d:\d\d\.$/);
});
