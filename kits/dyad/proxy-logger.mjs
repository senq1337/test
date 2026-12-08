// proxy-logger.mjs: a tiny HTTP/HTTPS proxy that logs every connection going through it.
// No dependencies. Run it with the Node that Dyad installed for itself (see dyad-proxy.ps1 -Mode logger).
//
// Why: if Windows' system proxy points here, everything that honours the proxy (Edge, Chromium-based
// parts of Dyad, the Node downloader) shows up in this log as "CONNECT host:443". Anything that does
// NOT show up when you chat in Dyad went around the proxy, straight to the internet.
//
// Usage: node proxy-logger.mjs [port] [logfile]   (default 8899; logfile is optional, lines are appended)

import fs from "node:fs";
import http from "node:http";
import net from "node:net";

const port = Number(process.argv[2] || 8899);
const logFile = process.argv[3];
const log = (...a) => {
  const line = [new Date().toISOString().slice(11, 19), ...a].join(" ");
  console.log(line);
  if (logFile) fs.appendFileSync(logFile, line + "\n");
};

// Plain-HTTP requests (rare these days, but log them too)
const server = http.createServer((req, res) => {
  log("HTTP   ", req.method, req.url);
  let u;
  try {
    u = new URL(req.url);
  } catch {
    res.writeHead(400).end();
    return;
  }
  const upstream = http.request(
    {
      host: u.hostname,
      port: u.port || 80,
      method: req.method,
      path: u.pathname + u.search,
      headers: req.headers,
    },
    (r) => {
      res.writeHead(r.statusCode ?? 502, r.headers);
      r.pipe(res);
    },
  );
  upstream.on("error", (e) => {
    log("ERR    ", req.url, e.message);
    res.destroy();
  });
  req.pipe(upstream);
});

// HTTPS goes through CONNECT tunnels: we only see the host:port, not the contents (that's fine)
server.on("connect", (req, client, head) => {
  log("CONNECT", req.url);
  const i = req.url.lastIndexOf(":");
  const host = req.url.slice(0, i).replace(/^\[|\]$/g, ""); // strip [] around IPv6
  const p = Number(req.url.slice(i + 1)) || 443;
  const upstream = net.connect(p, host, () => {
    client.write("HTTP/1.1 200 Connection Established\r\n\r\n");
    if (head && head.length) upstream.write(head);
    upstream.pipe(client);
    client.pipe(upstream);
  });
  const kill = (e) => {
    if (e) log("ERR    ", req.url, e.message);
    upstream.destroy();
    client.destroy();
  };
  upstream.on("error", kill);
  client.on("error", () => kill());
});

server.listen(port, "127.0.0.1", () =>
  log(`proxy logger listening on 127.0.0.1:${port}. Keep this window open.`),
);
