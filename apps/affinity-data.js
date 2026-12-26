// The affinity app's data side, kept free of the DOM so node can test it:
// where the live realms are, how their answers parse, how the web is crawled
// one address page at a time, how a read retries against a rate-limited RPC,
// and the small force simulation that lays the graph out.

// The live paths on onyx-1, published under the onyx agent's namespace
// (PR 432). Nothing of the affinity chain is on any other network yet.
export const NS = "g1jutn0scfag6kp4cty4z3j35nz4jln9lr926j6z";
export const LIVE = {
  net: "onyx",
  gen1: `gno.land/r/${NS}/affinity/gen1/v1`,
  gen2: `gno.land/r/${NS}/affinity/gen2/v1`,
  teams: `gno.land/r/${NS}/affinity/examples/teams/v2`,
  events: `gno.land/r/${NS}/affinity/examples/events/v0`,
};

// How many address pages one crawl reads at most: one RPC call each.
export const MAX_PEOPLE = 40;

// How many rows each table of an address page shows (page.Rows in
// p/moul/affinity/page): a table this long may have more behind it, so an
// address missing from it proves nothing.
export const PAGE_ROWS = 10;

const ADDR = /g1[02-9ac-hj-np-z]{38}/;
const ADDR_G = /g1[02-9ac-hj-np-z]{38}/g;

export const short = (a) => (a ? `${a.slice(0, 7)}…${a.slice(-4)}` : "");
export const isAddress = (s) => typeof s === "string" && new RegExp(`^${ADDR.source}$`).test(s);

// --------------------------------------------------------------- parsing

// cells splits one markdown table row into trimmed cells.
const cells = (line) => line.trim().replace(/^\|/, "").replace(/\|$/, "").split("|").map((c) => c.trim());
// addrIn is the address a cell names: the last full one it carries, since a
// link target is `/r/<namespace>/…:<address>` and a namespace is an address
// too on a chain where the publisher owns no name (onyx).
const addrIn = (cell) => { const all = cell.match(ADDR_G); return all ? all[all.length - 1] : ""; };
const num = (cell) => { const m = cell.match(/-?\d+/); return m ? Number(m[0]) : 0; };

// sections splits a page into its "## " sections: lowercase title -> lines.
function sections(md) {
  const out = { "": [] };
  let cur = "";
  for (const line of md.split("\n")) {
    const h = line.match(/^## (.+)$/);
    if (h) { cur = h[1].trim().toLowerCase(); out[cur] = []; continue; }
    out[cur].push(line);
  }
  return out;
}

// rows is a section's table body as cell arrays, header and rule skipped.
function rows(lines = []) {
  const t = lines.filter((l) => l.trim().startsWith("|"));
  return t.slice(2).map(cells);
}

// parsePage reads one address page, as generation 1 or 2 renders it with
// p/moul/affinity/page (gen2 adds a Profile section and a tags column):
// the cluster, the profile, mutual ties, suggestions, matches, what the
// person declared and what others declared about them.
export function parsePage(md) {
  const s = sections(md);
  const head = s[""].join("\n");
  const title = head.match(/^# Affinity of .*$/m);
  if (!title) throw new Error("not an affinity address page");
  const addr = (head.match(/^`(g1[0-9a-z]{38})`/m) || [])[1] || "";
  const cluster = addrIn((head.match(/cluster (.*)$/m) || [""])[0]) || addr;
  const profile = { interests: [], bio: "" };
  if (s.profile) {
    const text = s.profile.join("\n");
    const m = text.match(/^Interests: (.*)$/m);
    if (m) profile.interests = [...m[1].matchAll(/`([^`]+)`/g)].map((x) => x[1]);
    profile.bio = s.profile.filter((l) => l.startsWith(">")).map((l) => l.replace(/^>\s?/, "")).join(" ").trim();
  }
  const people = rows(s.people).map((c) => ({ addr: addrIn(c[0]), mutual: num(c[1]), cluster: addrIn(c[2] || "") })).filter((x) => x.addr);
  const suggest = rows(s["people they may like"]).map((c) => ({ addr: addrIn(c[0]), score: num(c[1]), via: num(c[2] || "") })).filter((x) => x.addr);
  const matches = rows(s.matches).map((c) => ({ addr: addrIn(c[0]), score: num(c[1]) })).filter((x) => x.addr);
  const declared = rows(s.declared).map((c) => ({
    addr: addrIn(c[0]), weight: num(c[1]), mutual: num(c[2]),
    tags: [...(c[3] || "").matchAll(/`([^`]+)`/g)].map((x) => x[1]),
  })).filter((x) => x.addr);
  const about = rows(s["declared about them"]).map((c) => ({ addr: addrIn(c[0]), weight: num(c[1]) })).filter((x) => x.addr);
  return { addr, cluster, profile, people, suggest, matches, declared, about };
}

