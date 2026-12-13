// A gno.land RPC client for the browser: plain JSON-RPC over fetch, no
// dependency. Every public gno RPC answers with `access-control-allow-origin: *`,
// so a static page can read any realm directly.

export const NETWORKS = {
  mainnet: { chainId: "gnoland-1", rpc: "https://rpc.gno.land:443", web: "https://gno.land" },
  // Both public onyx RPCs answer with `access-control-allow-origin: *` (checked
  // for the advent page, which used to set this itself). text/plain keeps a
  // read a simple request: a preflight is what a rate limiter's 429, sent
  // without CORS headers, turns into an opaque network error.
  onyx: {
    chainId: "onyx-1", rpc: "https://rpc.onyx.testnets.gno.land:443", web: "https://onyx.testnets.gno.land",
    rpcs: ["https://rpc.onyx.testnets.gno.land:443", "https://onyx.rpc.onbloc.xyz:443"], contentType: "text/plain",
    // rpc.onyx often leaves a request hanging, and on 2026-12-11 it sat
    // 5,900 blocks behind, catching up: 8 s each, then the next one.
    timeout: 8000,
  },
  staging: { chainId: "staging", rpc: "https://rpc.staging.gno.land:443", web: "https://staging.gno.land" },
  local: { chainId: "dev", rpc: "http://127.0.0.1:26657", web: "http://127.0.0.1:8888" },
};

const b64encode = (s) => btoa(String.fromCharCode(...new TextEncoder().encode(s)));
const b64decode = (s) => new TextDecoder().decode(Uint8Array.from(atob(s), (c) => c.charCodeAt(0)));

import * as amino from "./amino.js";

// QueryError is a refused query. status is set when the transport failed
// (HTTP status, unreadable body) rather than the node answering with an error.
export class QueryError extends Error {
  constructor(message, status = 0) {
    super(message);
    this.status = status;
  }
}

// RateLimitError is what an RPC answers with HTTP 429 or JSON-RPC -32000
// "rate limit". retryAt is the epoch ms before which asking again only extends
// the lockout; every Client on the same RPC refuses locally until then. When a
// network has several RPCs, it is thrown only once every one of them is locked
// out, and retryAt is the earliest any of them accepts calls again.
export class RateLimitError extends QueryError {
  constructor(net, retryAt, endpoints = []) {
    super(`${net}: rate limited until ${new Date(retryAt).toISOString()}`, 429);
    this.retryAt = retryAt;
    this.endpoints = endpoints;
  }
}

// NetworkError is a request that got no readable answer at all: DNS, TLS, a
// dropped connection, or a CORS refusal, which a browser reports the same way
// (a 429 without CORS headers lands here too). endpoints lists what was tried.
export class NetworkError extends QueryError {
  constructor(net, endpoints = [], cause = null) {
    super(`${net}: no RPC answered (${endpoints.join(", ")})${cause ? `: ${cause.message}` : ""}`, -1);
    this.endpoints = endpoints;
  }
}

// When nothing says how long, wait this much before the next try.
const DEFAULT_RETRY_AFTER = 300;
const lockedUntil = new Map(); // rpc URL -> epoch ms

// A node that is catching up still answers, from an old state: "package not
// found" for whatever was published since it fell behind, stale values for the
// rest. Such an RPC is asked last for this long. LAG_BLOCKS is how far behind
// the highest of a network's RPCs counts as behind.
const ASIDE_MS = 5 * 60_000;
const LAG_BLOCKS = 30;
const asideUntil = new Map(); // rpc URL -> epoch ms
const syncedAt = new Map(); // network -> epoch ms of the last status check
const isAside = (url) => (asideUntil.get(url) || 0) > Date.now();
const notFound = (base) => /package not found|InvalidPkgPath/i.test(`${base.Log || ""} ${JSON.stringify(base.Error || "")}`);

// What a page remembers per network across reloads: the RPC that last
// answered, and the lockouts still running. Storage may be absent or denied.
const memoryKey = (net) => `gno:rpc:${net}`;
function recall(net) {
  try { return JSON.parse(globalThis.localStorage?.getItem(memoryKey(net))) || {}; } catch { return {}; }
}
function remember(net, patch) {
  try { globalThis.localStorage?.setItem(memoryKey(net), JSON.stringify({ ...recall(net), ...patch })); } catch { /* best effort */ }
}

// endpointName is an RPC URL as a person reads it: the host alone.
export const endpointName = (url) => { try { return new URL(url).host.replace(/:443$/, ""); } catch { return url; } };

