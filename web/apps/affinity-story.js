// The affinity app's story mode: seven steps a presenter clicks through on a
// projector. Each is a title, one lead sentence, at most three points and an
// inline SVG drawn with the page's own colours (CSS variables), so it reads
// in light and dark and from the back of a room: 960 x 540, no text under
// 20 px in that frame.

const W = 960, H = 540;
const svg = (body, label) =>
  `<svg class="story-svg" viewBox="0 0 ${W} ${H}" role="img" aria-label="${label}" xmlns="http://www.w3.org/2000/svg">
    <defs>
      <marker id="arr" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="18" markerHeight="18" markerUnits="userSpaceOnUse" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" class="s-fill-ink"/></marker>
      <marker id="arr-acc" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="18" markerHeight="18" markerUnits="userSpaceOnUse" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" class="s-fill-acc"/></marker>
      <marker id="arr-warn" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="18" markerHeight="18" markerUnits="userSpaceOnUse" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" class="s-fill-warn"/></marker>
      <marker id="arr-mut" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="18" markerHeight="18" markerUnits="userSpaceOnUse" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" class="s-fill-mut"/></marker>
    </defs>${body}</svg>`;

// Light fills (neutral, yellow) take dark letters, the rest white ones.
const LIGHT = new Set(["cn", "c3"]);
const person = (x, y, label, cls = "c0", r = 30) =>
  `<g><circle cx="${x}" cy="${y}" r="${r}" class="node ${cls}"/><text x="${x}" y="${y + 8}" class="s-node-label${LIGHT.has(cls) ? " on-light" : ""}" text-anchor="middle">${label}</text></g>`;
const text = (x, y, s, cls = "s-text", anchor = "middle") => `<text x="${x}" y="${y}" class="${cls}" text-anchor="${anchor}">${s}</text>`;
const line = (x1, y1, x2, y2, cls = "s-edge", marker = "") =>
  `<line x1="${x1}" y1="${y1}" x2="${x2}" y2="${y2}" class="${cls}"${marker ? ` marker-end="url(#${marker})"` : ""}/>`;
const box = (x, y, w, h, label, cls = "s-box", sub = "") =>
  `<g><rect x="${x}" y="${y}" width="${w}" height="${h}" rx="12" class="${cls}"/>${text(x + w / 2, y + (sub ? h / 2 - 4 : h / 2 + 8), label, "s-box-label")}${sub ? text(x + w / 2, y + h / 2 + 24, sub, "s-small") : ""}</g>`;

// A dot travelling a path, the lineage diagram's motion. Left out when the
// visitor asked for reduced motion: the arrows alone still say it.
const mover = (d, dur, cls = "s-fill-acc", motion = true, begin = "0s") =>
  motion ? `<circle r="9" class="${cls}" visibility="hidden"><set attributeName="visibility" to="visible" begin="${begin}"/><animateMotion dur="${dur}" begin="${begin}" repeatCount="indefinite" path="${d}"/></circle>` : "";

