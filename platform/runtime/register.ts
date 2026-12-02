import { setTimeout as delay } from "node:timers/promises";
import { criticalPathInactivityMinutes, criticalPathService } from "./critical-path-limits.ts";

const admin = "http://restate:9070";
const ingress = "http://restate:8080";
const headers = { "Content-Type": "application/json" };

async function ready(names: string[]) {
  for (const name of names) {
    const response = await fetch(`${admin}/services/${name}`, { signal: AbortSignal.timeout(3_000) });
    await response.body?.cancel();
    if (response.status === 404) return false;
    if (!response.ok) throw Error(`Restate service discovery returned HTTP ${response.status}`);
  }
  return true;
}

async function register(deployment: string, names: string[]) {
  const deadline = Date.now() + 60_000;
  do {
    try {
      if (await ready(names)) return;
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

async function startSchedule(schedule: string, key: string) {
  const response = await fetch(`${ingress}/${schedule}/${key}/start`, {
    method: "POST", headers, signal: AbortSignal.timeout(10_000),
  });
  await response.body?.cancel();
  if (!response.ok) throw Error(`Restate schedule start returned HTTP ${response.status}`);
}

async function reconcileCriticalPathTimeout() {
  const url = `${admin}/services/${criticalPathService}`;
  const current = await fetch(url, { signal: AbortSignal.timeout(5_000) });
  if (!current.ok) {
    await current.body?.cancel();
    throw Error(`Restate critical-path configuration read returned HTTP ${current.status}`);
  }
  const expected = `${criticalPathInactivityMinutes}m`;
  if ((await current.json()).inactivity_timeout === expected) return;
  const updated = await fetch(url, {
    method: "PATCH", headers, body: JSON.stringify({ inactivity_timeout: expected }),
    signal: AbortSignal.timeout(5_000),
  });
  await updated.body?.cancel();
  if (!updated.ok) throw Error(`Restate critical-path configuration update returned HTTP ${updated.status}`);
}

await register("http://plow-etl:9080", ["PlowEtl", "PlowEtlSchedule"]);
await register("http://plow-etl:9081", ["PlowOverview", "PlowOverviewSchedule"]);
await register("http://plow-etl:9082", ["PlowThreadTraces", "PlowThreadTraceSchedule"]);
await register("http://plow-etl:9083", ["PlowCycleTime", "PlowCycleTimeSchedule"]);
await register("http://plow-etl:9084", ["PlowSpend", "PlowSpendSchedule"]);
await register("http://plow-etl:9085", [criticalPathService, "PlowCriticalPathSchedule"]);
await reconcileCriticalPathTimeout();
if (process.argv.includes("--schedule")) {
  await startSchedule("PlowEtlSchedule", "ranking");
  await startSchedule("PlowOverviewSchedule", "overview");
  await startSchedule("PlowCycleTimeSchedule", "pr-cycle-time");
  await startSchedule("PlowThreadTraceSchedule", "threads");
  await startSchedule("PlowSpendSchedule", "spend");
  await startSchedule("PlowCriticalPathSchedule", "critical-path");
}
