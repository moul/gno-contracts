// The dashboard: one page, hash-routed, no build step.
//   #/                       the list: featured dapps, then every realm
//   #/r/<path>[:<args>]      one realm: its custom page if it has one, then
//                            Render, Functions, Source

import { Client, NETWORKS, goLiteral, isRealmParam } from "./lib/gno.js";
import { render as renderMD, makeLinker } from "./lib/md.js";
import * as wallet from "./lib/wallet.js";
import * as identity from "./lib/identity.js";
import { FEATURED } from "./apps/index.js";

const CATALOG = "https://raw.githubusercontent.com/moul/gno-contracts/main/contracts.json";
const REPO = "https://github.com/moul/gno-contracts/tree/main/";

const main = document.querySelector("main");
const netSelect = document.querySelector("#net");
const connectBtn = document.querySelector("#connect");
const dryBtn = document.querySelector("#dryrun");

let net = new URLSearchParams(location.search).get("net") || localStorage.getItem("net") || "mainnet";
if (!NETWORKS[net]) net = "mainnet";
let client = new Client(net);
let unmount = null;
let catalog = null;

const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
const h = (html) => Object.assign(document.createElement("div"), { innerHTML: html }).firstElementChild;
const short = (p) => p.replace(/^gno\.land/, "");
const LIVE = '<span class="live" title="A custom interactive app: try it">⚡ live app</span>';
const CUSTOM = new Set(FEATURED.filter((a) => a.module || a.href).map((a) => a.path));

for (const name of Object.keys(NETWORKS)) netSelect.add(new Option(`${name} (${NETWORKS[name].chainId})`, name));
netSelect.value = net;
netSelect.addEventListener("change", () => {
  net = netSelect.value;
  localStorage.setItem("net", net);
  client = new Client(net);
  route();
});

// One Connect button: it opens the modal that picks Adena or a typed address,
// and shows who the page acts for. Next to it, the dry-run switch.
const drawHeader = (id = identity.get()) => {
  connectBtn.textContent = id ? `${identity.label(id)} · ${id.mode === "adena" ? "Adena" : "gnokey CLI"}` : "Connect";
  connectBtn.classList.toggle("on", Boolean(id));
  dryBtn.setAttribute("aria-pressed", String(identity.dryRun()));
  document.body.classList.toggle("dryrun", identity.dryRun());
};
connectBtn.addEventListener("click", () => identity.open());
dryBtn.addEventListener("click", () => identity.setDryRun(!identity.dryRun()));
identity.onChange(drawHeader);
drawHeader();

async function loadCatalog() {
  if (catalog) return catalog;
  try {
    const res = await fetch(CATALOG);
    catalog = (await res.json()).contracts.filter((c) => c.kind === "r" && !c.superseded && !c.draft);
  } catch {
    catalog = [];
  }
  return catalog;
}

const live = (c) => net === "local" || c.published?.[net]?.uploaded;

// ---------------------------------------------------------------- list

async function viewHome() {
  main.innerHTML = `
    <section><h2>Featured</h2>
      <p class="muted">${LIVE} marks a custom interactive app: live data, buttons wired to your wallet or to gnokey. Turn on 🧪 dry run to see what a transaction would do without sending it. The rest open in the generic view.</p>
      <div class="grid" id="featured"></div></section>
    <section>
      <h2>Every realm <span class="muted" id="count"></span></h2>
      <input id="filter" placeholder="filter: counter, x/daily, amm…" autocomplete="off">
      <ul class="catalog" id="all"></ul>
    </section>`;

  const byPath = new Map((await loadCatalog()).map((c) => [c.pkgpath, c]));
  for (const app of FEATURED) {
    const c = byPath.get(app.path);
    const off = !app.href && c && !live(c);
    // An app live on other networks only links there (`?net=` wins on load).
    const elsewhere = app.onchain && !app.onchain[net] ? Object.keys(app.onchain)[0] : "";
    const href = app.href || `${elsewhere ? `?net=${elsewhere}` : ""}#${short(app.path)}`;
    main.querySelector("#featured").append(h(`
      <a class="card${app.module || app.href ? " app" : ""}${off ? " off" : ""}" href="${href}">
        <div><strong>${esc(app.title)}</strong>${app.module || app.href ? ` ${LIVE}` : ""}</div>
        <span class="muted">${esc(app.blurb || c?.description || "")}</span>
        <code>${esc(short(app.path))}</code>
        ${off ? `<span class="tag warn">not on ${net}</span>` : ""}${elsewhere ? `<span class="tag">on ${esc(elsewhere)}</span>` : ""}
      </a>`));
  }

  const list = main.querySelector("#all");
  const draw = (q) => {
    const rows = [...byPath.values()].filter((c) => live(c) && c.pkgpath.includes(q))
      .sort((a, b) => CUSTOM.has(b.pkgpath) - CUSTOM.has(a.pkgpath));
    main.querySelector("#count").textContent = `${rows.length} on ${net}`;
    list.innerHTML = rows.map((c) =>
      `<li><a href="#${short(c.pkgpath)}">${esc(short(c.pkgpath))}</a>${CUSTOM.has(c.pkgpath) ? ` ${LIVE}` : ""} <span class="muted">${esc(c.description || "")}</span></li>`).join("");
  };
  main.querySelector("#filter").addEventListener("input", (e) => draw(e.target.value.trim()));
  draw("");
}

