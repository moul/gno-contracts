// The no-wallet path: a modal with the exact gnokey command a transaction
// needs, ready to paste. Gas is never guessed: once the visitor gives their
// address, the call is simulated and the command carries the measured figure.

import { Client, endpointName } from "./gno.js";
import * as identity from "./identity.js";

const GAS_HEADROOM = 1.3; // gas_wanted over measured use; a ceiling, not charged
const FEE_PER_GAS_DEN = 1000; // the ante handler wants gas_fee >= gas_wanted / 1000 ugnot
const FEE_MARGIN = 2; // fee over that floor; still a few thousandths of a GNOT

const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
const sh = (s) => (/^[\w./:@=-]+$/.test(s) ? s : `'${String(s).replace(/'/g, `'\\''`)}'`);

// command is the whole paste. remote is the RPC gnokey talks to; it defaults
// to the network's first one. bin swaps the binary: gnotx takes the same
// flags, but picks the RPC from its own list for -chainid and measures the gas
// itself, so its command carries neither -remote nor -gas-wanted/-gas-fee.
export function command({ net, cfg, pkgPath, func, args, send, key, gasWanted, gasFee, remote, bin = "gnokey" }) {
  const gnotx = bin === GNOTX;
  const lines = [
    `${bin} maketx call`,
    `-pkgpath ${pkgPath}`,
    `-func ${func}`,
    ...args.map((a) => `-args ${sh(a)}`),
    ...(send ? [`-send ${send}`] : []),
    ...(gnotx ? []
      : [gasWanted ? `-gas-wanted ${gasWanted} -gas-fee ${gasFee}ugnot` : "-gas-wanted <measure it: enter your address above> -gas-fee <same>"]),
    `-broadcast -chainid ${cfg.chainId}` + (gnotx ? "" : ` -remote ${remote || cfg.rpcs?.[0] || cfg.rpc}`),
    sh(key || "mykey"),
  ];
  return `# ${net}\n` + lines.join(" \\\n  ");
}

export const GNOTX = "gnotx";
export const GNOTX_REPO = "https://github.com/moul/gnotx";
export const GNOTX_INSTALL = "go install github.com/moul/gnotx@latest";
const TAB_KEY = "gnokey.tab";

// tabs is one command per tab: gnokey on each of the network's RPCs, in the
// network's order so the tabs never shuffle, then gnotx, which names no RPC:
// it knows the chain's list and falls back by itself.
export function tabs(opts, client = new Client(opts.net)) {
  return [
    ...client.endpoints.map((remote) => ({ id: remote, label: endpointName(remote), remote, text: command({ ...opts, remote }) })),
    { id: GNOTX, label: "gnotx", remote: "", text: command({ ...opts, bin: GNOTX }) },
  ];
}

// pick is the tab to show: the one this viewer chose last, else the RPC that
// last answered the page, else the first.
export const pick = (list, chosen, preferred) =>
  (list.find((t) => t.id === chosen) || list.find((t) => t.id === preferred) || list[0]).id;

