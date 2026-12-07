// The gnokey commands the no-wallet modal prints: `node --test web/test/`.
// One block with a tab per RPC and one for gnotx; the tab shown by default is
// the RPC that last answered the page, unless the viewer chose one before.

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
const binOf = (text) => text.split("\n")[1].split(" ")[0];

test("tabs: both RPCs in network order, then gnotx on the last answering one", async (t) => {
  const cases = [
    { name: "nothing remembered", preferred: null, gnotx: CORE },
    { name: "onbloc answered last", preferred: ONBLOC, gnotx: ONBLOC },
    { name: "a stale RPC remembered", preferred: "https://gone.example:443", gnotx: CORE },
  ];
  for (const c of cases) {
    await t.test(c.name, () => {
      store.clear();
      if (c.preferred) store.set("gno:rpc:onyx", JSON.stringify({ preferred: c.preferred }));
      const list = gnokey.tabs(OPTS);
      assert.deepEqual(list.map((x) => x.label), ["rpc.onyx.testnets.gno.land", "onyx.rpc.onbloc.xyz", "gnotx"]);
      assert.deepEqual(list.map((x) => remoteOf(x.text)), [CORE, ONBLOC, c.gnotx]);
      assert.deepEqual(list.map((x) => binOf(x.text)), ["gnokey", "gnokey", "gnotx"]);
      for (const x of list) assert.match(x.text, /-pkgpath gno\.land\/r\/demo\/advent\/v3 \\\n {2}-func Submit/);
      // gnotx is the same command with the binary swapped.
      assert.equal(list[2].text.replace("gnotx maketx", "gnokey maketx"), gnokey.command({ ...OPTS, remote: c.gnotx }));
    });
  }
});

test("pick: the viewer's choice, else the last answering RPC, else the first", async (t) => {
  store.clear();
  const list = gnokey.tabs(OPTS);
  const cases = [
    { name: "nothing chosen, core answered", chosen: null, preferred: CORE, want: CORE },
    { name: "nothing chosen, onbloc answered", chosen: null, preferred: ONBLOC, want: ONBLOC },
    { name: "gnotx chosen", chosen: "gnotx", preferred: ONBLOC, want: "gnotx" },
    { name: "core chosen while onbloc answered", chosen: CORE, preferred: ONBLOC, want: CORE },
    { name: "a stale choice", chosen: "https://gone.example:443", preferred: ONBLOC, want: ONBLOC },
    { name: "nothing known", chosen: null, preferred: null, want: CORE },
  ];
  for (const c of cases) await t.test(c.name, () => assert.equal(gnokey.pick(list, c.chosen, c.preferred), c.want));
});

test("copy: the clipboard gets the visible tab's command, header dropped", async (t) => {
  store.clear();
  for (const tab of gnokey.tabs(OPTS)) {
    await t.test(tab.label, () => {
      const copied = gnokey.copyText(tab.text);
      assert.equal(`# onyx\n${copied}`, tab.text);
      assert.ok(copied.startsWith(`${binOf(tab.text)} maketx call`));
      assert.equal(remoteOf(copied), tab.remote);
    });
  }
});

test("saved tab: remembered per viewer, and storage failing is not fatal", () => {
  store.clear();
  assert.equal(gnokey.savedTab(), null);
  gnokey.saveTab("gnotx");
  assert.equal(gnokey.savedTab(), "gnotx");
  const real = globalThis.localStorage;
  globalThis.localStorage = { getItem() { throw new Error("denied"); }, setItem() { throw new Error("denied"); } };
  try {
    assert.equal(gnokey.savedTab(), null);
    assert.doesNotThrow(() => gnokey.saveTab(CORE));
  } finally {
    globalThis.localStorage = real;
  }
});

test("tabs: a network with a single rpc has it and gnotx", () => {
  store.clear();
  const list = gnokey.tabs({ ...OPTS, net: "mainnet", cfg: NETWORKS.mainnet });
  assert.deepEqual(list.map((x) => x.id), [NETWORKS.mainnet.rpc, "gnotx"]);
  assert.equal(remoteOf(list[1].text), NETWORKS.mainnet.rpc);
});

test("command: without a remote, the first listed RPC", () => {
  assert.equal(remoteOf(gnokey.command(OPTS)), CORE);
});
