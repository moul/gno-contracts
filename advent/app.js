import { Client, NETWORKS, NetworkError, QueryError, RateLimitError, endpointName, parseEval } from "../lib/gno.js";
import { readFence } from "../lib/md.js";
import * as identity from "../lib/identity.js";
import * as wallet from "../lib/wallet.js";
import { sealGuess } from "./seal.js";
import { setupDataGeeks } from "./data-geeks.js";
import { firstSolveScores, rankBoard } from "./first-solves.js";
import final from "./final-2026.js";

// The season, on Onyx. `over` shows the end-of-season page and the frozen Nice
// List from final-2026.js. `closed` alone decides whether the page still takes
// guesses: set it to false to welcome late ones, nothing else to change.
const SEASON = { year: 2026, over: true, closed: true };

const canonical = "gno.land/r/moul/advent/v1";
// Public Onyx RPCs, tried in this order until one answers. Each was checked
// to answer `status` with network onyx-1 and `access-control-allow-origin: *`
// for an Origin of moul.github.io: one without CORS is useless to a page.
const ONYX_RPCS = [
  "https://rpc.onyx.testnets.gno.land:443", // gno core, the chain's own public RPC
  "https://onyx.rpc.onbloc.xyz:443", // Onbloc (Adena, Gnoscan), node onbloc-onyx-rpc-use1-0
];
// v3 holds the game on Onyx: the v1 key went out of reach with doors 1 to 5
// open, and v3 carried those doors and their verdicts over. v1 stays readable
// as the first season, and its seals keep v1 as their origin, so first-solve
// bonuses still date them from v1's transactions.
const onyxRealm = "gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/advent/v3";
const onyxSeasonOne = "gno.land/r/g1f4k94fjje9tpeekkrnyv2qc7stwxdqp9vcfjg8/advent/v1";
NETWORKS.onyx.contentType = "text/plain";
// Every Onyx RPC verified to answer `status` with network onyx-1 and
// `access-control-allow-origin: *`, in order of preference.
NETWORKS.onyx.rpcs = ONYX_RPCS;
NETWORKS["moul-dev"] = {
  chainId: "moulstaging-1",
  contentType: "text/plain",
  rpc: "https://rpc.gno-staging.moul.p2p.team",
  web: "https://gno-staging.moul.p2p.team",
};

const requested = new URLSearchParams(location.search).get("net");
const net = ["moul-dev", "local"].includes(requested) ? requested : "onyx";
const cfg = NETWORKS[net];
const realm = net === "onyx" ? onyxRealm : canonical;
const realmURL = cfg.web + realm.slice("gno.land".length);
const indexer = net === "onyx" ? "https://indexer.onyx.testnets.gno.land/graphql/query" : "";
const client = new Client(net);
// GnoDev networks keep playing as before; only Onyx had the season.
const ended = net === "onyx" && SEASON.over;
const closed = ended && SEASON.closed;

const $ = (id) => document.getElementById(id);
const dialog = $("door-dialog");
const form = $("guess-form");
const read = async (expr) => parseEval(await client.eval(realm, expr));
const prettyDay = (day) => String(day).padStart(2, "0");
const reviewTime = new Intl.DateTimeFormat("en", { dateStyle: "medium", timeStyle: "short", timeZone: "Europe/Paris", hourCycle: "h23" });
const solves = (count) => `${count} solve${count === 1 ? "" : "s"}`;
const attempts = (count) => `${count} attempt${count === 1 ? "" : "s"}`;
const count = (n) => n.toLocaleString("en");
const short = (value) => `${value.slice(0, 9)}…${value.slice(-4)}`;
const decode = (value) => new TextDecoder().decode(Uint8Array.from(atob(value), (char) => char.charCodeAt(0)));
const rows = (raw) => raw.trimEnd().split("\n").filter(Boolean).map((line) => line.split("\t"));
const clockTime = new Intl.DateTimeFormat("en", { hour: "2-digit", minute: "2-digit", hourCycle: "h23" });
const hhmm = (ms) => clockTime.format(ms);
const rpcName = { onyx: "Onyx RPC", "moul-dev": "The GnoDev RPC", local: "The local RPC" }[net];

// Public RPCs rate-limit per IP (Onyx: 600 s lockout, extended by every call
// made during it). Poll slowly, never while locked out, and back off on errors.
// A browser cannot read a 429 that lacks CORS headers: it surfaces as a network
// error, so the error backoff tops out just past that 600 s lockout.
const POLL_MS = 60_000;
const MAX_BACKOFF_MS = 11 * 60_000;
const BONUS_RETRY_MS = 10 * 60_000;