// copyText is what the copy button puts on the clipboard: the visible
// command without its "# network" header line.
export const copyText = (text) => text.replace(/^# .*\n/, "");

export function savedTab() {
  try { return localStorage.getItem(TAB_KEY); } catch { return null; }
}
export function saveTab(id) {
  try { localStorage.setItem(TAB_KEY, id); } catch { /* storage off: the choice lasts this modal */ }
}

// open shows the modal and resolves when the visitor says they sent it, or
// rejects when they close it.
export function open({ net, cfg, pkgPath, func, args = [], send = "", address = "", key = "", addressLocked = false }) {
  return new Promise((resolve, reject) => {
    const dlg = document.createElement("dialog");
    dlg.className = "modal";
    dlg.innerHTML = `
      <form method="dialog">
        <h3>Send it with gnokey</h3>
        <p class="muted">No wallet needed: paste this into a terminal with
          <a href="https://docs.gno.land/users/interact-with-gnokey" target="_blank" rel="noopener">gnokey</a>.
          ${addressLocked ? "Sign with the address shown below. The seal is bound to this address."
            : "Your address is used to measure the gas by simulating the call."}</p>
        <div class="row">
          <input name="addr" placeholder="your address, g1…" size="44" autocomplete="off" spellcheck="false">
          <input name="key" placeholder="key name" size="10" autocomplete="off" spellcheck="false">
        </div>
        <p class="muted" data-sim></p>
        <div class="cmd-tabs" role="tablist" aria-label="Send with" data-tabs></div>
        <pre data-cmd role="tabpanel" tabindex="0"></pre>
        <p class="muted" data-gnotx hidden>gnotx is a gnokey drop-in with RPC fallback and measured gas, a personal tool, not audited:
          <a class="ext-link" href="${GNOTX_REPO}" target="_blank" rel="noopener">github.com/moul/gnotx</a>, install with
          <code>${GNOTX_INSTALL}</code></p>
        <div class="row">
          <button type="button" data-copy>Copy</button>
          <span class="spacer"></span>
          <button value="cancel">Close</button>
          <button value="sent" class="primary">I sent it, refresh</button>
        </div>
      </form>`;
    document.body.append(dlg);
    const $ = (s) => dlg.querySelector(s);
    const f = dlg.querySelector("form").elements;
    f.addr.value = address;
    f.addr.readOnly = addressLocked;
    f.key.value = key;
    let gas = {};
    // One client for the simulation and the commands: when the simulation
    // falls back to another RPC, the commands follow it.
    const client = new Client(net);

    // The tab ids are fixed for this modal (the network's RPCs, then gnotx),
    // so the buttons are built once and draw only moves the selection.
    let chosen = savedTab();
    let shown = "";
    const list = () => tabs({ net, cfg, pkgPath, func, args, send, key: f.key.value.trim() || f.addr.value.trim(), ...gas }, client);
    const buttons = list().map((t, i) => {
      const b = document.createElement("button");
      b.type = "button";
      b.id = `gnokey-tab-${i}`;
      b.setAttribute("role", "tab");
      b.dataset.tab = t.id;
      b.title = t.id === GNOTX ? "gnotx, a gnokey drop-in with RPC fallback" : `gnokey on ${t.remote}`;
      b.textContent = t.label;
      return b;
    });
    $("[data-tabs]").append(...buttons);
    const draw = () => {
      const all = list();
      const id = pick(all, chosen, client.endpoint);
      for (const b of buttons) {
        const on = b.dataset.tab === id;
        b.setAttribute("aria-selected", String(on));
        b.tabIndex = on ? 0 : -1;
        if (on) $("[data-cmd]").setAttribute("aria-labelledby", b.id);
      }
      if (id !== shown) $("[data-copy]").textContent = "Copy";
      shown = id;
      $("[data-cmd]").textContent = all.find((t) => t.id === id).text;
      $("[data-gnotx]").hidden = id !== GNOTX;
    };
    const choose = (b) => {
      chosen = b.dataset.tab;
      saveTab(chosen);
      draw();
      b.focus();
    };
    $("[data-tabs]").addEventListener("click", (e) => {
      const b = e.target.closest("[role=tab]");
      if (b) choose(b);
    });
    // Arrow keys, Home and End move between tabs (the WAI-ARIA tabs pattern);
    // only the selected tab sits in the Tab order.
    $("[data-tabs]").addEventListener("keydown", (e) => {
      const i = buttons.indexOf(document.activeElement);
      if (i < 0) return;
      const n = buttons.length;
      const to = { ArrowRight: (i + 1) % n, ArrowLeft: (i - 1 + n) % n, Home: 0, End: n - 1 }[e.key];
      if (to === undefined) return;
      e.preventDefault();
      choose(buttons[to]);
    });
    const measure = async () => {
      const addr = f.addr.value.trim();
      gas = {};
      draw();
      if (!/^g1[02-9ac-hj-np-z]{38}$/.test(addr)) { $("[data-sim]").textContent = addr ? "not a g1 address" : ""; return; }
      if (!identity.get()?.address) identity.set("manual", addr);
      if (send) { $("[data-sim]").textContent = "this call sends coins, which this page cannot simulate: size the gas yourself"; return; }
      $("[data-sim]").textContent = "simulating…";
      try {
        const sim = await client.simulate(addr, pkgPath, func, args);
        if (sim.error) throw new Error(sim.error);
        const gasWanted = Math.ceil(sim.gasUsed * GAS_HEADROOM);
        gas = { gasWanted, gasFee: Math.ceil(gasWanted / FEE_PER_GAS_DEN) * FEE_MARGIN };
        $("[data-sim]").innerHTML = `simulated on ${esc(net)}: <b>${sim.gasUsed.toLocaleString()}</b> gas used${sim.data ? `, would return <code>${esc(sim.data)}</code>` : ""}. Fee ${(gas.gasFee / 1e6).toFixed(6).replace(/0+$/, "")} GNOT, plus any storage deposit.`;
      } catch (e) {
        $("[data-sim]").textContent = `simulation failed: ${e.message}` +
          (/does not exist/.test(e.message) ? " (fund this address first: an empty account has nothing to pay the fee with)"
            : /pubkey|public key/i.test(e.message) ? " (an account that never sent a transaction has no public key on chain yet)" : "");
      }
      draw();
    };

    f.addr.addEventListener("input", measure);
    f.key.addEventListener("input", () => { identity.setKey(f.key.value.trim()); draw(); });
    $("[data-copy]").addEventListener("click", async () => {
      await navigator.clipboard.writeText(copyText($("[data-cmd]").textContent));
      $("[data-copy]").textContent = "Copied";
    });
    dlg.addEventListener("close", () => {
      dlg.remove();
      if (dlg.returnValue === "sent") resolve({ manual: true });
      else reject(new Error("cancelled"));
    });
    draw();
    measure();
    dlg.showModal();
  });
}
