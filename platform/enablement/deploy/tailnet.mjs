import { chmodSync } from "node:fs";
import { createServer, request } from "node:http";

const { PLOW_RESTATE_ADMIN_PORT: port, PLOW_RESTATE_VIEWER: viewer, PLOW_RESTATE_SOCKET: socket } = process.env;
if (!port || !viewer || !socket) throw Error("Restate tailnet configuration is incomplete");

const server = createServer((incoming, outgoing) => {
  if (incoming.headers["tailscale-user-login"] !== viewer) {
    outgoing.writeHead(403).end();
    return;
  }
  const query = incoming.method === "POST" && incoming.url === "/query";
  if (incoming.method !== "GET" && incoming.method !== "HEAD" && !query) {
    outgoing.writeHead(405, { Allow: "GET, HEAD" }).end();
    return;
  }
  const headers = { accept: incoming.headers.accept ?? "*/*" };
  if (query) headers["content-type"] = "application/json";
  const upstream = request({
    host: "127.0.0.1", port, method: incoming.method, path: incoming.url,
    headers,
  }, response => {
    outgoing.writeHead(response.statusCode, response.headers);
    response.pipe(outgoing);
  });
  upstream.on("error", () => {
    if (outgoing.headersSent) outgoing.destroy();
    else outgoing.writeHead(502).end();
  });
  if (query) incoming.pipe(upstream);
  else upstream.end();
});

server.listen(socket, () => chmodSync(socket, 0o600));
