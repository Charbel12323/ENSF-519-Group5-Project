import { createApp } from "./app";
import { env } from "./config/env";

const app = createApp();

const server = app.listen(env.port, () => {
  console.log(`Backend listening on port ${env.port}`);
});

// Containers are stopped with SIGTERM, which Node ignores as PID 1. Without this every stop waited
// for the kill timeout (10s in Compose, 30s in Kubernetes).
function shutdown(signal: NodeJS.Signals) {
  console.log(`${signal} received, shutting down`);
  server.close(() => process.exit(0));
  server.closeIdleConnections();
  setTimeout(() => process.exit(1), 10_000).unref();
}

process.once("SIGTERM", shutdown);
process.once("SIGINT", shutdown);
