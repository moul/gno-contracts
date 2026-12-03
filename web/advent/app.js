import { Client, NETWORKS, parseEval } from "../lib/gno.js";
import { readFence } from "../lib/md.js";
import * as identity from "../lib/identity.js";
import * as wallet from "../lib/wallet.js";
import { sealGuess } from "./seal.js";
import { setupDataGeeks } from "./data-geeks.js";
import { firstSolveScores } from "./first-solves.js";

const canonical = "gno.land/r/moul/advent/v1";
const onyxRealm = "gno.land/r/g1f4k94fjje9tpeekkrnyv2qc7stwxdqp9vcfjg8/advent/v1";
NETWORKS.onyx.contentType = "text/plain";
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

const $ = (id) => document.getElementById(id);
const dialog = $("door-dialog");
const form = $("guess-form");
const read = async (expr) => parseEval(await client.eval(realm, expr));
const prettyDay = (day) => String(day).padStart(2, "0");
const reviewTime = new Intl.DateTimeFormat("en", { dateStyle: "medium", timeStyle: "short", timeZone: "Europe/Paris", hourCycle: "h23" });
const solves = (count) => `${count} solve${count === 1 ? "" : "s"}`;
const attempts = (count) => `${count} attempt${count === 1 ? "" : "s"}`;
const short = (value) => `${value.slice(0, 9)}…${value.slice(-4)}`;
const decode = (value) => new TextDecoder().decode(Uint8Array.from(atob(value), (char) => char.charCodeAt(0)));
const rows = (raw) => raw.trimEnd().split("\n").filter(Boolean).map((line) => line.split("\t"));

let calendar = new Map();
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

$("realm-link").href = realmURL;
if (net === "onyx") {
  const explorer = $("gnoscope-link");
  explorer.href = `https://gnoscope.com/realm${realm.slice("gno.land".length)}?network=${net}`;
  explorer.hidden = false;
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

const doorStates = ["Ready to play", "Awaiting review", "Try again", "Solved"];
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
      if (group !== "all") button.querySelector("span").textContent = groups[group].length;
    }
    message = groups.solved.length === calendar.size && calendar.size
      ? "You’ve solved every open door." : `${groups.solved.length} of ${calendar.size} open doors solved.`;
    if (progressFailed) message += " Showing your last synced progress.";
    const day = groups.play[0] ?? groups.pending[0];
    if (day !== undefined) {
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
  const key = JSON.stringify([loading, filter, [...calendar.values()].map(({ day, solves, submitted, title }) => [day, solves, submitted, title]), progress]);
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
    if (day === latest) button.classList.add("current");
    if (state === 1) button.classList.add("pending");
    if (state === 3) button.classList.add("solved");
    const ornament = node("span", `ornament${d ? "" : " lock-icon"}`, d ? ({ 1: "◇", 3: "✓" }[state] || "✷") : "");
    ornament.setAttribute("aria-hidden", "true");
    const summary = d ? `${attempts(d.submitted)} · ${solves(d.solves)}` : loading ? "Checking…" : "Locked";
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

function drawLeaders(leaders) {
  const board = $("leaders");
  if (!leaders.length) {
    board.replaceChildren(node("p", "", "Nobody has thawed the scoreboard yet. Be the first."));
    return;
  }
  const who = identity.get()?.address;
  board.replaceChildren(...leaders.map(({ address, points, solves: count, bonuses }, index) => {
    const row = node("div", "leader-row");
    const name = node("code", "", short(address) + (who === address ? " · you" : ""));
    name.title = address;
    const score = node("div", "leader-score", `${points} point${points === 1 ? "" : "s"}`);
    if (bonuses) score.append(node("small", "", `${solves(count)} · +${bonuses} bonus`));
    row.append(node("strong", "", prettyDay(index + 1)), name, score);
    return row;
  }));
}

function updateLeaders(raw) {
  const baseline = rows(raw).map(([address, points]) => ({ address, points: Number(points) }));
  const status = $("leader-status");
  const doors = [...calendar.values()].filter(door => door.solves > 0);
  if (!indexer || !calendarReady || !baseline.length || !doors.length) {
    status.textContent = "";
    drawLeaders(baseline);
    return;
  }
  const key = doors.map(({ day, solves }) => `${day}:${solves}`).join(",");
  if (bonusBoard?.key !== key) bonusBoard = { key };
  const current = bonusBoard;
  drawLeaders(current.scores || baseline);
  if (current.scores || current.loading) return;
  current.loading = true;
  if (!current.failed) status.textContent = "Checking first solves…";
  firstSolveScores(doors, read, realm, indexer).then(scores => {
    if (bonusBoard !== current) return;
    current.scores = scores;
    status.textContent = "";
    drawLeaders(scores);
  }).catch(() => {
    if (bonusBoard !== current) return;
    current.failed = true;
    status.textContent = "First-solve bonuses are temporarily unavailable. Showing confirmed solves.";
  }).finally(() => { current.loading = false; });
}

async function refresh() {
  const tick = ++refreshId;
  const player = identity.get()?.address;
  const [doors, leaders, myProgress] = await Promise.allSettled([
    read("Calendar()"), read("Leaders()"), readProgress(player),
  ]);
  if (tick !== refreshId) return;
  loading = false;
  if (doors.status === "fulfilled") {
    calendarReady = true;
    calendar = new Map(rows(doors.value).map(([id, submitted, reviewed, count, reviewFrom, publicKey, title, clue]) => {
      const day = Number(id);
      return [day, { day, submitted: Number(submitted), reviewed: Number(reviewed), solves: Number(count), reviewFrom: Number(reviewFrom), publicKey, title: decode(title), clue: decode(clue) }];
    }));
    $("open-count").textContent = `${calendar.size}/24`;
    $("attempt-count").textContent = [...calendar.values()].reduce((sum, d) => sum + d.submitted, 0);
    $("solve-count").textContent = [...calendar.values()].reduce((sum, d) => sum + d.solves, 0);
    $("chain-status").textContent = calendar.size ? "" : "The first dispatch is still in the mail. Check back for Door 01.";
  } else {
    $("chain-status").textContent = "The realm is out of reach. Retrying shortly…";
  }
  if (leaders.status === "fulfilled") updateLeaders(leaders.value);
  else $("leaders").replaceChildren(node("p", "", "The scoreboard is out of reach."));
  progressFailed = myProgress.status === "rejected";
  if (myProgress.status === "fulfilled") {
    if (selected && progress[selected - 1] !== myProgress.value[selected - 1]) manualStatus = "";
    progress = myProgress.value;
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
  if (displayedClue !== d.clue) {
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
  $("riddle-counts").textContent = `${attempts(d.submitted)} · ${solves(d.solves)} · ${d.submitted - d.reviewed} awaiting review`;
  const state = status(d.day);
  form.hidden = state === 3;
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
      entry.append(link, document.createTextNode(` · ${short(address)} · ${["", "sealed", "try again", "solved"][Number(result)]}`));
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
  if (sending) return;
  const d = calendar.get(selected);
  if (!d) return;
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
drawCalendar();
refresh();
function refreshVisible() {
  if (!document.hidden) refresh();
}

document.addEventListener("visibilitychange", refreshVisible);
setInterval(refreshVisible, 15000);
