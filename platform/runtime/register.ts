import { setTimeout as delay } from "node:timers/promises";

const admin = "http://restate:9070";
const ingress = "http://restate:8080";
const deployment = "http://plow-etl:9080";
const headers = { "Content-Type": "application/json" };

async function ready() {
  for (const name of ["PlowEtl", "PlowEtlSchedule"]) {
    const response = await fetch(`${admin}/services/${name}`, { signal: AbortSignal.timeout(3_000) });
    await response.body?.cancel();
    if (response.status === 404) return false;
    if (!response.ok) throw Error(`Restate service discovery returned HTTP ${response.status}`);
  }
  return true;
}

async function register() {
  const deadline = Date.now() + 60_000;
  do {
    try {
      if (await ready()) return;
      const response = await fetch(`${admin}/deployments`, {
        method: "POST", headers, body: JSON.stringify({ uri: deployment }),
        signal: AbortSignal.timeout(5_000),
      });
      await response.body?.cancel();
      if (response.ok) return;
    } catch (error) {
      if (Date.now() >= deadline) throw error;
    }
    await delay(1_000);
  } while (Date.now() < deadline);
  throw Error("Restate deployment registration timed out");
}

await register();
if (process.argv.includes("--schedule")) {
  const response = await fetch(`${ingress}/PlowEtlSchedule/ranking/start`, {
    method: "POST", headers, signal: AbortSignal.timeout(10_000),
  });
  await response.body?.cancel();
  if (!response.ok) throw Error(`Restate schedule start returned HTTP ${response.status}`);
}