// ---------------------------------------------------------------- one realm

async function viewRealm(route) {
  const [p, ...rest] = route.split(":");
  const pkgpath = "gno.land" + p;
  const args = decodeURIComponent(rest.join(":"));
  const app = FEATURED.find((a) => a.path === pkgpath);
  const web = NETWORKS[net].web;
  const entry = (await loadCatalog()).find((c) => c.pkgpath === pkgpath);
  // Where this package actually is on THIS chain. A namespace is the signer's
  // own address or a name that signer owns, so a chain where @moul's key does
  // not own `moul` takes the upload under the publisher's address instead:
  // gno.land/p/moul/once/v0 is gno.land/p/g1magld5…/once/v0 on onyx. The
  // canonical path stays the identity, in the URL and against the catalog;
  // every call to the chain goes to `onchain` or it asks about a path that is
  // not there.
  // A featured app may name its live path per network itself (`onchain`), for
  // a package the catalog on main does not list yet (affinity, live on onyx).
  const onchain = app?.onchain?.[net] || entry?.published?.[net]?.path || pkgpath;
  const moved = onchain !== pkgpath;

  main.innerHTML = `
    <nav class="crumbs"><a href="#/">← all dapps</a>
      <code>${esc(short(pkgpath))}${args ? ":" + esc(args) : ""}</code>
      <a href="${web}${short(onchain)}${args ? ":" + esc(args) : ""}" target="_blank" rel="noopener">gnoweb ↗</a>
      ${entry ? `<a href="${REPO}${esc(entry.dir)}" target="_blank" rel="noopener">repo ↗</a>` : ""}
      ${moved ? `<span class="tag" title="published under the publisher's own address: ${esc(onchain)}">at ${esc(short(onchain).split("/")[2] || "")} on ${esc(net)}</span>` : ""}
    </nav>
    ${app?.module ? '<section class="custom" id="custom"></section><div id="sim-slot"></div><h3 class="realm-head">The realm itself, as the chain renders it</h3>' : ""}
    <div class="tabs"><button data-tab="render" class="on">Render</button><button data-tab="funcs">Functions</button><button data-tab="source">Source</button></div>
    <section id="pane"></section>`;

  if (app?.module) {
    const mod = await import(`./apps/${app.module}.js`);
    unmount = mod.mount(main.querySelector("#custom"), {
      client, net, path: onchain,
      wallet,
      call: (func, a = [], opts = {}) => {
        // The third argument used to be the amount to send. A string there now
        // would be read as `"100ugnot".send`, undefined, and go out with no coins.
        if (typeof opts === "string") throw new Error("call(func, args, { send, onSubmit }): pass the amount as { send }");
        return wallet.call(net, onchain, func, a, opts.send || "", { slot: main.querySelector("#sim-slot"), onSubmit: opts.onSubmit });
      },
      // callPath is call for an app that drives several realms.
      callPath: (pkgPath, func, a = [], opts = {}) =>
        wallet.call(net, pkgPath, func, a, opts.send || "", { slot: main.querySelector("#sim-slot"), onSubmit: opts.onSubmit }),
    });
  }

  const pane = main.querySelector("#pane");
  const tabs = { render: () => paneRender(pane, onchain, args), funcs: () => paneFuncs(pane, onchain), source: () => paneSource(pane, onchain) };
  main.querySelectorAll(".tabs button").forEach((b) => b.addEventListener("click", () => {
    main.querySelectorAll(".tabs button").forEach((x) => x.classList.toggle("on", x === b));
    tabs[b.dataset.tab]();
  }));
  tabs.render();
}

