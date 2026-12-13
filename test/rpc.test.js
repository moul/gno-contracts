// The client against an RPC that fell behind or hangs, as rpc.onyx did on
// 2026-12-11: 5,900 blocks behind and catching up, answering "package not
// found" for teams/v2 while onbloc served it.
import assert from "node:assert/strict";
import { test } from "node:test";
import { Client, NETWORKS, QueryError } from "../lib/gno.js";

const ok = (data) => new Response(JSON.stringify({ result: { response: { ResponseBase: { Error: null, Data: btoa(data), Log: "" } } } }));
const missing = (pkg) => new Response(JSON.stringify({ result: { response: { ResponseBase: {
  Error: { "@type": "/vm.InvalidPkgPathError" }, Data: null,
  Log: `--= Error =--\nData: vm.InvalidPkgPathError{abciError:vm.abciError{}}\nMsg Traces:\n    0  /gnoroot/gno.land/pkg/sdk/vm/errors.go:89 - package not found: ${pkg}\n`,
} } } }));
const status = (height, catchingUp) => new Response(JSON.stringify({ result: { sync_info: { latest_block_height: String(height), catching_up: catchingUp } } }));
const method = (init) => JSON.parse(init.body).method;

test("package not found from a node behind is asked of the next RPC, which then goes first", async (t) => {
  NETWORKS.lagtest = { chainId: "x", rpcs: ["https://lag1.test", "https://lag2.test"], web: "" };
  const asked = [];
  t.mock.method(globalThis, "fetch", async (url) => {
    asked.push(url);
    return url.includes("lag1") ? missing("gno.land/r/x/v2") : ok("(5 int)");
  });
  const client = new Client("lagtest");
  assert.equal(await client.eval("gno.land/r/x/v2", "N()"), "(5 int)");
  assert.deepEqual(asked, ["https://lag1.test", "https://lag2.test"]);
  assert.equal(client.endpoint, "https://lag2.test"); // the gnokey modal's default remote too
  asked.length = 0;
  assert.equal(await new Client("lagtest").eval("gno.land/r/x/v2", "N()"), "(5 int)");
  assert.deepEqual(asked, ["https://lag2.test"]);
});

test("package not found from every RPC is a real QueryError, and the first is trusted again", async (t) => {
  NETWORKS.gonetest = { chainId: "x", rpcs: ["https://gone1.test", "https://gone2.test"], web: "" };
  const asked = [];
  t.mock.method(globalThis, "fetch", async (url) => { asked.push(url); return missing("gno.land/r/typo"); });
  const client = new Client("gonetest");
  const err = await client.render("gno.land/r/typo").catch((e) => e);
  assert.ok(err instanceof QueryError);
  assert.match(err.message, /package not found: gno.land\/r\/typo/);
  assert.deepEqual(asked, ["https://gone1.test", "https://gone2.test"]);
  asked.length = 0;
  await client.render("gno.land/r/typo").catch(() => {});
  assert.deepEqual(asked, ["https://gone2.test", "https://gone1.test"]); // nobody set aside: plain preference order
});

test("an RPC that hangs past the network's deadline is dropped for the next one", async (t) => {
  NETWORKS.hangtest = { chainId: "x", rpcs: ["https://hang1.test", "https://hang2.test"], web: "", timeout: 30 };
  t.mock.method(globalThis, "fetch", (url, init) => {
    if (url.includes("hang2")) return Promise.resolve(ok("(1 int)"));
    return new Promise((_, reject) => init.signal.addEventListener("abort", () => reject(init.signal.reason)));
  });
  const client = new Client("hangtest");
  assert.equal(await client.eval("p", "A()"), "(1 int)");
  assert.equal(client.endpoint, "https://hang2.test");
});

test("checkSync sets aside an RPC catching up or behind, once per five minutes, never with one RPC", async (t) => {
  NETWORKS.synctest = { chainId: "x", rpcs: ["https://s1.test", "https://s2.test", "https://s3.test"], web: "" };
  NETWORKS.solotest = { chainId: "x", rpc: "https://solo.test", web: "" };
  const asked = [];
  t.mock.method(globalThis, "fetch", async (url, init) => {
    asked.push(`${url} ${method(init)}`);
    if (method(init) === "status") {
      return url.includes("s1") ? status(1781887, true) : url.includes("s2") ? status(1787700, false) : status(1787775, false);
    }
    return ok("(1 int)");
  });
  const client = new Client("synctest");
  const seen = await client.checkSync();
  assert.equal(seen.length, 3);
  // s1 is catching up, s2 is 75 blocks behind s3: both set aside, s3 goes first.
  assert.equal(client.endpoint, "https://s3.test");
  asked.length = 0;
  await client.eval("p", "A()");
  assert.deepEqual(asked, ["https://s3.test abci_query"]);
  asked.length = 0;
  assert.equal(await client.checkSync(), null);
  assert.equal(await new Client("solotest").checkSync(), null);
  assert.deepEqual(asked, []);
});

test("checkSync with an RPC that does not answer compares the rest and never throws", async (t) => {
  NETWORKS.sync2test = { chainId: "x", rpcs: ["https://t1.test", "https://t2.test"], web: "" };
  t.mock.method(globalThis, "fetch", async (url) => {
    if (url.includes("t1")) throw new TypeError("Failed to fetch");
    return status(10, false);
  });
  const client = new Client("sync2test");
  assert.deepEqual(await client.checkSync(), [{ url: "https://t2.test", height: 10, catchingUp: false }]);
  assert.equal(client.endpoint, "https://t1.test"); // not compared, not set aside
});
