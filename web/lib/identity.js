// Who the page acts for, and the one Connect modal that sets it.
//   adena    the address Adena hands over; writes go through the wallet
//   manual   a saved gnokey address or key name; writes become a CLI command

const adena = () => window.adena;
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
export const ADDR = /^g1[02-9ac-hj-np-z]{38}$/;

// The previous version kept a typed address under gnokey.addr: carry it over.
if (!localStorage.getItem("id.mode") && !localStorage.getItem("gnokey.disconnected") && localStorage.getItem("gnokey.addr")) {
  localStorage.setItem("id.mode", "manual");
  localStorage.setItem("id.addr", localStorage.getItem("gnokey.addr"));
}

const listeners = new Set();
export const onChange = (fn) => listeners.add(fn);
const changed = () => listeners.forEach((fn) => fn(get()));

export function get() {
  const mode = localStorage.getItem("id.mode");
  const address = localStorage.getItem("id.addr") || "";
  const key = localStorage.getItem("gnokey.key") || "";
  return mode && (address || (mode === "manual" && key))
    ? { mode, address, chainId: localStorage.getItem("id.chain") || "", key }
    : null;
}

export function set(mode, address, chainId = "") {
  if (!mode) ["id.mode", "id.addr", "id.chain"].forEach((k) => localStorage.removeItem(k));
  else {
    localStorage.setItem("id.mode", mode);
    localStorage.setItem("id.addr", address);
    localStorage.setItem("id.chain", chainId);
    if (mode === "manual" && address) localStorage.setItem("gnokey.addr", address);
  }
  if (mode) localStorage.removeItem("gnokey.disconnected");
  else localStorage.setItem("gnokey.disconnected", "1");
  changed();
}

export const setKey = (k) => localStorage.setItem("gnokey.key", k);
export const hasAdena = () => Boolean(adena());

export async function connectAdena() {
  if (!adena()) throw new Error("Adena is not installed: https://adena.app");
  await adena().AddEstablish("moul's gno contracts");
  const res = await adena().GetAccount();
  if (res.status !== "success") throw new Error(res.message || "wallet refused");
  set("adena", res.data.address, res.data.chainId);
  return res.data;
}

export const dryRun = () => localStorage.getItem("dryrun") === "1";
export function setDryRun(on) { localStorage.setItem("dryrun", on ? "1" : "0"); changed(); }

export const label = (id) => id.address ? `${id.address.slice(0, 8)}…${id.address.slice(-4)}` : id.key;

// open shows the Connect modal. Resolves with the identity, or null if closed
// without one.
export function open({ needsAddress = false } = {}) {
  return new Promise((resolve) => {
    const dlg = document.createElement("dialog");
    dlg.className = "modal";
    document.body.append(dlg);
    const draw = (msg = "") => {
      const id = get();
      const saved = localStorage.getItem("gnokey.selection")
        || id?.key || (id?.mode === "manual" ? id.address : "") || localStorage.getItem("gnokey.addr") || "";
      dlg.innerHTML = `
        <form method="dialog">
          <h3>Connect</h3>
          <p class="current">${id
            ? `Acting as <code>${esc(id.address || id.key)}</code> <span class="tag">${id.mode === "adena" ? "from Adena" : "gnokey CLI"}</span>`
            : '<span class="muted">Choose how to sign transactions.</span>'}</p>
          <h4>With Adena</h4>
          ${hasAdena()
            ? `<p><button type="button" data-adena class="primary">Connect Adena</button>
                 <span class="muted">transactions are signed in the wallet</span></p>`
            : `<p class="muted">Adena is the gno.land browser wallet, the smoothest way to use these apps.
                 <a href="https://adena.app" target="_blank" rel="noopener">Install Adena ↗</a>, then reload.</p>`}
          <h4>With gnokey CLI</h4>
          <label for="gnokey-identity">${needsAddress ? "Signing address" : "Address or key name"}</label>
          ${needsAddress ? '<p class="muted">Enter the address for your key. Run <code>gnokey list</code> to find it.</p>' : ""}
          <div class="row">
            <input id="gnokey-identity" name="identity" placeholder="${needsAddress ? "g1…" : "g1… or mykey"}" size="35"
              autocomplete="off" spellcheck="false" value="${esc(needsAddress ? (id?.address || "") : saved)}">
            <button type="submit" value="manual">Connect</button>
          </div>
          <p class="err" data-msg>${esc(msg)}</p>
          <div class="row">
            ${id ? '<button type="button" data-off>Disconnect</button>' : ""}
            <span class="spacer"></span>
            <button value="close">Done</button>
          </div>
        </form>`;
      const form = dlg.querySelector("form");
      dlg.querySelector("[data-adena]")?.addEventListener("click", async () => {
        try {
          await connectAdena();
          dlg.close();
        } catch (e) {
          draw(e.message);
        }
      });
      form.addEventListener("submit", (event) => {
        if (event.submitter?.value === "close") return;
        event.preventDefault();
        const value = form.elements.identity.value.trim();
        if (ADDR.test(value)) {
          if (!needsAddress) {
            localStorage.setItem("gnokey.selection", value);
            setKey("");
          }
          set("manual", value);
        } else if (!needsAddress && /^[a-zA-Z0-9_][a-zA-Z0-9_.:@-]*$/.test(value)) {
          // A different key name needs its own address to sign a sealed guess.
          const address = value === id?.key && id.mode === "manual" ? id.address : "";
          localStorage.setItem("gnokey.selection", value);
          setKey(value);
          set("manual", address);
        } else {
          draw(needsAddress ? "Enter the g1 address shown by gnokey list." : "Enter a g1 address or a gnokey key name.");
          return;
        }
        dlg.close();
      });
      dlg.querySelector("[data-off]")?.addEventListener("click", () => { set(null); draw(); });
    };
    dlg.addEventListener("close", () => { dlg.remove(); resolve(get()); });
    draw();
    dlg.showModal();
  });
}