// The last good answers, so a reload during an outage still shows the calendar.
const cacheKey = (what) => `advent:${net}:${realm}:${what}`;
function loadCache(what) {
  try { return JSON.parse(localStorage.getItem(cacheKey(what))) || null; } catch { return null; }
}
function saveCache(what, value) {
  try { localStorage.setItem(cacheKey(what), JSON.stringify({ at: Date.now(), value })); } catch { /* storage full or denied */ }
}

let calendar = new Map();
let calendarAt = 0;
let calendarFresh = false;
let leadersAt = 0;
let failures = 0;
let nextRefreshAt = 0;
let refreshTimer = 0;
let progress = "";
let walletAddress = identity.get()?.address || "";
let progressFailed = false;
let calendarReady = false;
let doorFilter = "all";
let selected = 0;
let loading = true;
let sending = false;
let activityKey = "";
let activityRequest = 0;
let activitySnapshot = "";
let gridKey = "";
let displayedClue = "";
let refreshId = 0;
let manualStatus = "";
let bonusBoard;
let outage = null; // { error, countdown } while the last read failed
let outageTimer = 0;

$("realm-link").href = realmURL;
if (net === "onyx") {
  const explorer = $("gnoscope-link");
  explorer.href = `https://gnoscope.com/realm${realm.slice("gno.land".length)}?network=${net}`;
  explorer.hidden = false;
  const season = $("season-one-link");
  season.href = cfg.web + onyxSeasonOne.slice("gno.land".length);
  season.hidden = false;
}
const dataGeeks = net === "moul-dev" ? setupDataGeeks(() => calendarReady ? calendar : null, read) : null;
if (net !== "onyx") {
  for (const mark of document.querySelectorAll(".wordmark")) mark.href = "?net=" + net;
}
$("network").textContent = { onyx: "Onyx testnet", "moul-dev": "Moul’s GnoDev · beta", local: "Local GnoDev" }[net];
$("faucet").href = net === "local" ? "https://onyx.testnets.gno.land/faucet" : cfg.web + "/faucet";
$("faucet").textContent = net === "moul-dev" ? "Dev faucet" : "Onyx faucet";
$("guess-faucet").href = $("faucet").href;
if (indexer) $("leader-rule").textContent = "One point per solve, plus one bonus point for the earliest confirmed correct seal on each door.";
if (ended) drawSeason();

// The season's final figures, all from the frozen file: the page needs no RPC
// and no indexer to say how it ended.
function seasonFigures() {
  const sum = (key) => final.doors.reduce((total, door) => total + door[key], 0);
  const perSolve = (door) => door.attempts / door.solves;
  const stubborn = final.doors.filter((door) => door.solves).reduce((worst, door) =>
    !worst || perSolve(door) > perSolve(worst) || (perSolve(door) === perSolve(worst) && door.attempts > worst.attempts) ? door : worst, null);
  return { doors: final.doors.length, players: final.players.length, attempts: sum("attempts"), solves: sum("solves"), stubborn };
}

function drawSeason() {
  const { doors, players, attempts: tries, solves: solved, stubborn } = seasonFigures();
  const year = SEASON.year;
  $("hero-eyebrow").textContent = `SEASON ${year} · COMPLETE`;
  const cracked = final.doors.every((door) => door.solves) ? " Twenty-four riddles, every one of them cracked." : "";
  $("hero-intro").textContent = `The ${year} season is complete.${cracked} Thank you for playing, and for all the guesses in the snow.`;
  const recap = $("season-recap");
  recap.textContent = `${doors} doors, ${count(players)} players, ${count(tries)} attempts, ${count(solved)} solves.` +
    (stubborn ? ` The most stubborn door: ${prettyDay(stubborn.day)}, “${stubborn.title}”, ${count(stubborn.attempts)} attempts for ${count(stubborn.solves)} solves.` : "");
  recap.hidden = false;
  $("calendar-note").textContent = closed
    ? `The ${year} season is closed. Every riddle stays open to read; the guessing is done.`
    : `The ${year} season is complete. Every riddle stays open, and late guesses are still welcome.`;
  $("board-eyebrow").textContent = `THE FINAL LEADERBOARD · ${year}`;
  $("board-title").textContent = "The Final Nice List";
  $("leader-rule").textContent = "One point per solve, plus one bonus point for the earliest confirmed correct seal on each door. Tied scores share a rank.";
  const oracle = $("oracle-note");
  oracle.hidden = closed;
  oracle.textContent = "Late guesses are still welcome. The oracle reviews them less often now, and they no longer move the final list.";
  $("leader-status").textContent = `Frozen at block ${count(final.height)}, ${final.readAt.slice(0, 16).replace("T", " ")} UTC.`;
  $("open-count").textContent = `${doors}/24`;
  $("attempt-count").textContent = count(tries);
  $("solve-count").textContent = count(solved);
  if (closed) {
    $("faucet").hidden = true;
    $("player-next").hidden = true;
    $("filter-pending").hidden = true;
    $("filter-play-label").textContent = "Unsolved";
  } else {
    $("late-note").hidden = false;
  }
}
$("connect").addEventListener("click", () => identity.open());
$("player-address").addEventListener("click", () => identity.open({ needsAddress: true }));
$("door-filters").addEventListener("click", (event) => {
  const button = event.target.closest("button[data-filter]");
  if (!button) return;
  doorFilter = button.dataset.filter;
  drawCalendar();
});
$("close").addEventListener("click", () => dialog.close());
dialog.addEventListener("close", () => {
  const openingDoor = selected;
  selected = 0;
  $("guess").value = "";
  manualStatus = "";
  clearActivity();
  if (location.hash === `#door-${openingDoor}`) history.replaceState(null, "", "#calendar");
  $("doors").querySelector(`[data-day="${openingDoor}"]`)?.focus({ preventScroll: true });
});

