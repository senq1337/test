// tap.mjs: a TCP forwarder that logs every connection it receives.
// The test provider in Dyad points at http://<this machine's LAN IP>:<tapPort>/v1, and the tap forwards
// to the fake LLM on 127.0.0.1:<target>. Each line in the log = one connection that really reached the
// "provider". Together with the proxy logger this shows whether a request went direct or through the proxy.
//
// Usage: node tap.mjs <listenPort> <targetPort> <logfile>

import fs from "node:fs";
import net from "node:net";

const [listenPort, targetPort, logFile] = [
  Number(process.argv[2] || 3600),
  Number(process.argv[3] || 3500),
  process.argv[4],
];
const log = (line) => {
  const l = `${new Date().toISOString().slice(11, 19)} ${line}`;
  console.log(l);
  if (logFile) fs.appendFileSync(logFile, l + "\n");
};

net
  .createServer((client) => {
    // remoteAddress tells us who called: the proxy logger (127.0.0.1) or Dyad itself (the LAN IP)
    log(`CONN from ${client.remoteAddress}:${client.remotePort}`);
    const upstream = net.connect(targetPort, "127.0.0.1", () => {
      client.pipe(upstream);
      upstream.pipe(client);
    });
    const kill = () => {
      upstream.destroy();
      client.destroy();
    };
    upstream.on("error", kill);
    client.on("error", kill);
  })
  .listen(listenPort, "0.0.0.0", () => log(`tap listening on 0.0.0.0:${listenPort} -> 127.0.0.1:${targetPort}`));
