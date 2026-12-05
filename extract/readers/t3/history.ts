import { buildPolicy, loadPolicy } from "../../../platform/enablement/bend/compiler.ts";
import { array, wireList, type WireList as List } from "../spool.ts";

export type Binding = { $: "T3Binding"; owner: string; driver: string; native_driver: string; strength: string; session: string; reference: string };

export function object(input: unknown): Record<string, unknown> {
  if (!input || typeof input !== "object" || Array.isArray(input)) throw Error("Invalid T3 response");
  return input as Record<string, unknown>;
}

export function list<T>(input: unknown, cap: number, decode: (input: unknown) => T): List<T> {
  if (!Array.isArray(input) || input.length > cap) throw Error("Invalid T3 result list");
  return input.reduceRight<List<T>>((tail, entry) => ({ $: "Con", head: decode(entry), tail }), { $: "Nil" });
}

export const text = (input: unknown) => typeof input === "string" ? input : "";
export const timestamp = (input: unknown) => Date.parse(text(input));
export const ms = (input: unknown) => String(timestamp(input));

export function bindings(projection: Record<string, unknown>) {
  return list<Binding>(projection.providerThreads, 64, value => {
    const item = object(value);
    const native = object(item.nativeThreadRef ?? {});
    return { $: "T3Binding", owner: text(item.appThreadId), driver: text(item.driver),
      native_driver: text(native.driver), strength: text(native.strength), session: text(native.nativeId), reference: text(item.id) };
  });
}

export class SourceError extends Error {
  readonly status: number;
  constructor(status: number) {
    super("T3 source request returned HTTP " + status);
    this.status = status;
  }
}

export function sourceURL(path: string, origin: string) {
  const url = new URL(path, origin);
  if (url.protocol !== "https:" && !(url.protocol === "http:" && url.hostname === "127.0.0.1")) {
    throw Error("Use HTTPS or loopback for T3");
  }
  return url;
}

export async function source(url: URL, token: string, limit: number, method = "GET", timeout = 5000) {
  const response = await fetch(url, { method, headers: { authorization: "Bearer " + token,
    "x-t3-orchestration-protocol": "2" }, redirect: "error", signal: AbortSignal.timeout(timeout) });
  if (!response.ok || !response.body) {
    await response.body?.cancel();
    throw new SourceError(response.status);
  }
  const reader = response.body.getReader();
  const blocks: Uint8Array[] = [];
  let bytes = 0;
  try {
    for (;;) {
      const block = await reader.read();
      if (block.done) break;
      bytes += block.value.length;
      if (bytes > limit) throw Error("T3 source response exceeded its byte limit");
      blocks.push(block.value);
    }
  } finally {
    await reader.cancel();
  }
  return object(JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(Buffer.concat(blocks))));
}

export async function read(origin: string, token: string, thread: string, cursor: string | null = "") {
  const route = cursor === null ? "" : cursor ? "/history" : "/bounded";
  const url = sourceURL("/api/orchestration/threads/" + encodeURIComponent(thread) + route, origin);
  if (cursor !== null) url.search = cursor ? new URLSearchParams({ cursor, view: "activity" }).toString() : "dedupeBodies=1";
  return source(url, token, 8 << 20);
}

export async function archived(origin: string, token: string) {
  const response = await source(sourceURL("/api/auth/websocket-ticket", origin), token, 8192, "POST");
  const ticket = text(response.ticket);
  if (!ticket || ticket.length > 4096) throw Error("Invalid T3 websocket ticket");
  const address = sourceURL("/ws", origin);
  address.protocol = address.protocol === "https:" ? "wss:" : "ws:";
  address.searchParams.set("orchestrationProtocol", "2");
  address.searchParams.set("wsTicket", ticket);
  const socket = new WebSocket(address);
  const signal = AbortSignal.timeout(15_000);
  try {
    return await new Promise<Record<string, unknown>>((resolve, reject) => {
      const fail = () => reject(Error("Archived T3 inventory unavailable"));
      signal.addEventListener("abort", fail, { once: true });
      socket.addEventListener("error", fail);
      socket.addEventListener("close", fail);
      socket.addEventListener("open", () => socket.send(JSON.stringify({
        _tag: "Request", id: "1", tag: "orchestration.getArchivedShellSnapshot", payload: {}, headers: [],
      })));
      socket.addEventListener("message", event => {
        try {
          if (typeof event.data !== "string" || Buffer.byteLength(event.data) > 64 << 20) return fail();
          for (const item of [JSON.parse(event.data)].flat()) {
            const frame = object(item);
            if (frame._tag !== "Exit" || frame.requestId !== "1") continue;
            const result = object(frame.exit);
            return result._tag === "Success" ? resolve(object(result.value)) : fail();
          }
        } catch { fail(); }
      });
    });
  } finally {
    socket.close();
  }
}

type HistoricalRun = { $: "HistoricalRun"; id: string; owner: string; status: string; requested: string;
  started: string; completed: string; updated: string; provider: string; active: string };