async function paneRender(pane, pkgpath, args) {
  pane.innerHTML = '<p class="muted">rendering…</p>';
  try {
    const md = await client.render(pkgpath, args);
    pane.innerHTML = `<article class="md">${renderMD(md, makeLinker(pkgpath, NETWORKS[net].web))}</article>`;
  } catch (e) {
    pane.innerHTML = `<p class="err">${esc(e.message)}</p>`;
  }
}

async function paneFuncs(pane, pkgpath) {
  pane.innerHTML = '<p class="muted">loading…</p>';
  let funcs;
  try {
    funcs = (await client.funcs(pkgpath)).filter((f) => f.FuncName !== "Render");
  } catch (e) {
    pane.innerHTML = `<p class="err">${esc(e.message)}</p>`;
    return;
  }
  pane.innerHTML = funcs.length ? "" : '<p class="muted">no exported function</p>';
  for (const f of funcs) {
    const params = f.Params || [];
    const crossing = params.length > 0 && isRealmParam(params[0]);
    const inputs = params.filter((x) => !isRealmParam(x));
    const results = (f.Results || []).map((r) => r.Type).join(", ");
    const form = h(`
      <form class="func">
        <div><strong>${esc(f.FuncName)}</strong>(${inputs.map((x) => `${esc(x.Name)} <span class="muted">${esc(x.Type.replace(".uverse.", ""))}</span>`).join(", ")})
          ${results ? `<span class="muted">→ ${esc(results)}</span>` : ""} ${crossing ? '<span class="tag">tx</span>' : '<span class="tag">read</span>'}</div>
        <div class="row">${inputs.map((x) => `<input name="${esc(x.Name)}" placeholder="${esc(x.Name)}">`).join("")}
          ${crossing ? '<button class="txbtn">Send tx</button>' : "<button>Query</button>"}</div>
        <pre class="out" hidden></pre>
        <div class="sim-slot"></div>
      </form>`);
    form.addEventListener("submit", async (ev) => {
      ev.preventDefault();
      const out = form.querySelector(".out");
      out.hidden = false;
      out.textContent = "…";
      const values = inputs.map((x) => form.elements[x.Name].value);
      try {
        if (crossing) {
          const tx = await wallet.call(net, pkgpath, f.FuncName, values, "", { slot: form.querySelector(".sim-slot") });
          if (tx.simulated) out.hidden = true;
          else out.textContent = tx.manual ? "sent with gnokey" : `included at height ${tx.height}\nhash ${tx.hash}`;
        } else {
          const lits = inputs.map((x, i) => goLiteral(values[i], x.Type.replace(".uverse.", "")));
          out.textContent = await client.eval(pkgpath, `${f.FuncName}(${lits.join(", ")})`);
        }
      } catch (e) {
        out.textContent = e.message;
      }
    });
    pane.append(form);
  }
}

async function paneSource(pane, pkgpath) {
  pane.innerHTML = '<p class="muted">loading…</p>';
  try {
    // Every file on one page, in reading order: code, then tests, then the rest.
    const rank = (f) => (f.endsWith("_test.gno") ? 1 : f.endsWith(".gno") ? 0 : 2);
    const files = (await client.file(pkgpath)).split("\n").filter(Boolean)
      .sort((a, b) => rank(a) - rank(b) || a.localeCompare(b));
    const bodies = await Promise.all(files.map((f) => client.file(`${pkgpath}/${f}`)));
    pane.innerHTML = files.map((f, i) => `
      <section class="file"><h3 id="src-${esc(f)}">${esc(f)} <span class="muted">${bodies[i].split("\n").length} lines</span></h3>
      <pre class="src">${esc(bodies[i])}</pre></section>`).join("");
  } catch (e) {
    pane.innerHTML = `<p class="err">${esc(e.message)}</p>`;
  }
}

// ---------------------------------------------------------------- router

function route() {
  if (unmount) unmount();
  unmount = null;
  const hash = decodeURI(location.hash.slice(1)) || "/";
  window.scrollTo(0, 0);
  if (/^\/[rp]\//.test(hash)) viewRealm(hash);
  else viewHome();
}

window.addEventListener("hashchange", route);
route();
