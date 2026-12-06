// The gnokey commands the no-wallet modal prints: `node --test web/test/`.
// The first command talks to the RPC that last answered the page; the other
// RPC is printed beside it, the way out of a 429 on the first.

import { test } from "node:test";
import assert from "node:assert/strict";

const store = new Map();
globalThis.localStorage = {
  getItem: (k) => (store.has(k) ? store.get(k) : null),
  setItem: (k, v) => store.set(k, String(v)),
  removeItem: (k) => store.delete(k),
};

const { NETWORKS } = await import("../lib/gno.js");
const gnokey = await import("../lib/gnokey.js");

const CORE = "https://rpc.onyx.testnets.gno.land:443";
const ONBLOC = "https://onyx.rpc.onbloc.xyz:443";
NETWORKS.onyx.rpcs = [CORE, ONBLOC];

const OPTS = {
  net: "onyx", cfg: NETWORKS.onyx, pkgPath: "gno.land/r/demo/advent/v3", func: "Submit",
  args: ["6", "a guess"], send: "", key: "mykey", gasWanted: 1000, gasFee: 2,
};
const remoteOf = (text) => text.match(/-remote (\S+)/)[1];

test("commands: last answering RPC first, the other one beside it", async (t) => {
  const cases = [
    { name: "nothing remembered", preferred: null, want: [CORE, ONBLOC] },
    { name: "onbloc answered last", preferred: ONBLOC, want: [ONBLOC, CORE] },
    { name: "core answered last", preferred: CORE, want: [CORE, ONBLOC] },
    { name: "a stale RPC remembered", preferred: "https://gone.example:443", want: [CORE, ONBLOC] },
  ];
  for (const c of cases) {
    await t.test(c.name, () => {
      store.clear();
      if (c.preferred) store.set("gno:rpc:onyx", JSON.stringify({ preferred: c.preferred }));
      const cmds = gnokey.commands(OPTS);
      assert.deepEqual(cmds.map((x) => x.remote), c.want);
      assert.deepEqual(cmds.map((x) => remoteOf(x.text)), c.want);
      for (const x of cmds) assert.match(x.text, /-func Submit/);
    });
  }
});

test("command: a network with a single rpc has no alternative", () => {
  store.clear();
  const cmds = gnokey.commands({ ...OPTS, net: "mainnet", cfg: NETWORKS.mainnet });
  assert.equal(cmds.length, 1);
  assert.equal(remoteOf(cmds[0].text), NETWORKS.mainnet.rpc);
});

test("command: without a remote, the first listed RPC", () => {
  assert.equal(remoteOf(gnokey.command(OPTS)), CORE);
});
