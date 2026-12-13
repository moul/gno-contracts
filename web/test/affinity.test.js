// The affinity app (apps/affinity*.js) under node: the parsers against
// answers copied from onyx-1, the crawl, retry and layout, then the mounted
// app against a scripted chain: live, rate-limited (stale, not broken), and
// a write shown at once and settled only by the visitor's own row.

import { test } from "node:test";
import assert from "node:assert/strict";
import * as H from "./harness.js";
import * as app from "../apps/affinity.js";
import {
  LIVE, NS, PAGE_ROWS, parsePage, edgesOf, parseTeams, parseEvents, parseIntros, evalAddresses,
  retry, withTimeout, TimeoutError, crawl, layout, clusterSlots, clusterName, summarize,
} from "../apps/affinity-data.js";
import { STEPS } from "../apps/affinity-story.js";

// Six accounts as on onyx-1 (PR 432's live run): A = t1 t2 t3, B = t4 t5,
// bridge t3-t4 at 20/25, t6 one-sided toward t2 and vetoing t1.
const T = ["", "g1r46yea6xc6grs7nt4g2fdnz04jkpzdvvymm0r5", "g1r84ejkx36ukrpfe06lqgscz2jx5lyh4wlh3yap",
  "g14zkvwyrk75xg5zm0jeet9xaqrtd9kfchg92gmw", "g1xkrz6q2a47y8kj8ax9jl2k7r9hf0edcceu9c2w",
  "g19uqlma6ylvsch2e8d90nl6tj2cmx8y0r0jrqjz", "g1yaxgl7v68mdps02gujnseud34c8cp38x8cn4ka"];
const link = (a) => `[${a.slice(0, 8)}…${a.slice(-4)}](/r/${NS}/affinity/gen2/v1:${a})`;