// retryAfterSeconds reads a Retry-After header (seconds or HTTP date) or the
// "retry after N seconds" a gno RPC puts in its error message. A browser only
// sees the header when the RPC exposes it, so the message is the usual source.
export function retryAfterSeconds(header, message = "") {
  if (header) {
    if (/^\d+$/.test(header.trim())) return Number(header);
    const at = Date.parse(header);
    if (!Number.isNaN(at)) return Math.max(0, Math.ceil((at - Date.now()) / 1000));
  }
  const m = String(message).match(/retry after (\d+)\s*s/i);
  return m ? Number(m[1]) : DEFAULT_RETRY_AFTER;
}

// A JSON-RPC error is a rate limit when it says so: -32000 alone is any server error.
const isRateLimit = (err) => Boolean(err) && /rate limit/i.test(`${err.message || ""} ${err.data || ""}`);

// The probe ceiling a sizing transaction carries. Simulation reports what the
// call really used; a ceiling below that returns out-of-gas, not a smaller number.
const GAS_PROBE = 100_000_000;

export class Client {
  // A network lists its RPCs in `rpcs`, in order of preference, or a single
  // `rpc`. The client starts at the one that last answered (remembered across
  // reloads) and moves down the list on a rate limit, a network error or a
  // server error.
  constructor(net) {
    this.net = net;
    this.cfg = NETWORKS[net];
    this.endpoints = this.cfg.rpcs?.length ? [...this.cfg.rpcs] : [this.cfg.rpc];
    const saved = recall(net);
    for (const [url, at] of Object.entries(saved.locked || {})) {
      if (this.endpoints.includes(url) && at > Date.now()) lockedUntil.set(url, Math.max(at, lockedUntil.get(url) || 0));
    }
    this.endpoint = this.endpoints.includes(saved.preferred) ? saved.preferred : this.endpoints[0];
    if (isAside(this.endpoint)) this.endpoint = this.endpoints.find((u) => !isAside(u)) || this.endpoint;
  }

  // setAside asks url last for ASIDE_MS: it answered from behind the others.
  // The preferred RPC moves to the next one that is not set aside.
  setAside(url) {
    if (this.endpoints.length < 2) return;
    asideUntil.set(url, Date.now() + ASIDE_MS);
    if (url !== this.endpoint) return;
    const next = this.endpoints.find((u) => !isAside(u));
    if (next) { this.endpoint = next; remember(this.net, { preferred: next }); }
  }

  // checkSync asks every RPC of a network that lists several for its status,
  // at most once per ASIDE_MS per network, and sets aside any that is catching
  // up or LAG_BLOCKS behind the highest. A page that cares about fresh state
  // calls it before reading; one with a single RPC skips it. It never throws:
  // an RPC that does not answer is simply not compared.
  async checkSync() {
    if (this.endpoints.length < 2 || Date.now() - (syncedAt.get(this.net) || 0) < ASIDE_MS) return null;
    syncedAt.set(this.net, Date.now());
    const payload = JSON.stringify({ jsonrpc: "2.0", id: 1, method: "status", params: {} });
    const seen = (await Promise.all(this.endpoints.map(async (url) => {
      if ((lockedUntil.get(url) || 0) > Date.now()) return null;
      try {
        const { status, body } = await this.fetchOne(url, payload);
        if (status !== 200) return null;
        const s = body?.result?.sync_info;
        return s ? { url, height: Number(s.latest_block_height) || 0, catchingUp: Boolean(s.catching_up) } : null;
      } catch { return null; }
    }))).filter(Boolean);
    const top = Math.max(0, ...seen.map((s) => s.height));
    for (const s of seen) if (s.catchingUp || s.height < top - LAG_BLOCKS) this.setAside(s.url);
    return seen;
  }

  // fetchOne posts payload to one RPC, under the network's per-RPC deadline
  // when it has one and another RPC to move on to. It returns { status, body,
  // limited }: body is null when the answer is not JSON, limited is a 429,
  // which also locks that RPC out. A deadline throws, like any transport failure.
  async fetchOne(url, payload) {
    const ms = this.endpoints.length > 1 ? this.cfg.timeout : 0;
    const ctl = ms && typeof AbortController === "function" ? new AbortController() : null;
    const id = ctl ? setTimeout(() => ctl.abort(new Error(`no answer in ${ms / 1000}s`)), ms) : null;
    try {
      const res = await fetch(url, { method: "POST", headers: { "Content-Type": this.cfg.contentType || "application/json" }, body: payload, ...(ctl ? { signal: ctl.signal } : {}) });
      let body;
      try { body = await res.json(); } catch (e) { if (ctl?.signal.aborted) throw e; body = null; }
      if (res.status === 429 || isRateLimit(body?.error)) {
        this.lockout(retryAfterSeconds(res.headers?.get?.("retry-after"), `${body?.error?.message || ""} ${body?.error?.data || ""}`), url);
        return { status: 429, body, limited: true };
      }
      return { status: res.ok ? 200 : res.status || -1, body };
    } finally {
      if (id !== null) clearTimeout(id);
    }
  }