export const STEPS = [
  {
    title: "Trust graphs fail",
    lead: "Vouching asks people to stake their reputation on others, and the web inherits every weak link.",
    points: ["A vouch is transitive: Alice pays for Dave's lie", "Sybils vouch for each other at no cost", "A follow looks like an endorsement, even one-sided"],
    svg: () => svg(`
      ${text(250, 60, "a chain of vouches", "s-head")}
      ${line(110, 200, 190, 200, "s-edge", "arr")}${line(250, 200, 330, 200, "s-edge", "arr")}${line(390, 200, 450, 200, "s-edge s-warn-stroke", "arr-warn")}
      ${person(80, 200, "A", "c0")}${person(220, 200, "B", "c0")}${person(360, 200, "C", "c0")}${person(480, 200, "D", "cw")}
      ${text(480, 270, "D lies", "s-warn")}
      ${text(250, 330, "A, B and C all lose", "s-text")}
      ${text(740, 60, "a sybil ring", "s-head")}
      ${[0, 1, 2, 3, 4, 5].map((i) => { const a = (i / 6) * Math.PI * 2, b = ((i + 1) / 6) * Math.PI * 2; return line(740 + Math.cos(a) * 110, 230 + Math.sin(a) * 110, 740 + Math.cos(b) * 110, 230 + Math.sin(b) * 110, "s-edge s-mut-stroke", "arr-mut"); }).join("")}
      ${[0, 1, 2, 3, 4, 5].map((i) => { const a = (i / 6) * Math.PI * 2; return person(740 + Math.cos(a) * 110, 230 + Math.sin(a) * 110, "s", "cn", 24); }).join("")}
      ${text(740, 400, "every one “vouched for”", "s-text")}
      ${text(480, 490, "nobody should have to vouch for anybody", "s-head")}`, "A chain of vouches where one liar costs everyone, and a sybil ring vouching for itself"),
  },
  {
    title: "Affinity, and only what is mutual counts",
    lead: "Everybody says how they feel about somebody, from -100 to 100. Nothing is at stake, and only reciprocity moves anything.",
    points: ["mutual(a, b) = min of the two weights, when both are positive", "a one-sided crush surfaces nobody: that is the anti-spam", "a negative weight keeps somebody away, both ways"],
    svg: () => svg(`
      ${person(110, 110, "A", "c0")}${person(390, 110, "B", "c0")}
      <path d="M140 95 Q250 50 360 95" class="s-edge s-thick" marker-end="url(#arr)"/><path d="M360 125 Q250 170 140 125" class="s-edge s-thick" marker-end="url(#arr)"/>
      ${text(250, 58, "90", "s-num")}${text(250, 190, "85", "s-num")}
      ${text(680, 125, "mutual = 85", "s-big s-acc")}
      ${person(110, 290, "A", "c0")}${person(390, 290, "C", "cn")}
      ${line(140, 290, 356, 290, "s-edge s-dash", "arr")}${text(250, 275, "60", "s-num")}
      ${text(680, 305, "mutual = 0", "s-big")}
      ${person(110, 450, "D", "cn")}${person(390, 450, "A", "c0")}
      ${line(140, 450, 356, 450, "s-edge s-warn-stroke", "arr-warn")}${text(250, 435, "-50", "s-num s-warn")}
      ${text(250, 498, "keeps away", "s-warn")}
      ${text(680, 465, "veto, hidden", "s-big s-warn")}`, "Two people at 90 and 85 are mutual at 85; a one-sided 60 counts for nothing; a -50 keeps them apart"),
  },
  {
    title: "Matching: not Gale-Shapley",
    lead: "Gale-Shapley needs two sides, one partner each, full lists and one global run. A social network has none of those.",
    points: ["Propose is accepted when both have a free slot, or a weakest match it beats", "k = 8 slots each, O(k) per transaction, four rows touched", "it cannot cycle: every accept replaces a strictly weaker edge"],
    svg: () => svg(`
      ${text(230, 50, "Gale-Shapley", "s-head")}
      ${[0, 1, 2, 3].map((i) => person(100, 120 + i * 95, "m" + (i + 1), "c0", 24)).join("")}
      ${[0, 1, 2, 3].map((i) => person(360, 120 + i * 95, "w" + (i + 1), "c1", 24)).join("")}
      ${[[0, 1], [1, 0], [2, 3], [3, 2]].map(([a, b]) => line(126, 120 + a * 95, 334, 120 + b * 95, "s-edge")).join("")}
      ${text(230, 520, "two sides, one run, one partner", "s-small")}
      <line x1="480" y1="70" x2="480" y2="500" class="s-rule"/>
      ${text(730, 50, "incremental, k slots", "s-head")}
      ${person(730, 280, "A", "c0", 38)}
      ${[90, 85, 80, 75, 65, 20, 60, 55].map((v, i) => { const a = (i / 8) * Math.PI * 2 - Math.PI / 2; const x = 730 + Math.cos(a) * 165, y = 280 + Math.sin(a) * 165; const weak = v === 20; return `${line(730 + Math.cos(a) * 40, 280 + Math.sin(a) * 40, x - Math.cos(a) * 24, y - Math.sin(a) * 24, weak ? "s-edge s-warn-stroke" : "s-edge s-thick")}${person(x, y, String(v), weak ? "cw" : "c2", 24)}${weak ? text(x - 34, y + 8, "✕", "s-warn") : ""}`; }).join("")}
      ${person(522, 452, "70", "c3", 30)}
      <path d="M548 436 Q572 424 586 414" class="s-edge s-acc-stroke s-thick" marker-end="url(#arr-acc)"/>
      ${text(700, 520, "a new 70 bumps the weakest (20)", "s-small")}`, "Gale-Shapley on a bipartite market beside a person with eight match slots, where a stronger proposal displaces the weakest"),
  },
  {
    title: "Clusters, with decay",
    lead: "Each person carries a cluster label, recomputed when they or their ties change, and old ties fade.",
    points: ["a local modularity move: join the label your strongest ties pull toward", "an edge counts 2^(-age / half-life): 90 days here, a week for a hackathon", "measured: when people move on, decay lifts agreement with the true communities from 62 to 94 (NMI)"],
    svg: () => {
      const groups = [
        { cx: 220, cy: 190, cls: "c0", n: 5 },
        { cx: 700, cy: 170, cls: "c1", n: 4 },
        { cx: 470, cy: 370, cls: "c2", n: 4 },
      ];
      let body = "";
      const pts = groups.map((g) => Array.from({ length: g.n }, (_, i) => {
        const a = (i / g.n) * Math.PI * 2;
        return { x: g.cx + Math.cos(a) * 85, y: g.cy + Math.sin(a) * 75, cls: g.cls };
      }));
      pts.forEach((ps) => ps.forEach((p, i) => ps.slice(i + 1).forEach((q) => { body += line(p.x, p.y, q.x, q.y, "s-edge s-thick"); })));
      body += `<line x1="${pts[0][0].x}" y1="${pts[0][0].y}" x2="${pts[2][2].x}" y2="${pts[2][2].y}" class="s-edge s-mut-stroke s-dash"/>`;
      body += `<line x1="${pts[1][2].x}" y1="${pts[1][2].y}" x2="${pts[0][0].x}" y2="${pts[0][0].y}" class="s-edge s-mut-stroke s-dash"/>`;
      body += text(470, 125, "old ties, faded", "s-small");
      pts.forEach((ps) => ps.forEach((p) => { body += `<circle cx="${p.x}" cy="${p.y}" r="22" class="node ${p.cls}"/>`; }));
      body += text(480, 525, "weight × 2^(−age / half-life)", "s-num");
      return svg(body, "Three coloured clusters of people, strong recent ties drawn thick and an old tie between clusters faded");
    },
  },
  {
    title: "Private, double opt-in",
    lead: "A crush need not be public. A commitment names nobody, and only the person it is for can read it.",
    points: ["A commits a hash only A and B can compute (X25519 pair key)", "B tries 100 weights, finds it, answers with Reveal: both edges appear", "everybody else sees that A committed, never toward whom"],
    svg: () => svg(`
      ${person(110, 160, "A", "c0", 36)}
      ${box(220, 120, 300, 80, "tag = sha256(…)", "s-box", "on chain, names nobody")}
      ${line(148, 160, 216, 160, "s-edge", "arr")}
      ${person(850, 160, "B", "c1", 36)}
      <path d="M812 175 Q680 260 524 185" class="s-edge s-acc-stroke s-dash" marker-end="url(#arr-acc)"/>
      ${text(690, 262, "only B can recompute it", "s-text s-acc")}
      ${person(480, 360, "C", "cn", 30)}
      ${text(480, 425, "sees: “A committed”", "s-text")}
      <line x1="60" y1="460" x2="900" y2="460" class="s-rule"/>
      ${person(330, 505, "A", "c0", 26)}${person(630, 505, "B", "c1", 26)}
      ${line(358, 498, 600, 498, "s-edge s-acc-stroke s-thick", "arr-acc")}${line(602, 514, 360, 514, "s-edge s-acc-stroke s-thick", "arr-acc")}
      ${text(670, 515, "B reveals: both edges", "s-small", "start")}`, "A stores a hashed commitment; only B can recompute and reveal it, a third person sees only that A committed"),
  },
  {
    title: "Lineage: how the graph upgrades",
    lead: "A public path takes one upload, ever. The data outlives the code through five upgrade paths.",
    points: ["Extend and Follow while v1 lives; Snapshot for a contest in rounds", "Paused: one heir migrates rows in bounded batches", "Frozen: read-only forever, any number of heirs read it"],
    svg: ({ motion = true } = {}) => {
      const v1 = { x: 30, y: 200, w: 260, h: 140 };
      const rows = [
        { y: 40, name: "Extend", target: "gen2 writes through", dir: "in", cls: "c3" },
        { y: 135, name: "Follow", target: "child owns its scope", dir: "out", cls: "c2" },
        { y: 230, name: "Snapshot", target: "a pin per round", dir: "out", cls: "c4" },
        { y: 325, name: "Paused + heir", target: "rows migrate", dir: "move", cls: "c0" },
        { y: 420, name: "Frozen", target: "many heirs read", dir: "out", cls: "c6" },
      ];
      let body = box(v1.x, v1.y, v1.w, v1.h, "gen1 v1", "s-box s-box-main", "the canonical graph");
      rows.forEach((r, i) => {
        const y = r.y + 40, x0 = v1.x + v1.w, x1 = 600;
        const d = r.dir === "in" ? `M${x1} ${y} C 420 ${y}, ${x0 - 60} ${v1.y - 60}, ${x0 - 70} ${v1.y - 4}` : `M${x0} ${v1.y + 70} C 420 ${v1.y + 70}, 460 ${y}, ${x1} ${y}`;
        body += `<path d="${d}" class="s-edge ${r.dir === "move" ? "s-thick" : ""}" marker-end="url(#arr)" fill="none"/>`;
        body += mover(d, r.dir === "move" ? "1.6s" : "2.6s", `node ${r.cls}`, motion, `${i * 0.35}s`);
        if (r.dir === "move") body += mover(d, "1.6s", `node ${r.cls}`, motion, `${0.8 + i * 0.35}s`);
        body += `<g><rect x="610" y="${r.y + 8}" width="330" height="64" rx="12" class="s-box"/><circle cx="638" cy="${r.y + 40}" r="10" class="node ${r.cls}"/>`;
        body += text(658, r.y + 37, r.name, "s-box-label", "start") + text(658, r.y + 62, r.target, "s-small", "start") + "</g>";
      });
      return svg(body, "gen1 v1 in the middle with five upgrade paths: Extend writes into it, Follow and Snapshot read from it, a paused v1 migrates rows to its heir, a frozen v1 is read by many heirs");
    },
  },
  {
    title: "Any realm imports it",
    lead: "Read it, run a scoped copy over it, or succeed it. The examples below are live on onyx-1.",
    points: ["teams: a child graph over hackathon:, ties of 50+ never split (rule C)", "events: event:<id>: scopes, intros among attendees only", "iface: the ABI alone, any Reader, even a foreign one"],
    svg: () => svg(`
      ${box(360, 190, 240, 110, "gen1 v1", "s-box s-box-main", "affinity.Reader")}
      ${box(40, 20, 260, 100, "teams", "s-box", "scope hackathon:")}
      ${box(660, 20, 260, 100, "events", "s-box", "scope event:&lt;id&gt;:")}
      ${box(40, 370, 260, 100, "iface", "s-box", "any Reader")}
      ${box(660, 370, 260, 100, "your realm", "s-box s-box-dash", "one import")}
      ${line(300, 90, 380, 186, "s-edge", "arr")}${line(660, 90, 580, 186, "s-edge", "arr")}
      ${line(300, 400, 380, 304, "s-edge", "arr")}${line(660, 400, 580, 304, "s-edge s-acc-stroke", "arr-acc")}
      ${text(480, 525, "graph.NewChild(\"yours:\", gen1.Reader(), …)", "s-code")}`, "gen1 in the middle, read by the teams, events and iface examples and by your own realm"),
  },
];