function currentDoor() {
  const match = location.hash.match(/^#door-([1-9]|1\d|2[0-4])$/);
  return match ? Number(match[1]) : 0;
}

window.addEventListener("hashchange", () => {
  const day = currentDoor();
  if (day && calendar.has(day)) showDoor(day);
  else if (dialog.open) dialog.close();
});

function node(tag, className, value) {
  const el = document.createElement(tag);
  if (className) el.className = className;
  if (value !== undefined) el.textContent = value;
  return el;
}

function status(day) {
  return Number(progress[day - 1] || 0);
}

async function readProgress(player) {
  if (!player) return "";
  const result = await read(`Progress(${JSON.stringify(player)})`);
  if (!/^[0-3]{24}$/.test(result)) throw new Error("Could not read your current seal. Try again.");
  return result;
}

const doorStates = closed ? ["Unsolved", "Sealed", "Unsolved", "Solved"] : ["Ready to play", "Awaiting review", "Try again", "Solved"];
const doorGroups = ["play", "pending", "play", "solved"];

function openDoor(day) {
  history.replaceState(null, "", `#door-${day}`);
  showDoor(day);
}

function drawPlayer() {
  const id = identity.get();
  const personal = $("player-calendar");
  personal.hidden = !id;
  $("calendar-title").textContent = id?.address ? "Your Advent Calendar" : "The Advent Calendar";
  if (!id) return;

  const canShowProgress = Boolean(progress && calendarReady && id.address);
  const filters = $("door-filters");
  const next = $("player-next");
  filters.hidden = !canShowProgress;
  next.hidden = true;
  next.onclick = null;
  $("player-address").hidden = Boolean(id.address);

  let message = "Reading your progress…";
  if (!id.address) message = "Add your signing address to see your progress.";
  else if (!canShowProgress && (progressFailed || !loading)) message = "Your progress is temporarily unavailable.";
  if (canShowProgress) {
    const groups = { play: [], pending: [], solved: [] };
    for (const day of [...calendar.keys()].sort((a, b) => a - b)) groups[doorGroups[status(day)]].push(day);
    for (const button of filters.querySelectorAll("button")) {
      const group = button.dataset.filter;
      button.setAttribute("aria-pressed", String(group === doorFilter));
      if (group !== "all") button.querySelector("[data-count]").textContent = groups[group].length;
    }
    message = groups.solved.length === calendar.size && calendar.size
      ? "You’ve solved every open door." : `${groups.solved.length} of ${calendar.size} open doors solved.`;
    if (progressFailed) message += " Showing your last synced progress.";
    const day = groups.play[0] ?? groups.pending[0];
    if (day !== undefined && !closed) {
      next.textContent = `${["Play", "View seal for", "Retry"][status(day)]} Door ${prettyDay(day)}`;
      next.onclick = () => openDoor(day);
      next.hidden = false;
    }
  }
  const summary = $("player-progress");
  if (summary.textContent !== message) summary.textContent = message;
}

function drawCalendar() {
  drawPlayer();
  const filter = progress ? doorFilter : "all";
  const key = JSON.stringify([loading, calendarFresh, filter, [...calendar.values()].map(({ day, solves, submitted, title }) => [day, solves, submitted, title]), progress]);
  if (gridKey === key) return;
  gridKey = key;
  const grid = $("doors");
  const focused = document.activeElement?.dataset.day;
  const latest = Math.max(0, ...calendar.keys());
  const fragment = document.createDocumentFragment();
  for (let day = 1; day <= 24; day++) {
    const d = calendar.get(day);
    const state = status(day);
    if (filter !== "all" && (!d || doorGroups[state] !== filter)) continue;
    const button = node("button", `door ${d ? "open" : "locked"}`);
    button.type = "button";
    button.disabled = !d;
    button.dataset.day = day;
    if (day === latest && !ended) button.classList.add("current");
    if (state === 1) button.classList.add("pending");
    if (state === 3) button.classList.add("solved");
    const ornament = node("span", `ornament${d ? "" : " lock-icon"}`, d ? ({ 1: "◇", 3: "✓" }[state] || "✷") : "");
    ornament.setAttribute("aria-hidden", "true");
    // Only a calendar read in this session may call a door Locked: a failed or
    // cached read cannot tell a locked door from one that opened since.
    const summary = d ? `${attempts(d.submitted)} · ${solves(d.solves)}` : loading ? "Checking…" : calendarFresh ? "Locked" : "Unavailable";
    button.append(ornament, node("span", "number", prettyDay(day)), node("span", "door-stat", summary));
    const personal = d && progress ? doorStates[state] : "";
    if (personal) button.append(node("span", "door-state", personal));
    button.setAttribute("aria-label", d
      ? `Door ${day}, ${d.title}, ${summary}${personal ? ", " + personal.toLowerCase() : ""}`
      : `Door ${day}, ${summary}`);
    button.addEventListener("click", () => openDoor(day));
    fragment.append(button);
  }
  grid.replaceChildren(fragment);
  const empty = $("door-empty");
  empty.hidden = grid.childElementCount > 0;
  if (!empty.hidden) empty.textContent = {
    play: "You’ve played every open door.",
    pending: "You have no seals awaiting review.",
    solved: "You haven’t solved a door yet.",
  }[filter];
  grid.setAttribute("aria-busy", String(loading));
  if (focused && !dialog.open) grid.querySelector(`[data-day="${focused}"]`)?.focus({ preventScroll: true });
}

// An address prints short, full in its title, and on Onyx links to the
// player's Gnoscope profile: Gnoscope indexes neither GnoDev network.
function addressLink(address) {
  if (net !== "onyx") {
    const plain = node("code", "", short(address));
    plain.title = address;
    return plain;
  }
  const link = node("a", "player-link ext-link", short(address));
  link.href = `https://gnoscope.com/address/${encodeURIComponent(address)}?network=onyx`;
  link.target = "_blank";
  link.rel = "noopener";
  link.title = address;
  return link;
}

const LEADERS_SHOWN = 10;

function leaderRow({ address, points, solves: count, bonuses, rank, extra }, you) {
  const row = node("div", ["leader-row", you && "leader-you", extra && "leader-extra"].filter(Boolean).join(" "));
  const name = node("code");
  name.append(addressLink(address));
  if (you) name.append(" · you");
  const score = node("div", "leader-score", `${points} point${points === 1 ? "" : "s"}`);
  if (bonuses) score.append(node("small", "", `${solves(count)} · +${bonuses} bonus`));
  row.append(node("strong", "", prettyDay(rank)), name, score);
  return row;
}

// The top ten ranks, every tie on the tenth included, plus the viewer's own
// row, ranked, when it falls below them.
function drawLeaders(leaders) {
  const board = $("leaders");
  if (!leaders.length) {
    board.replaceChildren(node("p", "", "Nobody has thawed the scoreboard yet. Be the first."));
    return;
  }
  const who = identity.get()?.address;
  const shown = rankBoard(leaders, LEADERS_SHOWN, who).map((leader) => leaderRow(leader, who === leader.address));
  const total = node("p", "leader-total", `${leaders.length} player${leaders.length === 1 ? "" : "s"} in total`);
  board.replaceChildren(...shown, total);
}

function updateLeaders(raw, rebuild = true) {
  const baseline = rows(raw).map(([address, points]) => ({ address, points: Number(points) }));
  const status = $("leader-status");
  const doors = [...calendar.values()].filter(door => door.solves > 0);
  if (!indexer || !calendarReady || !baseline.length || !doors.length) {
    status.textContent = "";
    drawLeaders(baseline);
    return;
  }
  // Scores depend only on which doors have how many solves: the same key gives
  // the same scores, across ticks and across reloads, without paging Attempts.
  const key = doors.map(({ day, solves }) => `${day}:${solves}`).join(",");
  if (bonusBoard?.key !== key) {
    const cached = loadCache("bonus")?.value;
    bonusBoard = cached?.key === key && Array.isArray(cached.scores) ? { key, scores: cached.scores } : { key };
  }
  const current = bonusBoard;
  drawLeaders(current.scores || baseline);
  if (current.scores) status.textContent = "";
  // A failed rebuild waits before the next one, and none starts while the RPC is locked out.
  if (!rebuild || current.scores || current.loading || client.retryAt || Date.now() < (current.failedAt || 0) + BONUS_RETRY_MS) return;
  current.loading = true;
  if (!current.failedAt) status.textContent = "Checking first solves…";
  firstSolveScores(doors, read, realm, indexer).then(scores => {
    saveCache("bonus", { key, scores });
    if (bonusBoard !== current) return;
    current.scores = scores;
    status.textContent = "";
    drawLeaders(scores);
  }).catch(() => {
    if (bonusBoard !== current) return;
    current.failedAt = Date.now();
    status.textContent = "First-solve bonuses are temporarily unavailable. Showing confirmed solves.";
  }).finally(() => { current.loading = false; });
}

function applyCalendar(raw, at) {
  calendarReady = true;
  calendarAt = at;
  // A finished season lays the read over its frozen doors, so a calendar cached
  // before the last door opened still shows all of them.
  calendar = new Map([...(ended ? frozenDoors() : []), ...rows(raw).map(([id, submitted, reviewed, count, reviewFrom, publicKey, title, clue]) => {
    const day = Number(id);
    return [day, { day, submitted: Number(submitted), reviewed: Number(reviewed), solves: Number(count), reviewFrom: Number(reviewFrom), publicKey, title: decode(title), clue: decode(clue) }];
  })]);
  if (ended) return; // the counters are the season's final figures
  $("open-count").textContent = `${calendar.size}/24`;
  $("attempt-count").textContent = [...calendar.values()].reduce((sum, d) => sum + d.submitted, 0);
  $("solve-count").textContent = [...calendar.values()].reduce((sum, d) => sum + d.solves, 0);
}

// A finished season shows its doors before, or without, any read: open, with
// their final counts. Only the riddle text needs the chain.
function frozenDoors() {
  return final.doors.map(({ day, title, attempts: submitted, solves: count }) =>
    [day, { day, submitted, reviewed: submitted, solves: count, reviewFrom: 0, publicKey: "", title, clue: null }]);
}

// readSnapshot asks for Calendar, Leaders and Progress in ONE qeval, joined by
// a line no row can be, and answers in Promise.allSettled's shape. A node that
// refuses the compound expression gets the plain calls instead. A finished
// season does not ask for Leaders (its list is frozen), and a closed one asks
// for the Calendar once per load: `want` says which.
const SNAPSHOT_SEP = "\n~\n";
async function readSnapshot(player, want = { calendar: true, leaders: true }) {
  const asked = [want.calendar && "Calendar()", want.leaders && "Leaders()"];
  const exprs = [...asked.filter(Boolean), ...(player ? [`Progress(${JSON.stringify(player)})`] : [])];
  const answer = (values) => [...asked.map((expr) => expr ? values.shift() : { status: "rejected", reason: null }), player ? values.shift() : { status: "fulfilled", value: "" }];
  if (!exprs.length) return answer([]);
  try {
    const parts = String(await read(exprs.join(`+${JSON.stringify(SNAPSHOT_SEP)}+`))).split(SNAPSHOT_SEP);
    if (parts.length !== exprs.length) throw new Error("unexpected snapshot shape");
    if (player && !/^[0-3]{24}$/.test(parts.at(-1))) throw new Error("Could not read your current seal. Try again.");
    return answer(parts.map((value) => ({ status: "fulfilled", value })));
  } catch (error) {
    // Only a node that answered and refused the expression gets the fallback:
    // a network error (status -1), an HTTP error or a rate limit would just
    // fail three times.
    if (!(error instanceof QueryError) || error.status) return answer(exprs.map(() => ({ status: "rejected", reason: error })));
    return answer(await Promise.allSettled(exprs.map((expr) => expr.startsWith("Progress(") ? readProgress(player) : read(expr))));
  }
}

// Next refresh: on schedule, or right after the lockout lifts, or later and
// later while the realm keeps failing. Never sooner than the RPC allows.
function schedule(delay) {
  clearTimeout(refreshTimer);
  nextRefreshAt = Math.max(Date.now() + delay, client.retryAt ? client.retryAt + 2000 : 0);
  refreshTimer = setTimeout(refreshVisible, nextRefreshAt - Date.now());
}

// waitText is a countdown as a person reads it: "45s", "9m 05s".
function waitText(ms) {
  const s = Math.max(0, Math.ceil(ms / 1000));
  return s < 60 ? `${s}s` : `${Math.floor(s / 60)}m ${String(s % 60).padStart(2, "0")}s`;
}

// outageText says what failed, in the words the failure deserves: a rate limit
// is not an unreachable host, and neither is the realm refusing the query.
function outageText(error) {
  const hosts = (error?.endpoints?.length ? error.endpoints : client.endpoints.map(endpointName)).join(", ");
  if (error instanceof RateLimitError) return `${rpcName} is rate limiting us (HTTP 429). Tried ${hosts}.`;
  if (error instanceof NetworkError) return `${rpcName} is unreachable from this browser (network error or CORS refusal). Tried ${hosts}.`;
  if (error instanceof QueryError && error.status > 0) return `${rpcName} failed with HTTP ${error.status}. Tried ${hosts}.`;
  return `The realm refused the read: ${error?.message || "unknown error"}.`;
}

// showOutage draws the failure with a live countdown to the next try, and
// keeps the last good calendar on screen, marked stale.
function showOutage(error) {
  const countdown = node("span", "countdown", waitText(nextRefreshAt - Date.now()));
  countdown.setAttribute("aria-hidden", "true");
  const parts = [`${outageText(error)} Retrying in `, countdown, ` (at ${hhmm(nextRefreshAt)}).`];
  if (calendarReady) parts.push(` Showing the last calendar read, stale since ${hhmm(calendarAt)}.`);
  $("chain-status").replaceChildren(...parts);
  outage = { error, countdown };
  tickOutage();
}

function tickOutage() {
  clearTimeout(outageTimer);
  if (!outage) return;
  const left = nextRefreshAt - Date.now();
  outage.countdown.textContent = left > 0 ? waitText(left) : "a moment";
  if (left > 0) outageTimer = setTimeout(tickOutage, Math.min(1000, left));
}

function clearOutage() {
  outage = null;
  clearTimeout(outageTimer);
}

// A closed season reads once: the calendar on load, for the clues, and then
// only a new address's progress. Nothing polls and nothing retries.
let calendarAsked = false;

async function refresh() {
  const tick = ++refreshId;
  const player = identity.get()?.address;
  const want = { calendar: !closed || !calendarAsked, leaders: !ended };
  if (want.calendar) calendarAsked = true;
  // A locked-out RPC is not asked: every call during the lockout extends it.
  const [doors, leaders, myProgress] = client.retryAt
    ? [0, 1, 2].map(() => ({ status: "rejected", reason: new RateLimitError(net, client.retryAt, client.endpoints.map(endpointName)) }))
    : await readSnapshot(player, want);
  // A closed season's one calendar read is kept even when a newer read (a new
  // address) overtook it: nothing would ever read the calendar again.
  const stale = tick !== refreshId;
  if (stale && !(closed && want.calendar)) return;
  loading = false;
  const limited = [doors, leaders, myProgress].find((r) => r.reason instanceof RateLimitError)?.reason;
  if (!want.calendar) {
    // The one calendar read of a closed season already happened.
  } else if (closed) {
    if (doors.status === "fulfilled") {
      calendarFresh = true;
      applyCalendar(doors.value, Date.now());
      saveCache("calendar", doors.value);
      $("chain-status").textContent = "";
    } else {
      const riddles = calendarReady ? `Showing the riddles as last read at ${hhmm(calendarAt)}.` : "The riddles live on chain and come back with it.";
      $("chain-status").textContent = `${outageText(doors.reason)} ${riddles} The final figures and the Nice List below do not need it.`;
    }
    if (stale) {
      drawCalendar();
      if (selected) drawDoor();
      return;
    }
  } else if (doors.status === "fulfilled") {
    failures = 0;
    clearOutage();
    calendarFresh = true;
    applyCalendar(doors.value, Date.now());
    saveCache("calendar", doors.value);
    $("chain-status").textContent = calendar.size ? "" : "The first dispatch is still in the mail. Check back for Door 01.";
    schedule(POLL_MS);
  } else {
    calendarFresh = false;
    failures++;
    schedule(limited ? 0 : Math.min(POLL_MS * 2 ** failures, MAX_BACKOFF_MS));
    showOutage(doors.reason);
  }
  if (ended) {
    drawLeaders(final.players);
  } else if (leaders.status === "fulfilled") {
    leadersAt = Date.now();
    saveCache("leaders", leaders.value);
    updateLeaders(leaders.value);
  } else if (leadersAt) {
    $("leader-status").textContent = `Scoreboard as of ${hhmm(leadersAt)}; ${limited ? `${rpcName} is rate limiting us (HTTP 429)` : leaders.reason instanceof NetworkError ? `${rpcName} is unreachable` : "the realm is out of reach"}.`;
  } else {
    $("leaders").replaceChildren(node("p", "", "The scoreboard is out of reach."));
  }
  progressFailed = myProgress.status === "rejected";
  if (myProgress.status === "fulfilled") {
    if (selected && progress[selected - 1] !== myProgress.value[selected - 1]) manualStatus = "";
    progress = myProgress.value;
    if (player) saveCache(`progress:${player}`, progress);
  }
  drawCalendar();
  dataGeeks?.refresh();
  if (selected) {
    activityKey = "";
    drawDoor();
  } else if (calendar.has(currentDoor())) showDoor(currentDoor());
}

function showDoor(day) {
  if (selected !== day) {
    manualStatus = "";
    $("guess").value = "";
    $("sim").replaceChildren();
    $("public-activity").open = false;
    clearActivity();
  }
  selected = day;
  drawDoor();
  if (!dialog.open) dialog.showModal();
}

function drawDoor() {
  const d = calendar.get(selected);
  if (!d) return;
  $("riddle-day").textContent = `DECEMBER ${prettyDay(d.day)}`;
  $("riddle-title").textContent = d.title;
  if (d.clue === null) {
    // A finished season's door before, or without, the one calendar read.
    // A clue never starts with NUL, so the placeholder cannot pass for one.
    const wait = "\0" + (loading ? "Reading the riddle from the chain…" : "The riddle lives on chain, which is out of reach right now. Try again later.");
    if (displayedClue !== wait) $("riddle-clue").replaceChildren(node("p", "muted", wait.slice(1)));
    displayedClue = wait;
  } else if (displayedClue !== d.clue) {
    displayedClue = d.clue;
    const clue = $("riddle-clue");
    clue.replaceChildren();
    const lines = d.clue.replace(/\r\n/g, "\n").split("\n");
    for (let i = 0; i < lines.length; i++) {
      const fence = readFence(lines, i);
      if (fence) {
        const block = node("pre");
        block.tabIndex = 0;
        block.append(node("code", "", fence.text));
        clue.append(block);
        i = fence.end;
        continue;
      }
      if (i && clue.lastChild?.nodeName !== "PRE") clue.append("\n");
      const line = lines[i];
      if (/^https:\/\/[^\s]+$/.test(line) && URL.canParse(line)) {
        const link = node("a", "", line);
        link.href = line;
        link.target = "_blank";
        link.rel = "noopener";
        clue.append(link);
      } else {
        clue.append(line);
      }
    }
  }
  $("riddle-counts").textContent = `${attempts(d.submitted)} · ${solves(d.solves)}` + (closed ? "" : ` · ${d.submitted - d.reviewed} awaiting review`);
  const state = status(d.day);
  form.hidden = closed || state === 3 || d.clue === null;
  if (closed) {
    const line = `${state === 3 ? "Solved. You’re on the Nice List. " : ""}The ${SEASON.year} season is closed: this riddle stays readable, but takes no more guesses.`;
    if ($("guess-status").textContent !== line) $("guess-status").textContent = line;
    $("door-realm").href = `${realmURL}:door/${d.day}`;
    if ($("public-activity").open) loadSeals(d);
    return;
  }
  $("guess-action").textContent = state === 1 ? "Replace sealed guess" : "Seal my guess";
  const firstReview = d.reviewFrom * 1000 > Date.now()
    ? ` Earliest on-chain review: ${reviewTime.format(d.reviewFrom * 1000)} Paris time.`
    : "";
  const message = manualStatus || ({
    1: "Your seal is awaiting review. Replacing it starts a fresh one-hour window." + firstReview,
    2: "The last seal came back cold. You can try again.",
    3: "Solved. You’re on the Nice List.",
  }[state] || firstReview.trim());
  const statusLine = $("guess-status");
  if (statusLine.textContent !== message) statusLine.textContent = message;
  $("door-realm").href = `${realmURL}:door/${d.day}`;
  if ($("public-activity").open) loadSeals(d);
}

$("public-activity").addEventListener("toggle", () => {
  if ($("public-activity").open && calendar.has(selected)) loadSeals(calendar.get(selected));
});

function clearActivity() {
  activityRequest++;
  activityKey = "";
  activitySnapshot = "";
  $("seal-list").replaceChildren();
}

async function loadSeals(d) {
  const key = `${d.day}:${d.submitted}:${d.reviewed}`;
  if (key === activityKey) return;
  activityKey = key;
  const request = ++activityRequest;
  const list = $("seal-list");
  if (!d.submitted) {
    activitySnapshot = "";
    list.replaceChildren(node("li", "", "No guesses yet."));
    return;
  }
  if (!activitySnapshot) list.replaceChildren(node("li", "", "Reading the public ledger…"));
  try {
    const raw = await read(`Attempts(${d.day},${Math.max(1, d.submitted - 7)})`);
    if (request !== activityRequest || raw === activitySnapshot) return;
    activitySnapshot = raw;
    list.replaceChildren(...rows(raw).reverse().map(([id, address, hash, , result]) => {
      const entry = node("li");
      const link = node("a", "", `#${id} · ${short(hash)}`);
      link.href = `${realmURL}:seal/${d.day}/${id}`;
      link.target = "_blank";
      link.rel = "noopener";
      entry.append(link, document.createTextNode(" · "), addressLink(address), document.createTextNode(` · ${["", "sealed", "try again", "solved"][Number(result)]}`));
      return entry;
    }));
  } catch {
    if (request !== activityRequest) return;
    if (!activitySnapshot) list.replaceChildren(node("li", "", "The public ledger is out of reach."));
    activityKey = "";
  }
}

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (sending || closed) return;
  const d = calendar.get(selected);
  if (!d?.publicKey) return;
  const answer = $("guess").value;
  sending = true;
  $("submit-guess").disabled = true;
  try {
    let id = identity.get() || await identity.open();
    if (id?.mode === "manual" && !id.address) id = await identity.open({ needsAddress: true });
    if (!id?.address) return;
    // Connecting can clear the cached progress. Select the transaction using
    // the signing address's current state, including guesses made on another device.
    const current = await readProgress(id.address);
    if (!dialog.open || selected !== d.day || identity.get()?.address !== id.address) return;
    const state = Number(current[d.day - 1]);
    if (state === 3) {
      await refresh();
      return;
    }
    const replacing = state === 1;
    const args = await sealGuess({ chain: cfg.chainId, realm, day: d.day, address: id.address, answer, publicKey: d.publicKey });
    if (!dialog.open || selected !== d.day) return;
    manualStatus = "Opening the signing prompt…";
    drawDoor();
    const tx = await wallet.call(net, realm, replacing ? "ReplaceGuess" : "Submit", args, "", { slot: $("sim"), expectedAddress: id.address });
    if (selected !== d.day) return;
    if (!tx.simulated) $("guess").value = "";
    manualStatus = tx.simulated ? wallet.describe(tx)
      : tx.manual ? "Check your transaction in gnokey. The seal appears here when the chain includes it."
      : replacing ? "The new seal replaces your previous guess." : "Seal delivered. The oracle checks it in the next round.";
    await refresh();
  } catch (error) {
    if (selected === d.day) manualStatus = error.message;
  } finally {
    sending = false;
    $("submit-guess").disabled = false;
    drawDoor();
  }
});

