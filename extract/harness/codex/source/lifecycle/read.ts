import { mkdirSync } from "node:fs";
import { join } from "node:path";
import { setTimeout as wait } from "node:timers/promises";
import { buildPolicy, loadPolicy } from "../../../../../platform/enablement/bend/compiler.ts";
import { publish, scopeArg } from "../../../../readers/spool.ts";
import { AppServer, object } from "./app-server.ts";

type Policy = {
  observation(...fields: string[]): string;
  coverage(scope: string, clock: string, partial: string): string;
};

const width = 8;
const intervalMs = 20_000;
const pollBudgetMs = 15_000;
const idPattern = /^[A-Za-z0-9_:-]{1,128}$/;
const text = (value: unknown) => typeof value === "string" ? value : "";

async function inventory(server: AppServer) {
  const ids = new Set<string>();
  const cursors = new Set<string>();
  let cursor: string | null = null;
  let partial = false;
  do {
    const page = object(await server.read("thread/loaded/list", { cursor, limit: 64 }));
    if (!Array.isArray(page.data) || page.data.length > 64 ||
        (page.nextCursor != null && typeof page.nextCursor !== "string")) {
      return { ids, partial: true };
    }
    for (const id of page.data) {
      if (typeof id !== "string" || !idPattern.test(id) || ids.has(id)) partial = true;
      else ids.add(id);
    }
    cursor = text(page.nextCursor) || null;
    if (cursor && (cursors.has(cursor) || cursors.size >= 3)) return { ids, partial: true };
    if (cursor) cursors.add(cursor);
  } while (cursor);
  return { ids, partial };
}

async function observe(server: AppServer, policy: Policy, scope: string, id: string) {
  const at = Date.now();
  const thread = object(object(await server.read("thread/read", { threadId: id, includeTurns: false })).thread);
  const state = object(thread.status);
  const flags = Array.isArray(state.activeFlags) ? state.activeFlags : [];
  const active = state.type === "active";
  if (thread.id !== id || (active && (!Array.isArray(state.activeFlags) ||
      flags.some(flag => flag !== "waitingOnApproval" && flag !== "waitingOnUserInput")))) {
    return { line: "", partial: true };
  }

  let turn = "";
  let turnClock = "";
  if (active) {
    const seen = Date.now();
    const page = await server.read("thread/turns/list", { threadId: id, limit: 1, itemsView: "notLoaded" }).catch(() => undefined);
    const turns = object(page).data;
    const latest = object(Array.isArray(turns) && turns.length === 1 ? turns[0] : undefined);
    if (latest.status === "inProgress" && latest.itemsView === "notLoaded" &&
        Array.isArray(latest.items) && latest.items.length === 0 && idPattern.test(text(latest.id)) &&
        (latest.rootTurnId == null || latest.rootTurnId === latest.id)) {
      turn = text(latest.id);
      turnClock = String(seen);
    }
  }

  const line = policy.observation(scope, id, text(thread.name), text(state.type),
    String(flags.includes("waitingOnApproval")), String(flags.includes("waitingOnUserInput")), String(at), turn, turnClock);
  return { line, partial: !line || state.type === "notLoaded" || state.type === "systemError" || (active && !turn) };
}

async function poll(socket: string, spool: string, scope: string, policy: Policy) {
  const started = Date.now();
  const deadline = AbortSignal.timeout(pollBudgetMs);
  const server = new AppServer(socket);
  const close = () => server.close();
  deadline.addEventListener("abort", close, { once: true });
  const lines: string[] = [];
  let partial = false;
  try {
    await server.connect(deadline);
    const current = await inventory(server);
    partial = current.partial;
    const ids = [...current.ids].sort();
    for (let offset = 0; offset < ids.length && !deadline.aborted; offset += width) {
      const results = await Promise.allSettled(ids.slice(offset, offset + width).map(id => observe(server, policy, scope, id)));
      for (const result of results) {
        if (result.status === "rejected") partial = true;
        else {
          if (result.value.line) lines.push(result.value.line);
          partial ||= result.value.partial;
        }
      }
    }
  } catch {
    partial = true;
  } finally {
    deadline.removeEventListener("abort", close);
    server.close();
  }
  lines.unshift(policy.coverage(scope, String(started), String(partial || deadline.aborted)));
  publish(spool, scope, lines, 128);
}

if (import.meta.main) {
  const scope = scopeArg(process.env.PLOW_CAPTURE_SCOPE);
  const { PLOW_CODEX_APP_SERVER_SOCKET: socket, PLOW_CAPTURE_STATE: state, PLOW_CAPTURE_SPOOL: output } = process.env;
  if (!socket || !state || !output) throw Error("Set PLOW_CODEX_APP_SERVER_SOCKET, PLOW_CAPTURE_STATE and PLOW_CAPTURE_SPOOL");
  const spool = join(output, "codex-observations");
  mkdirSync(state, { recursive: true, mode: 0o700 });
  mkdirSync(spool, { recursive: true, mode: 0o700 });
  const module = process.env.PLOW_CODEX_LIFECYCLE_MODULE ||
    await buildPolicy(state, new URL("./receipt.bend", import.meta.url), "codex-lifecycle.mjs");
  const policy = await loadPolicy<Policy>(module);
  do {
    const started = Date.now();
    await poll(socket, spool, scope, policy);
    if (process.argv.includes("--once")) break;
    await wait(Math.max(0, intervalMs - (Date.now() - started)));
  } while (true);
}
