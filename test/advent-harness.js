// Boots the real advent page (web/advent/app.js) under node, with a stub DOM,
// a stub localStorage, fake timers and a scripted Onyx RPC, then reports how
// many RPC calls it made and what the page says. One scenario per process,
// because app.js is a module with top-level effects:
//
//   node web/test/advent-harness.js <scenario> [--before] [--storage file.json]
//     [--season live|closed|late] [--door N] [--net moul-dev|local]
//
// --before runs the page as committed at HEAD, for the before/after counts.
// --season sets app.js's SEASON in a copy of the page, whatever is committed:
// live (the default) is the running season, closed the finished one taking no
// guesses, late the finished one still taking them. --door N opens door N.

import { execFileSync } from "node:child_process";
import { mkdirSync, writeFileSync, readFileSync, readdirSync, existsSync, rmSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, "..", "..");
const args = process.argv.slice(2);
const scenario = args[0] || "healthy";
const before = args.includes("--before");
const storageFile = args.includes("--storage") ? args[args.indexOf("--storage") + 1] : "";
const season = args.includes("--season") ? args[args.indexOf("--season") + 1] : "live";
const door = args.includes("--door") ? Number(args[args.indexOf("--door") + 1]) : 0;

export const PLAYER = "g1manfred47kzduec920z88wfr64ylksmdcedlf5";
const SOLVERS = ["g1amy0000000000000000000000000000000000", "g1ben0000000000000000000000000000000000", PLAYER];

// --- clock and timers -------------------------------------------------------
let now = Date.UTC(2026, 11, 4, 14, 0, 0);
Date.now = () => now;
const RealDate = Date;
globalThis.Date = class extends RealDate {
  constructor(...a) { super(...(a.length ? a : [now])); }
  static now() { return now; }
};
let timers = [];
let timerId = 0;
globalThis.setTimeout = (fn, ms = 0) => { timers.push({ id: ++timerId, at: now + ms, fn }); return timerId; };
globalThis.clearTimeout = (id) => { timers = timers.filter((t) => t.id !== id); };
globalThis.setInterval = (fn, ms) => {
  const id = ++timerId;
  const arm = (at) => timers.push({ id, at, fn: () => { arm(now + ms); fn(); } });
  arm(now + ms);
  return id;
};
globalThis.clearInterval = globalThis.clearTimeout;
const settle = () => new Promise((r) => setImmediate(r));
async function flush() { for (let i = 0; i < 50; i++) await settle(); }
async function advance(ms) {
  const end = now + ms;
  for (;;) {
    timers.sort((a, b) => a.at - b.at);
    const t = timers[0];
    if (!t || t.at > end) break;
    timers.shift();
    now = Math.max(now, t.at);
    t.fn();
    await flush();
  }
  now = end;
  await flush();
}