// affinityChain answers the way the live realms do: gen2 address pages laid
// out by p/moul/affinity/page, the teams realm's People() and Teams(), the
// events realm's home and Attendees().
function affinityChain() {
  const c = { w: {}, cluster: {}, profile: {}, matches: {}, joined: [], fail: null, reads: 0 };
  const set = (a, b, w) => { (c.w[a] ||= {})[b] = w; };
  c.set = set;
  for (const [a, b, w] of [[1, 2, 90], [2, 1, 85], [1, 3, 80], [3, 1, 75], [2, 3, 70], [3, 2, 80], [4, 5, 90], [5, 4, 90], [3, 4, 20], [4, 3, 25], [6, 2, 60], [6, 1, -50]]) set(T[a], T[b], w);
  for (const i of [1, 2, 3]) c.cluster[T[i]] = T[1];
  for (const i of [4, 5, 6]) c.cluster[T[i]] = T[4];
  c.profile[T[5]] = { interests: ["gno", "matchmaking"], bio: "e2e test account" };
  c.matches[T[1]] = [T[2]]; c.matches[T[2]] = [T[1]];
  c.joined = [T[1], T[2], T[3], T[4], T[5]];
  const mutual = (a, b) => { const x = c.w[a]?.[b] || 0, y = c.w[b]?.[a] || 0; return x > 0 && y > 0 ? Math.min(x, y) : 0; };
  c.page = (a) => {
    let md = `# Affinity of \`${a.slice(0, 8)}…${a.slice(-4)}\`\n\`${a}\` · scope \`global\` · cluster ${link(c.cluster[a] || a)}\n\n`;
    md += `[Declare an affinity for them](/r/${NS}/affinity/gen2/v1$help&func=Set&scope=&to=${a}&weight=50)\n\n`;
    const p = c.profile[a];
    if (p) md += `## Profile\nInterests: ${p.interests.map((i) => `\`${i}\``).join(" ")}\n\n\n> ${p.bio}\n\n`;
    // Strongest first, PAGE_ROWS at most, as p/moul/affinity/page lays them out.
    const out = Object.entries(c.w[a] || {}).sort((x, y) => y[1] - x[1]).slice(0, PAGE_ROWS);
    const ties = Object.keys(c.w[a] || {}).filter((b) => mutual(a, b) > 0)
      .sort((x, y) => mutual(a, y) - mutual(a, x)).slice(0, PAGE_ROWS).map((b) => [b]);
    md += "## People\n" + (ties.length ? `| who | mutual affinity | their cluster |\n| --- | --- | --- |\n${ties.map(([b]) => `| ${link(b)} | ${mutual(a, b)} | ${link(c.cluster[b] || b)} |`).join("\n")}\n\n` : "*Nobody yet.*\n\n");
    md += "## People they may like\n*Nobody to suggest yet.*\n\n";
    const m = c.matches[a] || [];
    md += "## Matches\n" + (m.length ? `| with | mutual affinity |\n| --- | --- |\n${m.map((b) => `| ${link(b)} | ${mutual(a, b)} |`).join("\n")}\n\n` : "*No match yet.*\n\n");
    md += "## Declared\n" + (out.length ? `| for | weight | mutual | tags |\n| --- | --- | --- | --- |\n${out.map(([b, w]) => `| ${link(b)} | ${w} | ${mutual(a, b)} |  |`).join("\n")}\n\n` : "*Nothing declared.*\n\n");
    const about = Object.keys(c.w).filter((x) => c.w[x][a] !== undefined);
    md += "## Declared about them\n" + (about.length ? `| by | weight |\n| --- | --- |\n${about.map((x) => `| ${link(x)} | ${c.w[x][a]} |`).join("\n")}\n` : "*Nobody.*\n");
    return md;
  };
  const addrs = (list) => (list.length ? `(slice[${list.map((a) => `("${a}" .uverse.address)`).join(",")}] [].uverse.address)` : "(nil [].uverse.address)");
  c.answer = (kind, expr, path) => {
    c.reads++;
    if (c.fail) throw c.fail;
    if (path === LIVE.gen2 && kind === "render") return c.page(expr);
    if (path === LIVE.teams && expr === "People()") return addrs(c.joined);
    if (path === LIVE.teams && expr === "Teams()") return `(slice[(struct{${addrs(c.joined.slice(0, 3))},(230 int),(1 int)} x.Team)] []x.Team)`;
    if (path === LIVE.events && kind === "render") return `# Event matchmaker\n\n| event | title | attendees | organizer |\n| --- | --- | --- | --- |\n| [e2e8987](/r/${NS}/affinity/examples/events/v0:e2e8987) | e2e meetup | 4 | \`g1r46yea…m0r5\` |\n`;
    if (path === LIVE.events && expr.startsWith("Attendees(")) return addrs([T[1], T[2], T[3], T[4]]);
    if (path === LIVE.events && expr.startsWith("Intros(")) return "(nil []x.Intro)";
    throw new Error(`unexpected ${kind} ${path} ${expr}`);
  };
  return c;
}

// --------------------------------------------------------------- data

test("parsePage reads a gen2 address page, names behind the namespace included", () => {
  const c = affinityChain();
  const p = parsePage(c.page(T[5]));
  assert.equal(p.addr, T[5]);
  assert.equal(p.cluster, T[4], "the cluster link's target, not the namespace in its path");
  assert.deepEqual(p.profile, { interests: ["gno", "matchmaking"], bio: "e2e test account" });
  assert.deepEqual(p.people.map((x) => [x.addr, x.mutual]), [[T[4], 90]]);
  assert.ok(!p.people.some((x) => x.addr === NS));
  const t1 = parsePage(c.page(T[1]));
  assert.deepEqual(t1.matches, [{ addr: T[2], score: 85 }]);
  assert.deepEqual(t1.about.find((x) => x.addr === T[6]), { addr: T[6], weight: -50 });
  assert.throws(() => parsePage("# Hackathon teams\n"), /not an affinity address page/);
});

