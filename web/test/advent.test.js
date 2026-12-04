import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { Client, NETWORKS, QueryError, RateLimitError, retryAfterSeconds } from "../lib/gno.js";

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

test("healthy page: one bundled call per poll, at most one a minute", () => {
  const r = run("healthy");
  assert.equal(r.loadCalls, 4); // snapshot + 3 Attempts pages for first-solve bonuses
  assert.equal(step(r, "+60s").rpc, 5);
  assert.equal(step(r, "+10min").rpc, 14);
  assert.match(r.exprs[0], /^Calendar\(\)\+".*"\+Leaders\(\)\+".*"\+Progress\("g1\w+"\)$/);
});

test("reload with a warm cache: bonuses come from storage, not from paging Attempts", () => {
  const storage = join(tmp, "healthy.json");
  run("healthy", "--save", storage);
  const r = run("healthy", "--storage", storage);
  assert.equal(r.loadCalls, 1);
  assert.equal(step(r, "load").indexer, 0);
});

test("rate limited from the first call: one call, then silence until retry-after, then recovery", () => {
  const r = run("ratelimited");
  const load = step(r, "load");
  assert.equal(load.rpc, 1);
  assert.match(load.chainStatus, /^Onyx RPC is rate limiting this connection, retrying at \d\d:\d\d\.$/);
  assert.ok(!load.doors.includes("Locked"), load.doors.join());
  assert.equal(step(r, "+10min").rpc, 1);
  const after = step(r, "+20min");
  assert.equal(after.refused, 1);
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
  assert.match(load.chainStatus, /rate limiting this connection, retrying at \d\d:\d\d\. Showing the calendar as of \d\d:\d\d\.$/);
  assert.match(load.leaderStatus, /^Scoreboard as of \d\d:\d\d/);
  assert.match(load.progress, /Showing your last synced progress/);
  assert.equal(load.leaders, 3);
});

test("a reload during a lockout does not ask the RPC at all", () => {
  const storage = join(tmp, "locked.json");
  run("ratelimited", "--only-load", "--save", storage);
  const r = run("ratelimited", "--only-load", "--storage", storage);
  assert.equal(r.loadCalls, 0);
  assert.match(step(r, "load").chainStatus, /rate limiting this connection/);
});
