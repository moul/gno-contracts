// Affinity: the affinity graph of PR 432, explained and live, on onyx-1.
//
//   Story     seven steps a presenter clicks through (← → keys, Present
//             hides everything else): why trust graphs fail, affinity and
//             reciprocity, matching over k slots, clusters with decay, private
//             double opt-in, the lineage upgrade paths, any realm imports it.
//   Live web  a force-directed graph of the people the crawl reaches: mutual
//             ties solid (thicker = stronger), matches thickest, one-sided
//             declarations dashed, vetoes never drawn, nodes coloured by
//             cluster. Click a person for their profile, cluster, ties,
//             suggestions and matches, and to Set an affinity or Propose.
//   Teams & events  the two example realms that import generation 1.
//
// Reads: one generation 2 address page per person (vm/qrender), the teams
// realm's People() and Teams(), the events realm's home and Attendees().
// The public onyx RPC rate-limits, so every read retries with backoff, and a
// failed refresh keeps the last web on screen, marked stale, with the time of
// the next try. Writes go through the dashboard's wallet (Adena, the gnokey
// modal, or a dry run) and show at once as pending until a refresh sees them.

import { Queue, ordered } from "../lib/optimistic.js";
import { STEPS } from "./affinity-story.js";
import {
  LIVE, MAX_PEOPLE, short, isAddress, crawl, retry, withTimeout, TimeoutError, layout, clusterSlots,
  evalAddresses, parseTeams, parseEvents, parseIntros,
} from "./affinity-data.js";

const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
const GW = 1000, GH = 620;
// One refresh is about ten reads; once a minute, one at a time, keeps a
// visitor well under the public onyx RPC's limiter (measured: a burst of
// ~40 reads in a few seconds from one host gets 429s without CORS headers).
const REFRESH_MS = 60_000;
// The client gives each of onyx's two RPCs 8 s before it asks the other.
const READ_TIMEOUT_MS = 20_000;
const CACHE_KEY = "affinity:onyx:snapshot";

const storage = () => { try { return globalThis.localStorage || null; } catch { return null; } };

// The snapshot as stored between visits: a projector that boots while the RPC
// refuses still has a web to show, marked with its age.
function saveSnapshot(snap) {
  try {
    storage()?.setItem(CACHE_KEY, JSON.stringify({ at: snap.at, people: [...snap.people.values()], edges: snap.edges }));
  } catch { /* quota or privacy mode: best effort */ }
}
function loadSnapshot() {
  try {
    const raw = JSON.parse(storage()?.getItem(CACHE_KEY) || "null");
    if (!raw?.people) return null;
    return { at: raw.at, people: new Map(raw.people.map((p) => [p.addr, p])), edges: raw.edges, partial: true, cached: true };
  } catch { return null; }
}

const ago = (ms) => {
  const s = Math.max(0, Math.round(ms / 1000));
  return s < 60 ? `${s}s ago` : s < 3600 ? `${Math.round(s / 60)} min ago` : `${Math.round(s / 3600)} h ago`;
};