test("edgesOf: mutual, matched, one-sided, and a veto never drawn", () => {
  const c = affinityChain();
  const people = new Map(T.slice(1).map((a) => [a, parsePage(c.page(a))]));
  const edges = edgesOf(people);
  const find = (a, b) => edges.find((e) => (e.a === a && e.b === b) || (e.a === b && e.b === a));
  assert.equal(find(T[1], T[2]).kind, "match");
  assert.equal(find(T[1], T[2]).w, 85);
  assert.equal(find(T[4], T[5]).kind, "mutual");
  assert.deepEqual(find(T[6], T[2]), { a: T[6], b: T[2], w: 60, kind: "one" });
  assert.equal(find(T[6], T[1]), undefined, "the veto is hidden");
  assert.equal(find(T[3], T[4]).w, 20, "the bridge is mutual at the min");
  const slots = clusterSlots(people);
  assert.equal(slots.slot(T[1]), slots.slot(T[1]));
  assert.notEqual(slots.slot(T[1]), slots.slot(T[4]));
});

test("parsers for the teams and events answers, as onyx-1 returns them", () => {
  const teams = `(slice[(struct{(slice[("${T[3]}" .uverse.address),("${T[1]}" .uverse.address),("${T[2]}" .uverse.address)] [].uverse.address),(230 int),(0 int)} gno.land/r/${NS}/affinity/examples/teams/v2.Team),(struct{(slice[("${T[5]}" .uverse.address),("${T[4]}" .uverse.address)] [].uverse.address),(90 int),(0 int)} gno.land/r/${NS}/affinity/examples/teams/v2.Team)] []gno.land/r/${NS}/affinity/examples/teams/v2.Team)`;
  assert.deepEqual(parseTeams(teams), [{ members: [T[3], T[1], T[2]], cohesion: 230, matched: 0 }, { members: [T[5], T[4]], cohesion: 90, matched: 0 }]);
  const intros = `(slice[(struct{("${T[3]}" .uverse.address),(59 int),(1 int)} x.Intro),(struct{("${T[2]}" .uverse.address),(52 int),(1 int)} x.Intro)] []x.Intro)`;
  assert.deepEqual(parseIntros(intros), [{ addr: T[3], score: 59 }, { addr: T[2], score: 52 }]);
  assert.deepEqual(evalAddresses("(nil [].uverse.address)"), []);
  const c = affinityChain();
  assert.deepEqual(parseEvents(c.answer("render", "", LIVE.events)), [{ id: "e2e8987", title: "e2e meetup", attendees: 4, organizer: "g1r46yea…m0r5" }]);
});

test("retry waits out a rate limit until the RPC's own time, backs off otherwise, gives up", async () => {
  const waits = [];
  let n = 0;
  const v = await retry(async () => {
    n++;
    if (n === 1) throw Object.assign(new Error("429"), { retryAt: H.clock.now + 7000 });
    if (n === 2) throw new Error("HTTP 502");
    return "ok";
  }, { tries: 3, base: 1000, sleep: async (ms) => { waits.push(ms); }, onRetry: () => {} });
  assert.equal(v, "ok");
  assert.deepEqual(waits, [7000, 2000]);
  await assert.rejects(retry(async () => { throw new Error("down"); }, { tries: 2, sleep: async () => {} }), /down/);
});

test("withTimeout turns a hung read into a TimeoutError", async () => {
  let fire;
  const p = withTimeout(new Promise(() => {}), 12_000, (fn) => { fire = fn; return 1; }, () => {});
  fire();
  await assert.rejects(p, (e) => e instanceof TimeoutError && /12s/.test(e.message));
  assert.equal(await withTimeout(Promise.resolve(3), 1000), 3);
});