// --- DOM --------------------------------------------------------------------
const byId = new Map();
// What index.html hides before any script runs starts hidden here too.
const hiddenInHTML = new Set([...readFileSync(join(root, "web", "advent", "index.html"), "utf8")
  .matchAll(/<\w+\s[^>]*\bid="([^"]+)"[^>]*\shidden[\s>]/g)].map((m) => m[1]));
function el(tag = "div") {
  const e = {
    tagName: tag.toUpperCase(), nodeName: tag.toUpperCase(), children: [], dataset: {}, attrs: {}, listeners: {},
    _text: "", className: "", hidden: false, disabled: false, value: "", open: false, style: {}, href: "",
    get textContent() { return this._text || this.children.map((c) => (typeof c === "string" ? c : c.textContent)).join(""); },
    set textContent(v) { this._text = String(v); this.children = []; },
    get childElementCount() { return this.children.length; },
    get lastChild() { return this.children.at(-1); },
    classList: { add() {}, remove() {}, toggle() {}, contains: () => false },
    addEventListener(ev, fn) { (this.listeners[ev] ||= []).push(fn); },
    setAttribute(k, v) { this.attrs[k] = String(v); },
    getAttribute(k) { return this.attrs[k]; },
    removeAttribute(k) { delete this.attrs[k]; },
    append(...kids) { for (const k of kids) this.children.push(...(k?.fragment ? k.children : [k])); },
    replaceChildren(...kids) { this._text = ""; this.children = []; this.append(...kids); },
    querySelector() { return null; },
    querySelectorAll() { return []; },
    closest() { return null; },
    focus() {}, showModal() { this.open = true; }, close() { this.open = false; },
  };
  return e;
}
const storage = new Map(storageFile && existsSync(storageFile) ? Object.entries(JSON.parse(readFileSync(storageFile, "utf8"))) : []);
globalThis.localStorage = {
  getItem: (k) => (storage.has(k) ? storage.get(k) : null),
  setItem: (k, v) => storage.set(k, String(v)),
  removeItem: (k) => storage.delete(k),
};
if (!storage.has("id.mode")) { storage.set("id.mode", "manual"); storage.set("id.addr", PLAYER); }
const docListeners = {};
globalThis.document = {
  hidden: false, activeElement: null,
  getElementById: (id) => byId.get(id) || byId.set(id, Object.assign(el(), { hidden: hiddenInHTML.has(id) })).get(id),
  createElement: (tag) => el(tag),
  createDocumentFragment: () => Object.assign(el(), { fragment: true }),
  createTextNode: (s) => s,
  querySelectorAll: () => [],
  addEventListener(ev, fn) { (docListeners[ev] ||= []).push(fn); },
};
const netArg = args.includes("--net") ? args[args.indexOf("--net") + 1] : "";
globalThis.location = { search: netArg ? `?net=${netArg}` : "", hash: door ? `#door-${door}` : "", href: "https://moul.github.io/gno-contracts/advent/" };
globalThis.history = { replaceState() {} };
globalThis.window = globalThis;
globalThis.addEventListener = () => {};

// --- chain ------------------------------------------------------------------
const b64 = (s) => Buffer.from(s).toString("base64");
const KEY = "0".repeat(588);
const doors = [
  { day: 1, attempts: [[SOLVERS[0], 3], [SOLVERS[1], 3], [SOLVERS[2], 2], [SOLVERS[2], 3]] },
  { day: 2, attempts: [[SOLVERS[1], 3], [SOLVERS[0], 3], [SOLVERS[2], 3]] },
  { day: 3, attempts: [[SOLVERS[0], 3], [SOLVERS[2], 1]] },
  { day: 4, attempts: [[SOLVERS[1], 2]] },
];
// "crowded": twelve players solve doors 1 to 3 after everyone else, ranking
// PLAYER (two solves) 15th of 15, below the board's top ten.
if (scenario === "crowded") {
  for (let i = 0; i < 12; i++) {
    const solver = `g1crowd${String(i).padStart(2, "0")}`.padEnd(40, "0");
    for (const d of doors.slice(0, 3)) d.attempts.push([solver, 3]);
  }
}
const calendarRows = () => doors.map(({ day, attempts }) => {
  const reviewed = attempts.filter(([, s]) => s !== 1).length;
  const solves = attempts.filter(([, s]) => s === 3).length;
  return [day, attempts.length, reviewed, solves, 0, KEY, b64(`Door ${day}`), b64(`Clue ${day}`)].join("\t");
}).join("\n") + "\n";
const leaderRows = () => {
  const n = new Map();
  for (const d of doors) for (const [a, s] of d.attempts) if (s === 3) n.set(a, (n.get(a) || 0) + 1);
  return [...n].sort((a, b) => b[1] - a[1]).map(([a, c]) => `${a}\t${c}`).join("\n") + "\n";
};
const progressOf = (player) => Array.from({ length: 24 }, (_, i) => {
  const d = doors.find((x) => x.day === i + 1);
  const mine = d?.attempts.filter(([a]) => a === player) || [];
  return mine.length ? mine.at(-1)[1] : 0;
}).join("");
const attemptRows = (day, start) => {
  const d = doors.find((x) => x.day === day);
  return d.attempts.slice(start - 1, start - 1 + 32)
    .map(([a, s], i) => [start + i, a, `c${day}-${start + i}`, "salt", s, ""].join("\t")).join("\n") + "\n";
};
function evalCall(expr) {
  let m;
  if (expr === "Calendar()") return calendarRows();
  if (expr === "Leaders()") return leaderRows();
  if ((m = expr.match(/^Progress\("(\w+)"\)$/))) return progressOf(m[1]);
  if ((m = expr.match(/^Attempts\((\d+),(\d+)\)$/))) return attemptRows(Number(m[1]), Number(m[2]));
  throw new Error(`unexpected expression ${expr}`);
}
// Evaluates one realm expression: a call, or calls joined by string literals.
function evalExpr(expr) {
  return expr.split("+").map((part) => (part.startsWith('"') ? JSON.parse(part) : evalCall(part))).join("");
}

// Two RPCs, so the fallback has somewhere to go. Each scenario says how each
// one behaves: "ok", "429" (Onyx's lockout, extended by every call during it)
// or "down" (fetch rejects, as a browser reports a DNS, TLS or CORS failure).
export const RPC_A = "https://rpc-a.onyx.test:443";
export const RPC_B = "https://rpc-b.onyx.test:443";
const modes = {
  healthy: ["ok", "ok"],
  ratelimited: ["429", "429"],
  "cached-ratelimited": ["429", "429"],
  fallback: ["429", "ok"],
  "fallback-down": ["down", "ok"],
  down: ["down", "down"],
  "cached-down": ["down", "down"],
}[scenario] || ["ok", "ok"];
const rpcMode = new Map([[RPC_A, modes[0]], [RPC_B, modes[1]], ["https://rpc.onyx.testnets.gno.land:443", modes[0]]]);
const calls = { rpc: 0, indexer: 0, refused: 0, exprs: [], byRPC: {} };
const limitedUntil = () => now + 600_000;
const lockEnd = new Map();
globalThis.fetch = async (url, req) => {
  if (String(url).includes("indexer")) {
    calls.indexer++;
    const txs = [];
    let h = 1;
    for (const d of doors) d.attempts.forEach(([a], i) => txs.push({ block_height: h++, index: 0, success: true,
      messages: [{ value: { func: "Submit", caller: a, pkg_path: JSON.parse(req.body).variables.where.messages.value.MsgCall.pkg_path.eq, args: [String(d.day), `c${d.day}-${i + 1}`, "salt"] } }] }));
    return new Response(JSON.stringify({ data: { getTransactions: txs } }));
  }
  calls.rpc++;
  calls.byRPC[url] = (calls.byRPC[url] || 0) + 1;
  const { params } = JSON.parse(req.body);
  if (rpcMode.get(url) === "down") throw new TypeError("Failed to fetch");
  if (rpcMode.get(url) === "429") {
    if (!lockEnd.has(url)) lockEnd.set(url, limitedUntil());
    if (now < lockEnd.get(url)) {
      calls.refused++;
      // Every refused call while locked out extends the lockout, as Onyx does.
      lockEnd.set(url, limitedUntil());
      return new Response(JSON.stringify({ error: { code: -32000, message: "Per-IP rate limit exceeded; retry after 600 seconds." } }),
        { status: 429, headers: { "retry-after": "600" } });
    }
  }
  const raw = Buffer.from(params.data, "base64").toString();
  const expr = raw.slice(raw.indexOf(".", raw.lastIndexOf("/")) + 1);
  calls.exprs.push(expr);
  const out = `(${JSON.stringify(evalExpr(expr))} string)`;
  return new Response(JSON.stringify({ result: { response: { ResponseBase: { Error: null, Data: b64(out), Log: "" } } } }));
};

// --- page -------------------------------------------------------------------
const seasons = {
  live: "{ year: 2026, over: false, closed: false }",
  closed: "{ year: 2026, over: true, closed: true }",
  late: "{ year: 2026, over: true, closed: false }",
};
function webRoot() {
  if (!before) {
    if (!seasons[season]) throw new Error(`unknown season ${season}`);
    const out = join(root, ".cache", `advent-season-${process.pid}`, "web");
    process.on("exit", () => rmSync(dirname(out), { recursive: true, force: true }));
    for (const dir of ["advent", "lib"]) {
      mkdirSync(join(out, dir), { recursive: true });
      for (const f of readdirSync(join(root, "web", dir)).filter((f) => f.endsWith(".js"))) {
        let src = readFileSync(join(root, "web", dir, f), "utf8");
        if (dir === "advent" && f === "app.js") {
          const set = src.replace(/^const SEASON = \{[^}]*\};$/m, `const SEASON = ${seasons[season]};`);
          if (set === src && !src.includes(`const SEASON = ${seasons[season]};`)) throw new Error("app.js has no SEASON line to set");
          src = set;
        }
        writeFileSync(join(out, dir, f), src);
      }
    }
    return out;
  }
  const out = join(root, ".cache", "advent-before", "web");
  for (const dir of ["advent", "lib"]) {
    mkdirSync(join(out, dir), { recursive: true });
    const files = execFileSync("git", ["-C", root, "ls-tree", "--name-only", "HEAD", `web/${dir}/`], { encoding: "utf8" }).trim().split("\n");
    for (const f of files.filter((f) => f.endsWith(".js"))) {
      writeFileSync(join(out, dir, f.split("/").at(-1)), execFileSync("git", ["-C", root, "show", `HEAD:${f}`]));
    }
  }
  return out;
}