export function mount(el, ctx) {
  const { client, net, wallet } = ctx;
  const sleep = ctx.sleep;
  const callPath = ctx.callPath || (() => Promise.reject(new Error("this dashboard cannot call another realm")));
  const reads = net === LIVE.net || net === "test";
  const reducedMotion = Boolean(globalThis.matchMedia?.("(prefers-reduced-motion: reduce)").matches);

  el.innerHTML = `
    <div class="aff">
      <div class="aff-bar">
        <div class="aff-tabs" role="tablist">
          <button data-tab="story" class="on" role="tab">📖 Story</button>
          <button data-tab="live" role="tab">🕸️ Live web</button>
          <button data-tab="teams" role="tab">👥 Teams &amp; events</button>
        </div>
        <span class="aff-status" data-status aria-live="polite"></span>
      </div>
      <div data-note></div>
      <section data-pane="story" class="story">
        <div class="story-head"><span class="story-n" data-step-n></span><h2 data-step-title></h2></div>
        <p class="story-lead" data-step-lead></p>
        <div class="story-body"><div class="story-art" data-step-svg></div><ul class="story-points" data-step-points></ul></div>
        <div class="story-nav">
          <button data-back aria-label="previous step">← Back</button>
          <span class="story-dots" data-dots></span>
          <button data-next class="primary" aria-label="next step">Next →</button>
          <button data-present title="Full screen, arrows to move, Esc to leave">⛶ Present</button>
        </div>
      </section>
      <section data-pane="live" hidden>
        <div class="live-grid">
          <div class="graph-wrap">
            <svg data-graph class="aff-graph" viewBox="0 0 ${GW} ${GH}" role="img" aria-label="the affinity web"></svg>
            <div class="aff-legend" data-legend></div>
          </div>
          <aside class="aff-person" data-person></aside>
        </div>
        <form class="row aff-lookup" data-lookup>
          <input name="addr" placeholder="add someone to the web: g1…" autocomplete="off" spellcheck="false">
          <button>Look up</button>
        </form>
      </section>
      <section data-pane="teams" hidden>
        <div data-teams></div>
        <div data-events></div>
      </section>
      <p class="muted" data-msg></p>
    </div>`;
  const $ = (s) => el.querySelector(s);
  const msg = (s) => { $("[data-msg]").textContent = s; };

  if (!reads) {
    $("[data-note]").innerHTML = `<p class="aff-note">The affinity realms are live on <strong>onyx-1</strong> only. The story works anywhere; for the live web, <a href="?net=onyx${esc(globalThis.location?.hash || "")}">switch to onyx</a>.</p>`;
  }

  // ------------------------------------------------------------ tabs
  let tab = "story";
  const show = (t) => {
    tab = t;
    el.querySelectorAll("[data-tab]").forEach((b) => b.classList.toggle("on", b.dataset.tab === t));
    for (const p of ["story", "live", "teams"]) $(`[data-pane="${p}"]`).hidden = p !== t;
    if (t !== "story" && reads && !snap && !busy) refresh();
    if (t === "live") drawGraph();
  };
  el.querySelectorAll("[data-tab]").forEach((b) => b.addEventListener("click", () => show(b.dataset.tab)));

  // ------------------------------------------------------------ story
  let step = 0;
  const drawStep = () => {
    const s = STEPS[step];
    $("[data-step-n]").textContent = `${step + 1} / ${STEPS.length}`;
    $("[data-step-title]").textContent = s.title;
    $("[data-step-lead]").textContent = s.lead;
    $("[data-step-svg]").innerHTML = s.svg({ motion: !reducedMotion });
    $("[data-step-points]").innerHTML = s.points.map((p) => `<li>${esc(p)}</li>`).join("");
    $("[data-dots]").innerHTML = STEPS.map((_, i) => `<span class="dot${i === step ? " on" : ""}"></span>`).join("");
    $("[data-back]").disabled = step === 0;
    $("[data-next]").textContent = step === STEPS.length - 1 ? "See it live →" : "Next →";
  };
  const go = (d) => {
    if (step + d >= STEPS.length) { show("live"); return; }
    step = Math.max(0, Math.min(STEPS.length - 1, step + d));
    drawStep();
  };
  $("[data-back]").addEventListener("click", () => go(-1));
  $("[data-next]").addEventListener("click", () => go(1));
  $("[data-present]").addEventListener("click", () => {
    const on = !globalThis.document?.body.classList.contains("presenting");
    globalThis.document?.body.classList.toggle("presenting", on);
    $("[data-present]").textContent = on ? "✕ Exit" : "⛶ Present";
    if (on) el.requestFullscreen?.().catch(() => {});
    else if (globalThis.document?.fullscreenElement) globalThis.document.exitFullscreen?.();
  });
  const onKey = (e) => {
    if (e.target?.closest?.("input, textarea, select")) return;
    if (tab !== "story") return;
    if (e.key === "ArrowRight" || e.key === "PageDown" || e.key === " ") { e.preventDefault?.(); go(1); }
    else if (e.key === "ArrowLeft" || e.key === "PageUp") { e.preventDefault?.(); go(-1); }
    else if (e.key === "Escape") globalThis.document?.body.classList.remove("presenting");
  };
  // Esc in full screen is the browser's and never reaches onKey: leaving full
  // screen any way leaves present mode too.
  const onFullscreen = () => {
    if (globalThis.document?.fullscreenElement) return;
    globalThis.document?.body.classList.remove("presenting");
    $("[data-present]").textContent = "⛶ Present";
  };
  globalThis.document?.addEventListener("keydown", onKey);
  globalThis.document?.addEventListener("fullscreenchange", onFullscreen);
  drawStep();

  // ------------------------------------------------------------ live state
  let snap = loadSnapshot();
  let teamsPeople = null, teams = null, events = null, eventDetail = new Map();
  let busy = false, fails = 0, nextAt = 0, lastOk = snap?.at || 0, retrying = null;
  let selected = null;
  let positions = new Map();
  let frameNarrow = false;
  const extraSeeds = new Set();
  const fresh = ordered();
  const queue = new Queue({ onExpire: () => { msg("not seen on chain after 3 minutes, rolled back"); drawAll(); } });

  const status = () => {
    const s = $("[data-status]");
    if (!reads) { s.innerHTML = '<span class="chip">story only on this network</span>'; return; }
    const pending = queue.size ? ` <span class="pending-chip">${queue.size} pending</span>` : "";
    if (busy && retrying) {
      s.innerHTML = `<span class="chip warn">retrying ${retrying.attempt}/${retrying.tries - 1} in ${Math.ceil(retrying.wait / 1000)}s · ${esc(retrying.reason)}</span>${pending}`;
    } else if (busy && !snap) {
      s.innerHTML = `<span class="chip">reading onyx-1…</span>${pending}`;
    } else if (fails && snap) {
      s.innerHTML = `<span class="chip warn" title="${esc(retrying?.reason || "")}">stale · from ${ago(Date.now() - lastOk)} · next try in ${Math.ceil(Math.max(0, nextAt - Date.now()) / 1000)}s</span>${pending}`;
    } else if (fails) {
      s.innerHTML = `<span class="chip warn">onyx-1 is not answering · next try in ${Math.ceil(Math.max(0, nextAt - Date.now()) / 1000)}s</span>${pending}`;
    } else if (snap) {
      s.innerHTML = `<span class="chip ok">live · ${snap.people.size} people · ${snap.cached ? "cached " : ""}${ago(Date.now() - lastOk)}${snap.partial && !snap.cached ? " · partial" : ""}</span>${pending}`;
    } else s.innerHTML = '<span class="chip">open the live web to read onyx-1</span>';
  };

  const reason = (e) => (e?.retryAt ? "RPC rate-limited" : e instanceof TimeoutError || /timed? ?out|abort/i.test(e?.message || "") ? "RPC timed out" : "RPC error");
  const read = (fn) => retry(() => withTimeout(fn(), ctx.timeout || READ_TIMEOUT_MS), {
    tries: 3, sleep,
    onRetry: (r) => { retrying = { ...r, reason: reason(r.error) }; status(); },
  });

  // ------------------------------------------------------------ refresh
  const refresh = async () => {
    if (!reads || busy) return;
    busy = true; retrying = null; status();
    const current = fresh();
    try {
      // An RPC that fell behind would show an old web and miss the newest
      // realms; at most once per five minutes, it costs a status per RPC.
      await withTimeout(Promise.resolve(client.checkSync?.()), ctx.timeout || READ_TIMEOUT_MS).catch(() => {});
      const people = evalAddresses(await read(() => client.eval(LIVE.teams, "People()", LIVE.teams)));
      const tms = parseTeams(await read(() => client.eval(LIVE.teams, "Teams()", LIVE.teams)));
      const evs = parseEvents(await read(() => client.render(LIVE.events, "", LIVE.events)));
      const detail = new Map();
      for (const ev of evs.slice(0, 4)) {
        const att = evalAddresses(await read(() => client.eval(LIVE.events, `Attendees(${JSON.stringify(ev.id)})`, LIVE.events)));
        const me = wallet.current()?.address;
        const intros = me && att.includes(me)
          ? parseIntros(await read(() => client.eval(LIVE.events, `Intros(${JSON.stringify(ev.id)}, ${JSON.stringify(me)})`, LIVE.events)))
          : [];
        detail.set(ev.id, { attendees: att, intros });
      }
      const me = wallet.current()?.address;
      const seeds = [...(me ? [me] : []), ...extraSeeds, ...people, ...[...detail.values()].flatMap((d) => d.attendees), ...(snap ? snap.people.keys() : [])];
      const next = await crawl({
        page: (a) => read(() => client.render(LIVE.gen2, a, LIVE.gen2)),
        seeds, max: MAX_PEOPLE, previous: snap,
      });
      if (!current()) return;
      snap = next; teamsPeople = people; teams = tms; events = evs; eventDetail = detail;
      lastOk = Date.now(); fails = 0; nextAt = Date.now() + REFRESH_MS;
      saveSnapshot(snap);
      msg(next.partial ? `${next.errors.length} page(s) did not answer, kept from the last read` : "");
      settle();
    } catch (e) {
      if (!current()) return;
      fails++;
      nextAt = Date.now() + Math.min(300_000, 30_000 * 2 ** (fails - 1));
      retrying = { reason: `${reason(e)}: ${e.message}` };
      // Calm words for a busy public RPC; the raw error goes to the console.
      console.warn?.("affinity: read failed", e);
      msg(snap ? `onyx-1's public RPC is busy: showing the web from ${ago(Date.now() - lastOk)}, retrying soon.` : "onyx-1's public RPC is busy: retrying soon.");
    } finally {
      busy = false;
      if (!fails) retrying = null;
      drawAll();
    }
  };

  // settle drops every pending write the snapshot now shows: only the
  // visitor's own page, People() or matches can settle the visitor's entry.
  const settle = () => {
    if (!queue.size) return;
    const r = queue.settle((x) => {
      const mine = snap?.people.get(x.addr);
      if (x.kind === "set") {
        const d = mine?.declared.find((d) => d.addr === x.to);
        return x.weight === 0 ? Boolean(mine) && !d : d?.weight === x.weight;
      }
      if (x.kind === "propose") return Boolean(mine?.matches.some((m) => m.addr === x.to));
      if (x.kind === "join") return Boolean(teamsPeople?.includes(x.addr));
      return false;
    });
    if (r.confirmed) msg("confirmed on chain");
  };

  // ------------------------------------------------------------ drawing
  const drawAll = () => { status(); drawGraph(); drawPerson(); drawTeams(); };

  const pendingEdges = () => queue.items.filter((x) => x.kind === "set" && x.weight !== 0).map((x) => ({ a: x.addr, b: x.to, w: x.weight, kind: "pending" }));

  function drawGraph() {
    const g = $("[data-graph]");
    // A phone gets a portrait frame with larger marks, so a label stays
    // readable once the frame is scaled down to the screen.
    const narrow = (g.clientWidth || GW) < 560;
    const W = narrow ? 600 : GW, H = narrow ? 780 : GH, R = narrow ? 26 : 17;
    if (narrow !== frameNarrow) { positions = new Map(); frameNarrow = narrow; }
    g.setAttribute?.("viewBox", `0 0 ${W} ${H}`);
    g.classList.toggle("narrow", narrow);
    if (!snap) {
      g.innerHTML = `<text x="${W / 2}" y="${H / 2}" class="g-empty" text-anchor="middle">${reads ? (fails ? "onyx-1 is not answering yet, retrying…" : "reading onyx-1…") : "switch to onyx to see the live web"}</text>`;
      $("[data-legend]").innerHTML = "";
      return;
    }
    const me = wallet.current()?.address;
    const ids = [...snap.people.keys()];
    const extra = pendingEdges().filter((e) => snap.people.has(e.b));
    if (me && extra.length && !snap.people.has(me)) ids.push(me);
    const cl = clusterSlots(snap.people);
    const edges = [...snap.edges, ...extra.filter((e) => ids.includes(e.a))];
    positions = layout(ids, edges, { width: W, height: H, margin: narrow ? 95 : 60, prev: positions, cluster: (a) => (cl.slot(snap.people.get(a)?.cluster) >= 0 ? snap.people.get(a).cluster : "") });
    const P = (a) => positions.get(a);
    const width = (e) => (e.kind === "match" ? 9 : e.kind === "mutual" ? 2 + e.w / 22 : 2);
    const edgeSvg = edges.filter((e) => P(e.a) && P(e.b)).map((e) => {
      const a = P(e.a), b = P(e.b);
      const dx = b.x - a.x, dy = b.y - a.y, d = Math.hypot(dx, dy) || 1;
      const end = e.kind === "one" || e.kind === "pending" ? R + 5 : 0;
      const hl = selected && (e.a === selected || e.b === selected) ? " hl" : "";
      return `<line x1="${a.x.toFixed(1)}" y1="${a.y.toFixed(1)}" x2="${(b.x - (dx / d) * end).toFixed(1)}" y2="${(b.y - (dy / d) * end).toFixed(1)}" class="e e-${e.kind}${hl}" stroke-width="${width(e).toFixed(1)}"${end ? ' marker-end="url(#g-arr)"' : ""}><title>${esc(e.kind === "one" ? `${short(e.a)} → ${short(e.b)}: ${e.w}, not returned` : e.kind === "pending" ? `pending: ${e.w}` : `${short(e.a)} ↔ ${short(e.b)}: mutual ${e.w}${e.kind === "match" ? ", matched" : ""}`)}</title></line>`;
    }).join("");
    const nodeSvg = ids.map((a) => {
      const p = P(a), person = snap.people.get(a);
      const slot = person ? cl.slot(person.cluster) : -1;
      const cls = `n${a === selected ? " sel" : ""}${a === me ? " me" : ""}${person ? "" : " pending"}`;
      const tip = person?.profile?.interests?.length ? ` · ${person.profile.interests.join(", ")}` : "";
      return `<g class="${cls}" data-addr="${a}" tabindex="0" role="button" aria-label="${esc(short(a))}" transform="translate(${p.x.toFixed(1)} ${p.y.toFixed(1)})">
        <circle r="${a === me ? R + 3 : R}" class="node ${slot >= 0 ? "c" + slot : "cn"}"/>${a === me ? `<circle r="${R + 9}" class="me-ring"/>` : ""}
        <text y="${R + (narrow ? 32 : 26)}" text-anchor="middle" class="g-label">${a === me ? "you" : esc(short(a))}</text><title>${esc(a + tip)}</title></g>`;
    }).join("");
    g.innerHTML = `<defs><marker id="g-arr" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="6" markerHeight="6" orient="auto"><path d="M0 0L10 5L0 10z" class="g-arrow"/></marker></defs>${edgeSvg}${nodeSvg}`;
    const counts = cl.labels.slice(0, 8).map((l, i) => `<span><i class="sw c${i}"></i>cluster ${esc(short(l))} · ${cl.size.get(l)}</span>`).join("");
    $("[data-legend]").innerHTML = `${counts}<span><i class="sw cn"></i>alone</span>
      <span><i class="ln ln-mutual"></i>mutual (thicker = stronger)</span><span><i class="ln ln-match"></i>match</span>
      <span><i class="ln ln-one"></i>one-sided</span><span class="muted">vetoes are never drawn</span>`;
  }

  // A person the crawl did not load (a partial read) is named, not drawn: say so.
  const personLink = (a) => `<button class="linkish" data-pick="${a}">${esc(short(a))}</button>${snap && !snap.people.has(a) ? ' <span class="muted small">not loaded</span>' : ""}`;

  function drawPerson() {
    const box = $("[data-person]");
    const me = wallet.current()?.address;
    if (!selected) {
      box.innerHTML = `<h3>Pick someone</h3><p class="muted">Click a person in the web for their profile, cluster, ties, suggestions and matches.${me ? "" : " Connect (top right) to act as yourself."}</p>
        ${me && snap?.people.has(me) ? `<button data-pick="${me}">Show me</button>` : ""}`;
      return;
    }
    const p = snap?.people.get(selected);
    const cl = snap ? clusterSlots(snap.people) : null;
    const slot = p && cl ? cl.slot(p.cluster) : -1;
    const mine = me && snap?.people.get(me);
    const myW = mine?.declared.find((d) => d.addr === selected)?.weight;
    const pend = queue.items.filter((x) => x.to === selected);
    let html = `<h3><i class="sw ${slot >= 0 ? "c" + slot : "cn"}"></i> ${selected === me ? "You" : esc(short(selected))}</h3>
      <p class="mono small">${esc(selected)}</p>`;
    if (!p) html += '<p class="muted">Not read yet.</p>';
    else {
      const size = cl.size.get(p.cluster) || 1;
      html += `<p>${size < 2 ? "In no cluster yet" : `Cluster ${p.cluster === selected ? "named after them" : `of ${personLink(p.cluster)}`} · ${size} people`}</p>`;
      if (p.profile.interests.length || p.profile.bio) {
        html += `<p>${p.profile.interests.map((i) => `<span class="tag">${esc(i)}</span>`).join(" ")}</p>${p.profile.bio ? `<p class="muted">“${esc(p.profile.bio)}”</p>` : ""}`;
      }
      const list = (title, items, fmt) => `<h4>${title}</h4>${items.length ? `<ul class="plain">${items.map(fmt).join("")}</ul>` : '<p class="muted">none</p>'}`;
      html += list("Mutual ties", p.people, (x) => `<li>${personLink(x.addr)} <b>${x.mutual}</b></li>`);
      html += list("Matches", p.matches, (x) => `<li>${personLink(x.addr)} <b>${x.score}</b></li>`);
      html += list("May like", p.suggest, (x) => `<li>${personLink(x.addr)} score <b>${x.score}</b> via ${x.via}</li>`);
    }
    if (me && selected !== me) {
      html += `<h4>You and ${esc(short(selected))}</h4>
        <p class="muted">${myW === undefined ? "You declared nothing yet." : `You declared ${myW}.`}${pend.length ? ` <span class="pending-chip">${pend.length} pending</span>` : ""}</p>
        <form class="act" data-set>
          <input type="range" name="w" min="-100" max="100" step="5" value="${myW ?? 50}" aria-label="weight">
          <output data-w>${myW ?? 50}</output>
          <button>Set affinity</button>
        </form>
        <button data-propose>💞 Propose a match</button>`;
    } else if (!me) html += '<p class="muted">Connect to set an affinity or propose.</p>';
    box.innerHTML = html;
  }

  function drawTeams() {
    const me = wallet.current()?.address;
    const cl = snap ? clusterSlots(snap.people) : null;
    const chip = (a) => {
      const p = snap?.people.get(a);
      const slot = p && cl ? cl.slot(p.cluster) : -1;
      return `<span class="who"><i class="sw ${slot >= 0 ? "c" + slot : "cn"}"></i>${a === me ? "you" : esc(short(a))}${p?.profile.interests.length ? ` <span class="muted">${esc(p.profile.interests.slice(0, 2).join(", "))}</span>` : ""}</span>`;
    };
    const joinedPending = queue.items.some((x) => x.kind === "join");
    const inIt = me && teamsPeople?.includes(me);
    let t = `<h3>Hackathon teams <a class="small" href="https://onyx.testnets.gno.land${LIVE.teams.replace(/^gno\.land/, "")}" target="_blank" rel="noopener">realm ↗</a></h3>
      <p class="muted">A child graph over <code>hackathon:</code> that reads generation 1 live. Teams of about 4 (rule C): a match or a mutual tie of 50 or more always sits together, even if that leaves a team short; weaker ties only decide who fills a seat; nobody sits with someone they keep away.</p>`;
    if (!teams) t += `<p class="muted">${reads ? "reading…" : "on onyx-1"}</p>`;
    else {
      t += `<p>${teamsPeople.length} of 32 places taken. ${inIt ? "You are in." : joinedPending ? '<span class="pending-chip">joining…</span>' : `<button data-join ${me ? "" : "disabled"}>Join the hackathon</button>`}</p>`;
      t += teams.length ? `<ol class="teams">${teams.map((tm) => `<li><div class="team-members">${tm.members.map(chip).join("")}</div><span class="muted">cohesion ${tm.cohesion}${tm.matched ? ` · ${tm.matched} matched` : ""}</span></li>`).join("")}</ol>` : '<p class="muted">Nobody has joined yet.</p>';
    }
    $("[data-teams]").innerHTML = t;

    let e = `<h3>Events <a class="small" href="https://onyx.testnets.gno.land${LIVE.events.replace(/^gno\.land/, "")}" target="_blank" rel="noopener">realm ↗</a></h3>
      <p class="muted">One <code>event:&lt;id&gt;:</code> scope per event. Intros are people two mutual hops away, among attendees only.</p>`;
    if (!events) e += `<p class="muted">${reads ? "reading…" : "on onyx-1"}</p>`;
    else if (!events.length) e += '<p class="muted">No event yet.</p>';
    else {
      e += events.slice(0, 4).map((ev) => {
        const d = eventDetail.get(ev.id) || { attendees: [], intros: [] };
        return `<div class="event"><strong>${esc(ev.title || ev.id)}</strong> <span class="muted">${esc(ev.id)} · ${ev.attendees} attending</span>
          <div class="team-members">${d.attendees.map(chip).join("")}</div>
          ${d.intros.length ? `<p class="small">Intros for you: ${d.intros.map((x) => `${chip(x.addr)} <b>${x.score}</b>`).join(" ")}</p>` : ""}</div>`;
      }).join("");
    }
    $("[data-events]").innerHTML = e;
  }

  // ------------------------------------------------------------ acting
  async function act(kind, to, weight) {
    const spec = {
      set: [LIVE.gen1, "Set", ["", to, String(weight)]],
      propose: [LIVE.gen1, "Propose", ["", to]],
      join: [LIVE.teams, "Join", []],
    }[kind];
    msg("waiting for the wallet…");
    let item = null;
    try {
      const tx = await callPath(spec[0], spec[1], spec[2], {
        onSubmit: () => {
          // Only with a web read and an address to attribute it to: a pending
          // change no refresh could reconcile is worse than none.
          const me = wallet.current()?.address;
          if (!snap || !me) return;
          item = queue.add({ kind, addr: me, to, weight });
          drawAll();
        },
      });
      msg(wallet.describe(tx));
      if (!tx?.simulated) nextAt = Math.min(nextAt, Date.now() + 8000);
    } catch (e) {
      if (item) { queue.remove(item); drawAll(); }
      msg(e.message);
    }
  }

  // ------------------------------------------------------------ events
  const pick = (ev) => {
    const t = ev.target?.closest?.("[data-addr], [data-pick]");
    if (!t) return;
    selected = t.dataset.addr || t.dataset.pick;
    drawGraph(); drawPerson();
  };
  $("[data-graph]").addEventListener("click", pick);
  $("[data-graph]").addEventListener("keydown", (ev) => { if (ev.key === "Enter" || ev.key === " ") pick(ev); });
  // The panels are redrawn on every refresh: their controls are handled
  // here, once, by delegation, never bound per draw.
  $("[data-person]").addEventListener("click", (ev) => {
    if (ev.target?.closest?.("[data-propose]")) { act("propose", selected); return; }
    pick(ev);
  });
  $("[data-person]").addEventListener("input", (ev) => {
    if (ev.target?.name === "w") $("[data-person]").querySelector("[data-w]").textContent = ev.target.value;
  });
  $("[data-person]").addEventListener("submit", (ev) => {
    const f = ev.target?.closest?.("[data-set]");
    if (!f) return;
    ev.preventDefault?.();
    act("set", selected, Number(f.elements.w.value));
  });
  $("[data-teams]").addEventListener("click", (ev) => { if (ev.target?.closest?.("[data-join]")) act("join"); });
  $("[data-lookup]").addEventListener("submit", (ev) => {
    ev.preventDefault?.();
    const a = String(ev.target?.elements?.addr?.value || $("[data-lookup]").elements?.addr?.value || "").trim();
    if (!isAddress(a)) { msg("not an address: g1 followed by 38 characters"); return; }
    extraSeeds.add(a);
    selected = a;
    refresh();
  });

  // One timer: it refreshes when the next read is due, which is 45 s after a
  // good read and longer after each failed one, and keeps the status line's
  // ages current in between.
  const tick = () => {
    if (reads && tab !== "story" && !busy && Date.now() >= nextAt) refresh();
    else status();
  };
  status();
  drawAll();
  const timer = setInterval(tick, 5000);
  return () => {
    clearInterval(timer);
    globalThis.document?.removeEventListener("keydown", onKey);
    globalThis.document?.removeEventListener("fullscreenchange", onFullscreen);
    globalThis.document?.body.classList.remove("presenting");
  };
}