test("crawl follows ties from the seeds, keeps a failed page from before, says partial", async () => {
  const c = affinityChain();
  const first = await crawl({ page: async (a) => c.page(a), seeds: [T[5]] });
  assert.equal(first.people.size, 6, "t5 reaches everybody but never through the veto alone");
  assert.equal(first.partial, false);
  const second = await crawl({ page: async (a) => { if (a === T[3]) throw new Error("429"); return c.page(a); }, seeds: [T[5]], previous: first });
  assert.equal(second.partial, true);
  assert.ok(second.people.has(T[3]), "kept from the last read");
  const capped = await crawl({ page: async (a) => c.page(a), seeds: [T[1]], max: 3 });
  assert.equal(capped.people.size, 3);
});

test("layout is deterministic and stays in the frame", () => {
  const ids = T.slice(1);
  const edges = [{ a: T[1], b: T[2], w: 85, kind: "match" }, { a: T[4], b: T[5], w: 90, kind: "mutual" }];
  const a = layout(ids, edges, { width: 1000, height: 600 });
  const b = layout(ids, edges, { width: 1000, height: 600 });
  for (const id of ids) {
    assert.deepEqual(a.get(id), b.get(id));
    assert.ok(a.get(id).x >= 0 && a.get(id).x <= 1000 && a.get(id).y >= 0 && a.get(id).y <= 600);
  }
});

test("the story has 5 to 7 steps, each with a title, a lead, points and an SVG", () => {
  assert.ok(STEPS.length >= 5 && STEPS.length <= 7);
  for (const s of STEPS) {
    assert.ok(s.title && s.lead && s.points.length >= 1 && s.points.length <= 3);
    const svg = s.svg({ motion: true });
    assert.match(svg, /^<svg[^>]+viewBox="0 0 960 540"/);
    assert.match(svg, /aria-label="[^"]+"/);
    assert.ok(!/<id>/.test(svg), "a literal <id> would be parsed as a tag");
  }
  assert.ok(!STEPS[5].svg({ motion: false }).includes("animateMotion"), "reduced motion drops the movers");
  assert.ok(STEPS[5].svg({ motion: true }).includes("animateMotion"));
});

// --------------------------------------------------------------- the app

function tabs(el) {
  el.all["[data-tab]"] = ["story", "live", "teams"].map((t) => {
    const b = el.node(`tab-${t}`);
    b.dataset.tab = t;
    return b;
  });
}

function boot(opts = {}) {
  const chain = affinityChain();
  const h = H.mount(app, { answer: chain.answer, setup: tabs, address: T[3], ctx: { sleep: async () => {}, timeout: 60_000 }, ...opts });
  return { chain, h, live: () => h.el.all["[data-tab]"][1].fire("click") };
}

const target = (attrs) => ({ closest: (s) => (s.includes("[data-addr]") && attrs.addr ? { dataset: { addr: attrs.addr } } : s === "[data-set]" ? attrs.form || null : s === "[data-propose]" ? attrs.propose || null : null) });

test("on onyx the web opens first, read without a click, with a summary over it", async () => {
  const { chain, h } = boot();
  await h.flush();
  assert.ok(chain.reads > 0, "read on mount, not after a tab click");
  assert.match(h.$("[data-status]").innerHTML, /live · 6 people/);
  const s = h.$("[data-summary]").innerHTML;
  assert.match(s, /<strong>6<\/strong> people · <strong>5<\/strong> mutual ties · <strong>1<\/strong> matched · <strong>2<\/strong> clusters/);
  assert.match(s, new RegExp(`data-pick="${T[1]}"[^·]*data-pick="${T[2]}"[^·]*<b>85</b> 💞`), "the match among the strongest ties, marked");
  assert.ok(s.indexOf(`data-pick="${T[4]}"`) < s.indexOf(`data-pick="${T[1]}"`), "90 before 85");
  assert.match(h.$("[data-legend]").innerHTML, /cluster A · 3/);
  assert.ok(!/no cluster/.test(h.$("[data-legend]").innerHTML), "nobody is alone here: no swatch for it");
  await h.$("[data-summary]").fire("click", { target: { closest: (q) => (q.includes("[data-pick]") ? { dataset: { pick: T[2] } } : null) } });
  assert.match(h.$("[data-person]").innerHTML, /Cluster A · 3 people/);
});

