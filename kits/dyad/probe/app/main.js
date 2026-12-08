// Electron probe: checks which network stack in the Electron main process honours the system proxy.
// Dyad sends every AI request through the main process's global fetch (Node's undici).
// Dyad downloads its own Node.js through electron `net` (Chromium's stack).
// We make both kinds of request to the same URL and record what happened.
//
// Env:
//   PROBE_URL  target URL (default https://example.com/)
//   PROBE_OUT  where to write the JSON result (required)
//   PROBE_TAG  phase name, copied into the result

const { app, net, session } = require("electron");
const fs = require("node:fs");

const TARGET = process.env.PROBE_URL || "https://example.com/";
const TIMEOUT_MS = 15000;

// One fetch attempt with a hard timeout. On failure, records the most specific error code it can find.
async function attempt(label, fetchFn) {
  const t0 = Date.now();
  const timeout = new Promise((_, rej) =>
    setTimeout(() => rej(new Error(`timeout ${TIMEOUT_MS}ms`)), TIMEOUT_MS),
  );
  try {
    const r = await Promise.race([fetchFn(TARGET, { cache: "no-store" }), timeout]);
    return { label, ok: true, status: r.status, ms: Date.now() - t0 };
  } catch (e) {
    const code = e?.cause?.code || e?.code || "";
    return { label, ok: false, error: `${code} ${e?.message || e}`.trim(), ms: Date.now() - t0 };
  }
}

app.disableHardwareAcceleration();
app.on("window-all-closed", () => {}); // we never open a window

app.whenReady().then(async () => {
  const result = {
    phase: process.env.PROBE_TAG || "",
    target: TARGET,
    electron: process.versions.electron,
    node: process.versions.node,
    // What Chromium thinks the proxy for this URL is ("DIRECT" or "PROXY host:port")
    chromiumProxyForUrl: await session.defaultSession.resolveProxy(TARGET),
    env: {
      HTTPS_PROXY: process.env.HTTPS_PROXY || "",
      NODE_USE_ENV_PROXY: process.env.NODE_USE_ENV_PROXY || "",
    },
    // 1) the same call Dyad makes for AI requests
    nodeFetch: await attempt("global fetch (Node/undici), what Dyad uses for AI", globalThis.fetch),
    // 2) Chromium's stack, what Dyad uses for its managed Node download
    netFetch: await attempt("electron net.fetch (Chromium)", (u, i) => net.fetch(u, i)),
  };
  fs.writeFileSync(process.env.PROBE_OUT, JSON.stringify(result, null, 2));
  app.exit(0);
});
