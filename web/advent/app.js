import { Client, NETWORKS, parseEval } from "../lib/gno.js";
import * as identity from "../lib/identity.js";
import * as wallet from "../lib/wallet.js";
import { sealGuess } from "./seal.js";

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
const client = new Client(net);

const $ = (id) => document.getElementById(id);
const dialog = $("door-dialog");
const form = $("guess-form");
const read = async (expr) => parseEval(await client.eval(realm, expr));
const prettyDay = (day) => String(day).padStart(2, "0");
const solves = (count) => `${count} solve${count === 1 ? "" : "s"}`;
const short = (value) => `${value.slice(0, 9)}…${value.slice(-4)}`;
const decode = (value) => new TextDecoder().decode(Uint8Array.from(atob(value), (char) => char.charCodeAt(0)));
const rows = (raw) => raw.trimEnd().split("\n").filter(Boolean).map((line) => line.split("\t"));

let calendar = new Map();
let progress = "";
let selected = 0;
let loading = true;
let sending = false;
let activityKey = "";
let gridKey = "";
let displayedClue = "";
let refreshId = 0;
let manualStatus = "";

$("realm-link").href = realmURL;
if (net !== "onyx") {
  for (const mark of document.querySelectorAll(".wordmark")) mark.href = "?net=" + net;
}
$("network").textContent = { onyx: "Onyx testnet", "moul-dev": "Moul’s GnoDev · beta", local: "Local GnoDev" }[net];
$("faucet").href = net === "local" ? "https://onyx.testnets.gno.land/faucet" : cfg.web + "/faucet";
$("faucet").textContent = net === "moul-dev" ? "Dev faucet" : "Onyx faucet";
$("connect").addEventListener("click", () => identity.open());
$("close").addEventListener("click", () => dialog.close());
dialog.addEventListener("close", () => {
  const openingDoor = selected;
  selected = 0;
  $("guess").value = "";
  manualStatus = "";
  activityKey = "";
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

function drawCalendar() {
  const key = JSON.stringify([loading, [...calendar.values()].map(({ day, solves, title }) => [day, solves, title]), progress]);
  if (gridKey === key) return;
  gridKey = key;
  const grid = $("doors");
  const focused = document.activeElement?.dataset.day;
  const latest = Math.max(0, ...calendar.keys());
  const fragment = document.createDocumentFragment();
  for (let day = 1; day <= 24; day++) {
    const d = calendar.get(day);
    const state = status(day);
    const button = node("button", `door ${d ? "open" : "locked"}`);
    button.type = "button";
    button.disabled = !d;
    button.dataset.day = day;
    if (day === latest) button.classList.add("current");
    if (state === 1) button.classList.add("pending");
    if (state === 3) button.classList.add("solved");
    const ornament = node("span", `ornament${d ? "" : " lock-icon"}`, d ? ({ 1: "◇", 3: "✓" }[state] || "✷") : "");
    ornament.setAttribute("aria-hidden", "true");
    const summary = d ? solves(d.solves) : loading ? "Checking…" : "Locked";
    button.append(ornament, node("span", "number", prettyDay(day)), node("span", "door-stat", summary));
    button.setAttribute("aria-label", d
      ? `Door ${day}, ${d.title}, ${summary}${state === 1 ? ", guess awaiting review" : state === 3 ? ", solved by you" : ""}`
      : `Door ${day}, ${summary}`);
    button.addEventListener("click", () => {
      history.replaceState(null, "", `#door-${day}`);
      showDoor(day);
    });
    fragment.append(button);
  }
  grid.replaceChildren(fragment);
  grid.setAttribute("aria-busy", String(loading));
  if (focused && !dialog.open) grid.querySelector(`[data-day="${focused}"]`)?.focus({ preventScroll: true });
}

function drawLeaders(raw) {
  const board = $("leaders");
  const leaders = rows(raw);
  if (!leaders.length) {
    board.replaceChildren(node("p", "", "Nobody has thawed the scoreboard yet. Be the first."));
    return;
  }
  const who = identity.get()?.address;
  board.replaceChildren(...leaders.map(([address, score], index) => {
    const row = node("div", "leader-row");
    const name = node("code", "", short(address) + (who === address ? " · you" : ""));
    name.title = address;
    row.append(node("strong", "", prettyDay(index + 1)), name, node("span", "", solves(Number(score))));
    return row;
  }));
}

async function refresh() {
  const tick = ++refreshId;
  const player = identity.get()?.address;
  const [doors, leaders, myProgress] = await Promise.allSettled([
    read("Calendar()"), read("Leaders()"), player ? read(`Progress(${JSON.stringify(player)})`) : "",
  ]);
  if (tick !== refreshId) return;
  loading = false;
  if (doors.status === "fulfilled") {
    calendar = new Map(rows(doors.value).map(([id, submitted, reviewed, count, reviewFrom, publicKey, title, clue]) => {
      const day = Number(id);
      return [day, { day, submitted: Number(submitted), reviewed: Number(reviewed), solves: Number(count), reviewFrom: Number(reviewFrom), publicKey, title: decode(title), clue: decode(clue) }];
    }));
    $("open-count").textContent = `${calendar.size}/24`;
    $("solve-count").textContent = [...calendar.values()].reduce((sum, d) => sum + d.solves, 0);
    $("chain-status").textContent = calendar.size ? "" : "The first dispatch is still in the mail. Check back for Door 01.";
  } else {
    $("chain-status").textContent = "The realm is out of reach. Retrying shortly…";
  }
  if (leaders.status === "fulfilled") drawLeaders(leaders.value);
  else $("leaders").replaceChildren(node("p", "", "The scoreboard is out of reach."));
  if (myProgress.status === "fulfilled") {
    if (selected && progress[selected - 1] !== myProgress.value[selected - 1]) manualStatus = "";
    progress = myProgress.value;
  }
  drawCalendar();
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
    for (const [i, line] of d.clue.split("\n").entries()) {
      if (i) clue.append("\n");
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
  $("riddle-counts").textContent = `${solves(d.solves)} · ${d.submitted - d.reviewed} awaiting review`;
  const state = status(d.day);
  form.hidden = state === 3;
  $("guess-action").textContent = state === 1 ? "Replace sealed guess" : "Seal my guess";
  const firstReview = new Intl.DateTimeFormat("en", { dateStyle: "medium", timeStyle: "short", timeZone: "Europe/Paris" }).format(new Date(d.reviewFrom * 1000));
  $("guess-status").textContent = manualStatus || ({
    1: "You can replace your sealed guess until review. Each replacement starts a fresh one-hour window.",
    2: "The last seal came back cold. You can try again.",
    3: "Solved. You’re on the Nice List.",
  }[state] || `First review from ${firstReview} Paris time.`);
  $("door-realm").href = `${realmURL}:door/${d.day}`;
  if ($("public-activity").open) loadSeals(d);
}

$("public-activity").addEventListener("toggle", () => {
  if ($("public-activity").open && calendar.has(selected)) loadSeals(calendar.get(selected));
});

async function loadSeals(d) {
  const key = `${d.day}:${d.submitted}:${d.reviewed}`;
  if (key === activityKey) return;
  activityKey = key;
  const list = $("seal-list");
  list.replaceChildren(node("li", "", d.submitted ? "Reading the public ledger…" : "No guesses yet."));
  if (!d.submitted) return;
  try {
    const raw = await read(`Attempts(${d.day},${Math.max(1, d.submitted - 7)})`);
    if (key !== activityKey) return;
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
    if (key !== activityKey) return;
    list.replaceChildren(node("li", "", "The public ledger is out of reach."));
    activityKey = "";
  }
}

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (sending) return;
  const d = calendar.get(selected);
  if (!d) return;
  const replacing = status(d.day) === 1;
  sending = true;
  $("submit-guess").disabled = true;
  try {
    let id = identity.get() || await identity.open();
    if (id?.mode === "manual" && !id.address) id = await identity.open({ needsAddress: true });
    if (!id?.address) return;
    const args = await sealGuess({ chain: cfg.chainId, realm, day: d.day, address: id.address, answer: $("guess").value, publicKey: d.publicKey });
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
  progress = "";
  manualStatus = "";
  drawCalendar();
  if (selected) drawDoor();
  refresh();
});
const initial = identity.get();
if (initial) $("connect").textContent = identity.label(initial) + (identity.dryRun() ? " · dry run" : "");
drawCalendar();
refresh();
setInterval(refresh, 15000);