  // retryAt is when at least one of this client's RPCs accepts calls again;
  // 0 when one does now.
  get retryAt() {
    const ats = this.endpoints.map((url) => lockedUntil.get(url) || 0);
    return ats.some((at) => at <= Date.now()) ? 0 : Math.min(...ats);
  }

  // lockout marks an RPC (the current one by default) as refusing calls for
  // that long, and remembers it across reloads.
  lockout(seconds, url = this.endpoint) {
    const at = Date.now() + seconds * 1000;
    lockedUntil.set(url, Math.max(at, lockedUntil.get(url) || 0));
    // Merged with what is stored: another page on this origin may list other RPCs.
    const all = { ...recall(this.net).locked, ...Object.fromEntries(this.endpoints.map((u) => [u, lockedUntil.get(u) || 0])) };
    remember(this.net, { locked: Object.fromEntries(Object.entries(all).filter(([, t]) => t > Date.now())) });
    return new RateLimitError(this.net, lockedUntil.get(url), [url]);
  }

  // post sends one JSON-RPC abci_query and returns the parsed body. Each RPC
  // is asked at most once per call, preferred first and set-aside ones last;
  // a locked-out one is not asked at all, since every call during a lockout
  // extends it.
  async post(path, data) {
    const payload = JSON.stringify({ jsonrpc: "2.0", id: 1, method: "abci_query", params: { path, data } });
    const tried = [];
    let netErr = null, httpErr = null;
    const order = [this.endpoint, ...this.endpoints.filter((u) => u !== this.endpoint)];
    for (const url of [...order.filter((u) => !isAside(u)), ...order.filter(isAside)]) {
      if ((lockedUntil.get(url) || 0) > Date.now()) continue;
      tried.push(endpointName(url));
      let res;
      try {
        res = await this.fetchOne(url, payload);
      } catch (error) {
        netErr = error;
        continue;
      }
      if (res.limited) continue;
      const { status, body } = res;
      if (status !== 200 || !body) {
        httpErr = new QueryError(`${this.net}: ${status === 200 ? "unreadable answer" : `HTTP ${status}`} from ${endpointName(url)}`, status);
        continue;
      }
      if (url !== this.endpoint) {
        this.endpoint = url;
        remember(this.net, { preferred: url });
      }
      return body;
    }
    if (this.retryAt) throw new RateLimitError(this.net, this.retryAt, this.endpoints.map(endpointName));
    if (netErr) throw new NetworkError(this.net, tried, netErr);
    throw httpErr || new NetworkError(this.net, tried);
  }

  // abci runs one query. "package not found" from one of several RPCs is asked
  // once more of the next: a node that fell behind says it about everything
  // published since. When the next one says it too, the package really is
  // missing and the first RPC is trusted again.
  async abci(path, data, retriedFrom = "") {
    const body = await this.post(path, b64encode(data));
    if (body.error) throw new QueryError(body.error.data || body.error.message);
    const base = body.result.response.ResponseBase;
    if (base.Error) {
      if (notFound(base) && this.endpoints.length > 1) {
        if (!retriedFrom) {
          const first = this.endpoint;
          this.setAside(first);
          if (this.endpoint !== first) return this.abci(path, data, first);
        } else asideUntil.delete(retriedFrom);
      }
      throw new QueryError(firstLine(base.Log) || base.Error["@type"]);
    }
    return base.Data ? b64decode(base.Data) : "";
  }