const text = (id) => document.getElementById(id).textContent;
const doorStats = () => document.getElementById("doors").children.map((b) => b.children.find((c) => c.className === "door-stat")?.textContent);
const find = (e, pred) => (typeof e === "string" ? null : pred(e) ? e : e.children.map((c) => find(c, pred)).find(Boolean) || null);
const leaderRowsOf = () => document.getElementById("leaders").children.map((row) => {
  const link = find(row, (e) => e.tagName === "A");
  return { className: row.className, text: row.textContent, href: link?.href || "", target: link?.target || "", rel: link?.rel || "", title: link?.title || "", linkClass: link?.className || "" };
});
const snapshot = (label) => ({
  leaderRows: leaderRowsOf(),
  label, rpc: calls.rpc, refused: calls.refused, indexer: calls.indexer,
  a: calls.byRPC[RPC_A] || 0, b: calls.byRPC[RPC_B] || 0, stored: storage.get("gno:rpc:onyx") || "",
  chainStatus: text("chain-status"), open: text("open-count"), solves: text("solve-count"),
  progress: text("player-progress"), leaderStatus: text("leader-status"),
  doors: doorStats().slice(0, 6), leaders: document.getElementById("leaders").children.length,
  realmLink: document.getElementById("realm-link").href,
  seasonOne: document.getElementById("season-one-link").hidden ? "" : document.getElementById("season-one-link").href,
  attempts: text("attempt-count"), recap: text("season-recap"), intro: text("hero-intro"), calendarNote: text("calendar-note"),
  oracle: document.getElementById("oracle-note").hidden ? "" : text("oracle-note"),
  faucet: !document.getElementById("faucet").hidden, lateNote: !document.getElementById("late-note").hidden,
  dialog: document.getElementById("door-dialog").open, form: !document.getElementById("guess-form").hidden,
  guessStatus: text("guess-status"), clue: text("riddle-clue"), timers: timers.length,
});