export type HistoryPolicy = {
  trace_data(attempts: string, turns: string): unknown;
  run(scope: string, thread: string, id: string, owner: string, status: string, requested: string,
    started: string, completed: string, revision: string, observed: string, provider: string, refs: List<Binding>,
    active: string, trace: unknown): string;
  history_ref(thread: string, owner: string, inner: string, visibility: string, id: string): string;
  missing_runs(head: List<string>, saved: List<string>, current: List<string>): List<string>;
  history_runs(thread: string, owner: string, wanted: List<string>, runs: List<HistoricalRun>): List<HistoricalRun>;
  repair_history(next: string, wanted: List<string>): boolean;
  run_history_gap(history: boolean, saturated: boolean): boolean;
};

export type RevisionPolicy = HistoryPolicy & {
  run_open(status: string): boolean;
  run_terminal(status: string): boolean;
  revision_targets(head: List<string>, pending: List<string>, runs: List<HistoricalRun>, floor: number): List<string>;
};

function decodeRun(input: unknown, fallback?: unknown): HistoricalRun {
  const row = object(input);
  return { $: "HistoricalRun", id: text(row.id), owner: text(row.threadId), status: text(row.status),
    requested: ms(row.requestedAt), started: ms(row.startedAt), completed: ms(row.completedAt),
    updated: ms(row.updatedAt ?? fallback), provider: text(row.providerThreadId), active: text(row.activeAttemptId) };
}

export async function reconcileRuns(policy: RevisionPolicy, scope: string, thread: string, observed: number,
    head: string[], pending: string[], recoverRecent: boolean, load: () => ReturnType<typeof read>) {
  const lines: string[] = [];
  if (!recoverRecent && !pending.length) return { lines, pending };
  const projection = object((await load()).projection);
  const owner = object(projection.thread);
  if (owner.id !== thread) throw Error("T3 reconciliation returned another thread");
  const runs = list(projection.runs, 4096, row => decodeRun(row, owner.updatedAt));
  const wanted = recoverRecent
    ? policy.revision_targets(wireList(head), wireList(pending), runs, observed - 2 * 86_400_000)
    : wireList(pending);
  const selected = unpack(policy.history_runs(thread, thread, wanted, runs), 4096);
  const resolved = new Set<string>();
  const refs = bindings(projection);
  const trace = policy.trace_data(JSON.stringify(projection.attempts ?? null), JSON.stringify(projection.providerTurns ?? null));
  for (const row of selected) {
    if (!policy.run_terminal(row.status) || !Number.isFinite(Number(row.completed))) continue;
    const line = policy.run(scope, thread, row.id, row.owner, row.status, row.requested, row.started,
      row.completed, row.updated, String(observed), row.provider, refs, row.active, trace);
    if (!line) continue;
    lines.push(line);
    resolved.add(row.id);
  }
  return { lines, pending: pending.filter(id => !resolved.has(id)) };
}

function unpack<T>(wire: List<T>, cap: number): T[] {
  const result: T[] = [];
  for (let list = wire; list.$ === "Con" && result.length < cap; list = list.tail) result.push(list.head);
  return result;
}

export function missing(policy: HistoryPolicy, head: string[], saved: string[], current: string[]) {
  return unpack(policy.missing_runs(wireList(head), wireList(saved), wireList(current)), 4096);
}

export async function repair(policy: HistoryPolicy, scope: string, thread: string, observed: number, wanted: string[],
    load: (cursor: string | null) => ReturnType<typeof read>, head?: string[]) {
  try {
    if (!head) {
      const projection = object((await load("")).projection);
      const owner = text(object(projection.thread).id);
      if (owner !== thread) return [];
      const known = array(projection.runs, 4096).map(run =>
        policy.history_ref(thread, owner, text(run.threadId), "local", text(run.id)));
      wanted = missing(policy, known, [], wanted);
    }
    if (!policy.repair_history("", wireList(wanted))) return [];
    const projection = object((await load(null)).projection);
    const owner = text(object(projection.thread).id);
    const selected = policy.history_runs(thread, owner, wireList(wanted), list(projection.runs, 4096, raw => decodeRun(raw)));
    if (selected.$ === "Nil") return [];
    const refs = bindings(projection);
    const trace = policy.trace_data(JSON.stringify(projection.attempts ?? null), JSON.stringify(projection.providerTurns ?? null));
    return unpack(selected, 4096).map(row => policy.run(scope, thread, row.id, row.owner, row.status,
      row.requested, row.started, row.completed, row.updated, String(observed), row.provider, refs, row.active, trace)).filter(Boolean);
  } catch {
    return [];
  }
}

type Run = { $: "T3Run"; owner: string; id: string; started: string; completed: string; provider: string };
type Policy = { t3_run(thread: string, requested: string, refs: List<Binding>, runs: List<Run>): string };

export async function projectT3Run(scratch: string, thread: string, requested: string, input: unknown) {
  const projection = object(object(input).projection);
  if (object(projection.thread).id !== thread) throw Error("T3 response belongs to another thread");
  const ref = bindings(projection);
  const runs = list<Run>(projection.runs, 4096, value => {
    const item = object(value);
    return { $: "T3Run", owner: text(item.threadId), id: text(item.id),
      started: ms(item.startedAt), completed: ms(item.completedAt), provider: text(item.providerThreadId) };
  });
  const module = process.env.PLOW_T3_RUN_MODULE ?? await buildPolicy(scratch, new URL("../project.bend", import.meta.url), "t3-run.mjs");
  const policy = await loadPolicy<Policy>(module);
  const result = policy.t3_run(thread, requested, ref, runs);
  if (!result) throw Error("T3 run or Codex session binding is missing or ambiguous");
  return result;
}