  // simulate runs one MsgCall through .app/simulate and reports the gas it
  // really used. No signature is needed for a call, but the tx must carry one
  // (empty) signature per signer, and the caller must have transacted before:
  // until then the chain has no public key for it and the ante handler refuses.
  async simulate(caller, pkgPath, func, args = []) {
    const body = amino.tx({
      msgs: [amino.msgCall({ caller, pkgPath, func, args })],
      fee: amino.fee({ gasWanted: GAS_PROBE, gasFee: `${GAS_PROBE / 1000}ugnot` }),
      signatures: [],
    });
    const txb = new Uint8Array([...body, 0x1a, 0x00]); // field 3, one empty Signature
    const r = (await this.post(".app/simulate", btoa(String.fromCharCode(...txb)))).result?.response;
    if (!r) throw new QueryError("simulate: no answer");
    if (r.ResponseBase.Error) throw new QueryError(firstLine(r.ResponseBase.Log) || r.ResponseBase.Error["@type"]);
    // Value is amino binary of the result: 1=ResponseBase{1=Error,2=Data,3=Events,4=Log}, 2=GasWanted, 3=GasUsed.
    const top = protoFields(Uint8Array.from(atob(r.Value || ""), (c) => c.charCodeAt(0)));
    const base = protoFields(one(top, 1));
    const log = text(one(base, 4));
    const out = { gasUsed: unzigzag(top.get(3)?.[0] || 0n), data: text(one(base, 2)).trim(), events: [], deposits: [] };
    for (const ev of base.get(3) || []) {
      const a = protoFields(ev), type = text(one(a, 1)), v = protoFields(one(a, 2));
      if (type === "/tm.Event") {
        out.events.push({ type: text(one(v, 1)), pkg: text(one(v, 3)), attrs: (v.get(2) || []).map((kv) => { const f = protoFields(kv); return [text(one(f, 1)), text(one(f, 2))]; }) });
      } else if (/Storage(Deposit|Unlock)Event$/.test(type)) {
        out.deposits.push({ kind: type.includes("Unlock") ? "unlock" : "deposit", bytes: unzigzag(v.get(1)?.[0] || 0n), amount: text(one(v, 2)), pkg: text(one(v, 3)) });
      } else {
        out.events.push({ type: type.replace(/^\//, ""), pkg: "", attrs: [] });
      }
    }
    if (one(base, 1).length) out.error = firstLine(log) || "the call would fail";
    return out;
  }

  // render returns the markdown a realm's Render(path) produces.
  render(pkgpath, args = "") {
    return this.abci("vm/qrender", `${pkgpath}:${args}`);
  }

  // eval runs a read-only expression, e.g. eval("gno.land/r/x", "Value()").
  // The raw answer looks like `(2 int)`, or several of those for multiple results.
  eval(pkgpath, expr) {
    return this.abci("vm/qeval", `${pkgpath}.${expr}`);
  }

  // funcs lists a realm's exported functions with their parameter types.
  async funcs(pkgpath) {
    return JSON.parse((await this.abci("vm/qfuncs", pkgpath)) || "[]");
  }

  // file returns a file's source, or the newline-separated file list for a package.
  file(path) {
    return this.abci("vm/qfile", path);
  }
}

// protoFields reads one level of protobuf: field number -> every value seen,
// in order (a BigInt for a varint, bytes for a length-delimited field).
function protoFields(buf) {
  const out = new Map();
  const add = (f, v) => (out.get(f) || out.set(f, []).get(f)).push(v);
  let i = 0;
  const varint = () => { let x = 0n, sh = 0n, b; do { b = buf[i++]; x |= BigInt(b & 0x7f) << sh; sh += 7n; } while (b & 0x80); return x; };
  while (i < buf.length) {
    const t = Number(varint());
    if ((t & 7) === 0) add(t >> 3, varint());
    else if ((t & 7) === 2) { const n = Number(varint()); add(t >> 3, buf.subarray(i, i + n)); i += n; }
    else break;
  }
  return out;
}

const one = (m, f) => m.get(f)?.[0] || new Uint8Array();
const text = (b) => new TextDecoder().decode(b);
const unzigzag = (z) => Number(z & 1n ? -(z >> 1n) - 1n : z >> 1n);

function firstLine(log) {
  if (!log) return "";
  const m = log.match(/Msg Traces:\s*\n\s*0\s+[^\n]*?:\s*(.*)/) || log.match(/Data: (.*)/);
  return (m ? m[1] : log.split("\n")[0]).slice(0, 300);
}

// parseEval turns `(2 int)` / `("hi" string)` into a JS value. Good enough for
// the scalar results a demo reads; anything else comes back as the raw text.
export function parseEval(raw) {
  const m = raw.trim().match(/^\((.*) ([\w.\[\]*]+)\)$/s);
  if (!m) return raw;
  const [, v, t] = m;
  if (t === "string") return JSON.parse(v);
  if (t === "bool") return v === "true";
  if (/^u?int\d*$/.test(t)) return Number(v);
  return v;
}

// goLiteral quotes a form value for a qeval expression according to its gno type.
export function goLiteral(value, type) {
  if (type === "string" || type === ".uverse.address" || type === "address") return JSON.stringify(value);
  if (type === "bool") return value === "true" ? "true" : "false";
  if (/^u?int\d*$|^float\d+$/.test(type)) {
    if (!/^-?\d+(\.\d+)?$/.test(value)) throw new Error(`not a number: ${value}`);
    return value;
  }
  throw new Error(`type ${type} cannot be typed into a form`);
}

// isRealmParam reports whether a parameter is the `cur realm` a crossing
// function takes first. Such functions need a transaction, not a query.
export const isRealmParam = (p) => p.Type.includes("IsCurrent func() bool");