const report = { scenario, before, steps: [] };
if (!before) {
  // The page's own list names real hosts; the test points it at two fakes.
  const { NETWORKS } = await import(pathToFileURL(join(webRoot(), "lib", "gno.js")).href);
  Object.defineProperty(NETWORKS.onyx, "rpcs", { get: () => [RPC_A, RPC_B], set() {}, configurable: true });
}
await import(pathToFileURL(join(webRoot(), "advent", "app.js")).href);
await flush();
report.steps.push(snapshot("load"));
const loadCalls = calls.rpc;
if (args.includes("--only-load")) {
  if (args.includes("--save")) writeFileSync(args[args.indexOf("--save") + 1], JSON.stringify(Object.fromEntries(storage)));
  console.log(JSON.stringify({ ...report, loadCalls }));
  process.exit(0);
}
await advance(60_000);
report.steps.push(snapshot("+60s"));
await advance(9 * 60_000);
report.steps.push(snapshot("+10min"));
if (scenario === "ratelimited" || scenario === "cached-ratelimited") {
  // The lockout lifts once the client has kept quiet for its full duration.
  await advance(10 * 60_000);
  report.steps.push(snapshot("+20min"));
}
report.loadCalls = loadCalls;
report.exprs = calls.exprs.slice(0, 12);
if (args.includes("--save")) writeFileSync(args[args.indexOf("--save") + 1], JSON.stringify(Object.fromEntries(storage)));
console.log(JSON.stringify(report, null, 1));
process.exit(0);
