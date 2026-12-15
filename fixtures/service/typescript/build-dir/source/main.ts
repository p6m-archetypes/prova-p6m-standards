// A stand-in for a service, compiled from source/ into build/ (the archetype uses src/ -> dist/,
// so a Dockerfile that runs dist/index.js fails here). It serves the platform health contract
// (/health/readiness on MANAGEMENT_PORT) and nothing else, so an S8c boot proves the IMAGE.
import { createServer, IncomingMessage, ServerResponse } from "node:http";

function health(req: IncomingMessage, res: ServerResponse): void {
  const ok = ["/", "/health/readiness", "/health/liveness"].includes(req.url ?? "");
  res.writeHead(ok ? 200 : 404).end(ok ? "ok" : "not found");
}

function port(fallback: number, ...keys: string[]): number {
  for (const k of keys) {
    const p = Number.parseInt(process.env[k] ?? "", 10);
    if (!Number.isNaN(p)) return p;
  }
  return fallback;
}

const service = port(8080, "SERVER_PORT", "GRPC_PORT");
const management = port(service + 1, "MANAGEMENT_PORT");
createServer(health).listen(management, "0.0.0.0");
createServer(health).listen(service, "0.0.0.0");