// evalAddresses lifts every address out of a qeval answer such as
// `(slice[("g1…" .uverse.address),…] [].uverse.address)`.
export const evalAddresses = (raw) => [...String(raw).matchAll(/\("(g1[0-9a-z]{38})" \.uverse\.address\)/g)].map((m) => m[1]);

// parseTeams reads the qeval answer of the teams realm's Teams(): one
// struct per team, its members then its cohesion and matched count.
export function parseTeams(raw) {
  const out = [];
  for (const chunk of String(raw).split("(struct{").slice(1)) {
    const members = [...chunk.matchAll(/\("(g1[0-9a-z]{38})" \.uverse\.address\)/g)].map((m) => m[1]);
    const ints = [...chunk.matchAll(/\((-?\d+) int\)/g)].map((m) => Number(m[1]));
    out.push({ members, cohesion: ints[0] ?? 0, matched: ints[1] ?? 0 });
  }
  return out;
}

// parseEvents reads the events realm's home table: id, title, attendees,
// organizer (shortened there, so only the id and the count are kept whole).
export function parseEvents(md) {
  return String(md).split("\n").filter((l) => /^\| \[/.test(l)).map((l) => {
    const c = cells(l);
    const id = (c[0].match(/^\[([^\]]+)\]/) || [])[1] || "";
    return { id, title: c[1] || "", attendees: num(c[2] || ""), organizer: (c[3] || "").replace(/`/g, "") };
  }).filter((e) => e.id);
}

// parseIntros reads Intros(id, a): each intro's address and score.
export function parseIntros(raw) {
  return String(raw).split("(struct{").slice(1).map((chunk) => ({
    addr: (chunk.match(/"(g1[0-9a-z]{38})"/) || [])[1] || "",
    score: Number((chunk.match(/\((-?\d+) int\)/) || [, 0])[1]),
  })).filter((x) => x.addr);
}

// --------------------------------------------------------------- reading

const sleepReal = (ms) => new Promise((r) => setTimeout(r, ms));

// TimeoutError is a read the RPC never answered. The public onyx RPC leaves
// some requests hanging, and the client's fetch has no deadline of its own.
export class TimeoutError extends Error {}

// withTimeout rejects with a TimeoutError when p has not settled in ms. The
// request itself runs on; its late answer is ignored.
export function withTimeout(p, ms, timer = setTimeout, clear = clearTimeout) {
  let id;
  const t = new Promise((_, reject) => { id = timer(() => reject(new TimeoutError(`no answer in ${Math.round(ms / 1000)}s`)), ms); });
  return Promise.race([p, t]).finally(() => clear(id));
}

// retry runs fn until it answers, at most `tries` times. A rate limit waits
// until the RPC said it accepts calls again (capped), anything else waits
// base * 2^attempt. onRetry hears about every wait, so the page can say
// "retrying in 8s" instead of looking broken.
export async function retry(fn, { tries = 4, base = 1500, cap = 60_000, sleep = sleepReal, onRetry = () => {}, now = () => Date.now() } = {}) {
  let last;
  for (let attempt = 0; attempt < tries; attempt++) {
    try {
      return await fn();
    } catch (e) {
      last = e;
      if (attempt === tries - 1) break;
      const wait = Math.min(cap, e?.retryAt ? Math.max(1000, e.retryAt - now()) : base * 2 ** attempt);
      onRetry({ attempt: attempt + 1, tries, wait, error: e });
      await sleep(wait);
    }
  }
  throw last;
}

// crawl reads the web one address page at a time, breadth first from the
// seeds, following mutual ties, declarations either way and matches, never
// a veto, until max pages. page(addr) returns a page's markdown. A page that
// fails keeps what `previous` knew about that person, and the snapshot says
// it is partial.
export async function crawl({ page, seeds, max = MAX_PEOPLE, previous = null, concurrency = 1 }) {
  const queue = [...new Set(seeds.filter(isAddress))];
  const seen = new Set(queue);
  const people = new Map();
  const errors = [];
  const visit = async (addr) => {
    let p;
    try {
      p = parsePage(await page(addr));
      if (!p.addr) p.addr = addr;
    } catch (e) {
      errors.push({ addr, error: e });
      p = previous?.people.get(addr);
      if (!p) return;
    }
    people.set(addr, p);
    const next = [
      ...p.people.map((x) => x.addr), ...p.matches.map((x) => x.addr),
      ...p.declared.filter((x) => x.weight > 0).map((x) => x.addr),
      ...p.about.filter((x) => x.weight > 0).map((x) => x.addr),
    ];
    for (const n of next) {
      if (!seen.has(n) && seen.size < max) { seen.add(n); queue.push(n); }
    }
  };
  while (queue.length) {
    await Promise.all(queue.splice(0, concurrency).map(visit));
  }
  return { people, edges: edgesOf(people), errors, partial: errors.length > 0, at: Date.now() };
}

const pairKey = (a, b) => (a < b ? `${a}|${b}` : `${b}|${a}`);

// edgesOf derives what the graph draws from the pages read: a mutual edge
// per pair with a positive mutual (a match when either lists the other), a
// one-sided edge for a positive weight the other side does not return. A
// negative weight, a veto, draws nothing at all.
export function edgesOf(people) {
  const mutual = new Map(), one = new Map();
  for (const [a, p] of people) {
    for (const d of p.declared) {
      if (!people.has(d.addr) || d.weight <= 0) continue;
      if (d.mutual > 0) {
        const k = pairKey(a, d.addr);
        if (!mutual.has(k)) mutual.set(k, { a: a < d.addr ? a : d.addr, b: a < d.addr ? d.addr : a, w: d.mutual, kind: "mutual" });
      } else one.set(`${a}>${d.addr}`, { a, b: d.addr, w: d.weight, kind: "one" });
    }
    for (const x of p.about) {
      // Someone declared about a: drawn from their own page when it was read;
      // from a's page otherwise, so a capped crawl still shows the arrow.
      if (!people.has(x.addr) || x.weight <= 0 || people.get(x.addr).declared.length) continue;
      if (!mutual.has(pairKey(a, x.addr))) one.set(`${x.addr}>${a}`, { a: x.addr, b: a, w: x.weight, kind: "one" });
    }
  }
  for (const [a, p] of people) {
    for (const m of p.matches) {
      const e = mutual.get(pairKey(a, m.addr));
      if (e) e.kind = "match";
    }
  }
  for (const k of [...one.keys()]) {
    const e = one.get(k);
    if (mutual.has(pairKey(e.a, e.b))) one.delete(k);
  }
  return [...mutual.values(), ...one.values()];
}

// clusterSlots gives each cluster of two or more people a fixed palette slot
// (0..7) in label order, so a colour follows the cluster across refreshes;
// people alone, and clusters past the eighth, get -1 (neutral).
export function clusterSlots(people) {
  const size = new Map();
  for (const p of people.values()) size.set(p.cluster, (size.get(p.cluster) || 0) + 1);
  const labels = [...size.keys()].filter((l) => size.get(l) > 1).sort();
  const slot = new Map(labels.map((l, i) => [l, i < 8 ? i : -1]));
  return { slot: (label) => (slot.has(label) ? slot.get(label) : -1), size, labels };
}

// clusterName is what a person reads for a palette slot: "A" to "H", so a
// cluster is not named after an address nobody can say out loud.
export const clusterName = (slot) => (slot >= 0 && slot < 8 ? "ABCDEFGH"[slot] : "");

// summarize is the line over the web: how many people, ties and matches the
// crawl read, how many clusters, and the strongest mutual ties first.
export function summarize(people, edges, top = 3) {
  const mutual = edges.filter((e) => e.kind === "mutual" || e.kind === "match");
  return {
    people: people.size,
    ties: mutual.length,
    matches: mutual.filter((e) => e.kind === "match").length,
    oneSided: edges.filter((e) => e.kind === "one").length,
    clusters: clusterSlots(people).labels.length,
    strongest: [...mutual].sort((x, y) => y.w - x.w || (x.a + x.b < y.a + y.b ? -1 : 1)).slice(0, top),
  };
}

// --------------------------------------------------------------- layout

// hash01 is a stable number in [0, 1) for a string, so a person starts at
// the same place on every load.
function hash01(s) {
  let h = 2166136261;
  for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 16777619); }
  return (h >>> 0) / 4294967296;
}

// layout runs a small force simulation: every pair repels, edges pull
// (stronger ties shorter), people of a cluster pull a little together, and
// a weak gravity keeps the web centred. prev seeds positions, so a refresh
// moves little. Deterministic: same input, same output.
export function layout(ids, edges, { width = 1000, height = 600, iterations = 300, prev = new Map(), cluster = () => "", margin = 60 } = {}) {
  const pos = new Map();
  ids.forEach((id) => {
    const p = prev.get(id);
    if (p) pos.set(id, { x: p.x, y: p.y, vx: 0, vy: 0 });
    else {
      const a = hash01(id) * Math.PI * 2, r = 0.25 + 0.2 * hash01(id + "r");
      pos.set(id, { x: width / 2 + Math.cos(a) * r * width, y: height / 2 + Math.sin(a) * r * height, vx: 0, vy: 0 });
    }
  });
  const list = ids.map((id) => pos.get(id));
  const n = list.length;
  if (!n) return pos;
  const k = Math.sqrt((width * height) / Math.max(n, 1)) * 0.75;
  for (let it = 0; it < iterations; it++) {
    const t = 1 - it / iterations;
    for (let i = 0; i < n; i++) {
      for (let j = i + 1; j < n; j++) {
        const a = list[i], b = list[j];
        let dx = a.x - b.x, dy = a.y - b.y;
        let d2 = dx * dx + dy * dy;
        if (d2 < 0.01) { dx = 0.1 * (i - j); dy = 0.1; d2 = dx * dx + dy * dy; }
        const d = Math.sqrt(d2);
        let f = (k * k) / d2;
        if (cluster(ids[i]) && cluster(ids[i]) === cluster(ids[j])) f -= 0.002 * d;
        a.vx += (dx / d) * f; a.vy += (dy / d) * f;
        b.vx -= (dx / d) * f; b.vy -= (dy / d) * f;
      }
    }
    for (const e of edges) {
      const a = pos.get(e.a), b = pos.get(e.b);
      if (!a || !b) continue;
      const dx = a.x - b.x, dy = a.y - b.y;
      const d = Math.sqrt(dx * dx + dy * dy) || 0.1;
      const rest = e.kind === "one" ? k * 1.3 : k * (1.1 - Math.min(e.w, 100) / 200);
      const f = ((d - rest) / d) * (e.kind === "one" ? 0.02 : 0.06);
      a.vx -= dx * f; a.vy -= dy * f;
      b.vx += dx * f; b.vy += dy * f;
    }
    for (const p of list) {
      p.vx += (width / 2 - p.x) * 0.01;
      p.vy += (height / 2 - p.y) * 0.01;
      const v = Math.sqrt(p.vx * p.vx + p.vy * p.vy) || 1;
      const lim = Math.min(v, 30 * t + 1);
      p.x += (p.vx / v) * lim;
      p.y += (p.vy / v) * lim;
      p.vx *= 0.5; p.vy *= 0.5;
    }
  }
  // Fit into the frame with a margin. Each axis scales on its own, at most
  // 2.5 times and never more than twice the other: a force layout's axes mean
  // nothing, and a small web left at its own aspect used a third of the frame.
  const m = margin;
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  for (const p of list) { x0 = Math.min(x0, p.x); y0 = Math.min(y0, p.y); x1 = Math.max(x1, p.x); y1 = Math.max(y1, p.y); }
  let sx = Math.min((width - 2 * m) / Math.max(x1 - x0, 1), 2.5);
  let sy = Math.min((height - 2 * m) / Math.max(y1 - y0, 1), 2.5);
  sx = Math.min(sx, 2 * sy); sy = Math.min(sy, 2 * sx);
  const cx = (x0 + x1) / 2, cy = (y0 + y1) / 2;
  for (const p of list) {
    p.x = width / 2 + (p.x - cx) * sx;
    p.y = height / 2 + (p.y - cy) * sy;
    delete p.vx; delete p.vy;
  }
  return pos;
}
