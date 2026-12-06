// The no-wallet path: a modal with the exact gnokey command a transaction
// needs, ready to paste. Gas is never guessed: once the visitor gives their
// address, the call is simulated and the command carries the measured figure.

import { Client } from "./gno.js";
import * as identity from "./identity.js";

const GAS_HEADROOM = 1.3; // gas_wanted over measured use; a ceiling, not charged
const FEE_PER_GAS_DEN = 1000; // the ante handler wants gas_fee >= gas_wanted / 1000 ugnot
const FEE_MARGIN = 2; // fee over that floor; still a few thousandths of a GNOT

const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
const sh = (s) => (/^[\w./:@=-]+$/.test(s) ? s : `'${String(s).replace(/'/g, `'\\''`)}'`);

// command is the whole paste. remote is the RPC gnokey talks to; it defaults
// to the network's first one.
export function command({ net, cfg, pkgPath, func, args, send, key, gasWanted, gasFee, remote }) {
  const lines = [
    "gnokey maketx call",
    `-pkgpath ${pkgPath}`,
    `-func ${func}`,
    ...args.map((a) => `-args ${sh(a)}`),
    ...(send ? [`-send ${send}`] : []),
    gasWanted ? `-gas-wanted ${gasWanted} -gas-fee ${gasFee}ugnot` : "-gas-wanted <measure it: enter your address above> -gas-fee <same>",
    `-broadcast -chainid ${cfg.chainId} -remote ${remote || cfg.rpcs?.[0] || cfg.rpc}`,
    sh(key || "mykey"),
  ];
  return `# ${net}\n` + lines.join(" \\\n  ");
}

// remotes orders a network's RPCs for a command: the one that last answered
// this page first (the Client remembers it across reloads), then the others,
// which the modal offers as the way out of a 429.
export function remotes(net, client = new Client(net)) {
  return [client.endpoint, ...client.endpoints.filter((u) => u !== client.endpoint)];
}

// commands is the command on each of remotes(), in that order.
export const commands = (opts, client) => remotes(opts.net, client).map((remote) => ({ remote, text: command({ ...opts, remote }) }));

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
        <pre data-cmd></pre>
        <div data-alt hidden>
          <p class="muted">Rate limited (429)? Use the other RPC:</p>
          <pre data-cmd-alt></pre>
          <div class="row"><button type="button" data-copy-alt>Copy this one</button></div>
        </div>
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

    const draw = () => {
      const [main, alt] = commands({ net, cfg, pkgPath, func, args, send, key: f.key.value.trim() || f.addr.value.trim(), ...gas }, client);
      $("[data-cmd]").textContent = main.text;
      $("[data-alt]").hidden = !alt;
      $("[data-cmd-alt]").textContent = alt ? alt.text : "";
    };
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
      await navigator.clipboard.writeText($("[data-cmd]").textContent.replace(/^# .*\n/, ""));
      $("[data-copy]").textContent = "Copied";
    });
    $("[data-copy-alt]").addEventListener("click", async () => {
      await navigator.clipboard.writeText($("[data-cmd-alt]").textContent.replace(/^# .*\n/, ""));
      $("[data-copy-alt]").textContent = "Copied";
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