test("summarize and clusterName", () => {
  const c = affinityChain();
  const people = new Map(T.slice(1).map((a) => [a, parsePage(c.page(a))]));
  const s = summarize(people, edgesOf(people), 2);
  assert.deepEqual({ ...s, strongest: s.strongest.map((e) => [e.a, e.b, e.w]) },
    { people: 6, ties: 5, matches: 1, oneSided: 1, clusters: 2, strongest: [[T[4], T[5], 90], [T[1], T[2], 85]].map(([a, b, w]) => (a < b ? [a, b, w] : [b, a, w])) });
  assert.deepEqual([0, 7, 8, -1].map(clusterName), ["A", "H", "", ""]);
});

test("the live web: people, mutual and one-sided edges drawn, the veto not", async () => {
  const { h, live } = boot();
  await live();
  await h.flush();
  const g = h.$("[data-graph]").innerHTML;
  for (const a of T.slice(1)) assert.ok(g.includes(`data-addr="${a}"`), `node ${a}`);
  assert.equal((g.match(/class="e e-match/g) || []).length, 1);
  assert.equal((g.match(/class="e e-one/g) || []).length, 1, "t6 to t2, dashed");
  assert.ok(!g.includes("-50"), "no veto line");
  assert.equal((g.match(/<line /g) || []).length, 6, "1 match, 4 mutual (the bridge included), 1 one-sided, no veto");
  assert.match(h.$("[data-status]").innerHTML, /live · 6 people/);
  assert.match(h.$("[data-teams]").innerHTML, /5 of 32 places taken/);
  assert.match(h.$("[data-teams]").innerHTML, /You are in/);
  assert.match(h.$("[data-events]").innerHTML, /e2e meetup/);
});

test("a rate-limited RPC leaves the last web on screen, marked stale, and retries later", async () => {
  const { chain, h, live } = boot();
  await live();
  await h.flush();
  chain.fail = Object.assign(new Error("onyx: rate limited"), { retryAt: H.clock.now + 5000 });
  H.clock.now += 61_000;
  h.refresh();
  await h.flush();
  assert.match(h.$("[data-status]").innerHTML, /stale · from 1 min ago · next try in 30s/);
  assert.ok(h.$("[data-graph]").innerHTML.includes(`data-addr="${T[1]}"`), "the web stays");
  assert.match(h.msg(), /public RPC is busy: showing the web from 1 min ago/);
  assert.ok(!/rate limited/.test(h.msg()), "no raw error text on screen");
  // Not before the next try is due, then a good read clears it.
  const reads = chain.reads;
  H.clock.now += 10_000;
  h.refresh();
  await h.flush();
  assert.equal(chain.reads, reads, "no read before the backoff ends");
  chain.fail = null;
  H.clock.now += 21_000;
  h.refresh();
  await h.flush();
  assert.match(h.$("[data-status]").innerHTML, /live · 6 people/);
});

test("Set affinity shows at once, settles on the visitor's own row only", async () => {
  const { chain, h, live } = boot();
  await live();
  await h.flush();
  await h.$("[data-graph]").fire("click", { target: target({ addr: T[5] }) });
  assert.match(h.$("[data-person]").innerHTML, /You have not rated them yet/);
  assert.match(h.$("[data-person]").innerHTML, /data-propose disabled/, "t3 and t5 share no mutual tie: Propose would fail");
  assert.match(h.$("[data-person]").innerHTML, /both of you rate the other above 0/);
  await h.$("[data-person]").fire("submit", { target: target({ form: { elements: { w: { value: "70" } } } }), preventDefault() {} });
  assert.deepEqual(h.calls.at(-1), { path: LIVE.gen1, func: "Set", args: ["", T[5], "70"] });
  assert.match(h.$("[data-status]").innerHTML, /1 pending/);
  assert.match(h.$("[data-graph]").innerHTML, /e-pending/);
  // A stranger's row toward t5 settles nothing.
  chain.set(T[6], T[5], 70);
  H.clock.now += 61_000;
  h.refresh();
  await h.flush();
  assert.match(h.$("[data-status]").innerHTML, /1 pending/);
  chain.set(T[3], T[5], 70);
  H.clock.now += 61_000;
  h.refresh();
  await h.flush();
  assert.ok(!h.$("[data-status]").innerHTML.includes("pending"));
  assert.equal(h.msg(), "confirmed on chain");
});

test("a tie past a page's first PAGE_ROWS rows is not taken for no tie", async () => {
  const { chain, h } = boot();
  // t3 gets eleven stronger mutual ties: t4 (20) falls off both of t3's tables.
  const extra = Array.from({ length: 11 }, (_, i) => `g1${"x".repeat(36)}${"acdefghjklm"[i]}q`);
  for (const x of extra) { chain.set(T[3], x, 90); chain.set(x, T[3], 90); }
  await h.flush();
  await h.$("[data-graph]").fire("click", { target: target({ addr: T[4] }) });
  const html = h.$("[data-person]").innerHTML;
  assert.ok(!/data-propose disabled/.test(html), "the realm would accept it: mutual 20");
  assert.ok(!/have not rated them/.test(html), "t3's rating of t4 is past the table, not absent");
  await h.$("[data-graph]").fire("click", { target: target({ addr: T[5] }) });
  assert.ok(!/data-propose disabled/.test(h.$("[data-person]").innerHTML), "t3's tables are full: t5 may be past them");
  chain.set(T[5], T[3], -10);
  H.clock.now += 61_000;
  h.refresh();
  await h.flush();
  await h.$("[data-graph]").fire("click", { target: target({ addr: T[5] }) });
  assert.match(h.$("[data-person]").innerHTML, /data-propose disabled/, "t5's own page shows the -10 toward t3");
});

test("a rejected wallet rolls back; Propose and Join go to their realms", async () => {
  const { h, live } = boot({ wallet: "adena" });
  await live();
  await h.flush();
  await h.$("[data-graph]").fire("click", { target: target({ addr: T[5] }) });
  await h.$("[data-person]").fire("click", { target: target({ propose: { disabled: true } }) });
  assert.equal(h.calls.length, 0, "a disabled Propose opens no wallet");
  await h.$("[data-graph]").fire("click", { target: target({ addr: T[4] }) });
  assert.match(h.$("[data-person]").innerHTML, /Mutual: <b>20<\/b>/);
  assert.ok(!/data-propose disabled/.test(h.$("[data-person]").innerHTML));
  const sent = h.$("[data-person]").fire("click", { target: target({ propose: {} }) });
  assert.deepEqual(h.calls.at(-1), { path: LIVE.gen1, func: "Propose", args: ["", T[4]] });
  assert.match(h.$("[data-status]").innerHTML, /1 pending/);
  await h.adena.reject(new Error("rejected by the user"));
  await sent;
  assert.ok(!h.$("[data-status]").innerHTML.includes("pending"));
  assert.equal(h.msg(), "rejected by the user");
  h.$("[data-teams]").fire("click", { target: { closest: (s) => (s === "[data-join]" ? {} : null) } });
  assert.deepEqual(h.calls.at(-1), { path: LIVE.teams, func: "Join", args: [] });
});

test("off onyx the story still works and nothing is read", async () => {
  const chain = affinityChain();
  const h = H.mount({ mount: (e, ctx) => app.mount(e, { ...ctx, net: "mainnet" }) }, { answer: chain.answer, setup: tabs });
  await h.el.all["[data-tab]"][1].fire("click");
  await h.flush();
  assert.equal(chain.reads, 0);
  assert.match(h.$("[data-note]").innerHTML, /onyx-1/);
  assert.equal(h.text("[data-step-title]"), STEPS[0].title);
  await h.$("[data-next]").fire("click");
  assert.equal(h.text("[data-step-title]"), STEPS[1].title);
});
