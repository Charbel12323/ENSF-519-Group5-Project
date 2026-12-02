import { createApp } from "./app";
import { env } from "./config/env";

const app = createApp();

const server = app.listen(env.port, () => {
  console.log(`Backend listening on port ${env.port}`);
});

// Containers are stopped with SIGTERM, which Node ignores as PID 1 unless it handles it.
// Without this, every stop waits for the kill timeout (30s in Kubernetes).
function shutdown(signal: NodeJS.Signals) {
  console.log(`${signal} received, shutting down`);
  server.close(() => process.exit(0));
  server.closeIdleConnections();
  // Give requests in flight up to 10s to finish.
  setTimeout(() => process.exit(1), 10_000).unref();
}

process.on("SIGTERM", shutdown);
process.on("SIGINT", shutdown);