identity.onChange((id) => {
  $("connect").textContent = id ? identity.label(id) : "Connect wallet";
  if (identity.dryRun()) $("connect").textContent += " · dry run";
  const address = id?.address || "";
  if (address !== walletAddress) {
    walletAddress = address;
    progress = "";
    progressFailed = false;
    doorFilter = "all";
  }
  manualStatus = "";
  drawCalendar();
  if (selected) drawDoor();
  refresh();
});
const initial = identity.get();
if (initial) $("connect").textContent = identity.label(initial) + (identity.dryRun() ? " · dry run" : "");

// Draw the last good answers at once; the first read replaces them, or marks
// them stale. A lockout seen by an earlier load still holds after a reload.
// A finished season starts from its frozen doors and list instead.
if (ended) {
  calendar = new Map(frozenDoors());
  drawLeaders(final.players);
}
const cachedCalendar = loadCache("calendar");
if (typeof cachedCalendar?.value === "string") applyCalendar(cachedCalendar.value, cachedCalendar.at);
const cachedLeaders = !ended && loadCache("leaders");
if (typeof cachedLeaders?.value === "string") {
  leadersAt = cachedLeaders.at;
  updateLeaders(cachedLeaders.value, false);
}
const cachedProgress = walletAddress && loadCache(`progress:${walletAddress}`)?.value;
if (/^[0-3]{24}$/.test(cachedProgress || "")) progress = cachedProgress;

drawCalendar();
refresh();
function refreshVisible() {
  if (!document.hidden) refresh();
}

// Hidden tabs do not poll; a tab that comes back reads at once if a read is due.
document.addEventListener("visibilitychange", () => {
  if (!closed && !document.hidden && Date.now() >= nextRefreshAt) refresh();
});
