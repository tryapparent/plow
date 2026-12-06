import type { Evidence, LokiEndpoint, Window } from "./loki.ts";
import { addCommandSyntax, reviewedCommandPreview } from "./syntax.ts";

export type ReadIssue = "loki_warning" | "invalid_loki_entry" | "timestamp_limit" | "scan_budget" | "invalid_record" | "syntax_budget";
export type TraceRead = { evidence: Evidence[]; partial: boolean; issues: Set<ReadIssue> };

const t3 = '{plow_source="t3_history"} | json trace_kind="kind" | ';
const t3Activity = `${t3}trace_kind=~"t3_activity_run|t3_human_input|t3_notification|t3_scheduled_trigger|t3_agent_handoff|t3_pr_watch_result" or __error__!=""`;
const lanes = {
  t3_activity: [t3Activity, false],
  t3_commands: [`${t3}trace_kind="operation" or __error__!=""`, true],
  t3_ci_links: [`${t3}trace_kind=~"t3_ci_link|t3_pr_link" or __error__!=""`, false],
  github_actions: ['{plow_source="github_history"} | json trace_kind="kind" | trace_kind=~"github_actions_attempt|github_actions_job|github_actions_step" or __error__!=""', true],
  codex_calls: ['{plow_source="codex_history"} | json trace_kind="kind" | trace_kind=~"function_call|function_call_output|codex_turn|codex_pr_link" or __error__!=""', false],
} as const;

export function sameTimestampLimit(selector: string) {
  return selector === t3Activity ? 4096 : 1024;
}

export async function readTraceSlice(input: Window, read: (input: Window) => Promise<TraceRead &
    { unread: boolean; syntaxPartial: boolean }>, splits = 6): Promise<TraceRead> {
  const start = BigInt(input.startNs);
  const end = BigInt(input.endNs);
  const canSplit = splits > 0 && end - start > 1n;
  try {
    const result = await read(input);
    if ((!result.unread && !result.syntaxPartial) || !canSplit) return result;
  } catch (error) {
    if (!canSplit || !(error instanceof DOMException) || error.name !== "TimeoutError") throw error;
  }
  const middle = String(start + (end - start) / 2n);
  const first = await readTraceSlice({ startNs: input.startNs, endNs: middle }, read, splits - 1);
  const second = await readTraceSlice({ startNs: middle, endNs: input.endNs }, read, splits - 1);
  return { evidence: [...first.evidence, ...second.evidence], partial: first.partial || second.partial,
    issues: new Set([...first.issues, ...second.issues]) };
}

type TraceSource = (input: Window, endpoint: LokiEndpoint, selector: string, commandSyntax: boolean) => Promise<TraceRead>;

async function readThreadTraceSlice(input: Window, endpoint: LokiEndpoint, read: TraceSource, codexCommandSyntax: boolean) {
  const fromMs = Number(BigInt(input.startNs) / 1_000_000n);
  const toMs = Number((BigInt(input.endNs) + 999_999n) / 1_000_000n);
  const diagnostics = [];
  const evidence = [];
  let partial = false;
  let t3Partial = false;
  let ciPartial = false;
  for (const [source, [selector, commandSyntax]] of Object.entries(lanes)) {
    const result = await read(input, endpoint, selector, commandSyntax || (source === "codex_calls" && codexCommandSyntax));
    partial ||= result.partial;
    t3Partial ||= result.partial && source === "t3_activity";
    ciPartial ||= result.partial && (source === "t3_ci_links" || source === "github_actions");
    for (const { reference, record, syntax } of result.evidence) evidence.push({ reference, record, syntax });
    for (const reason of [...result.issues].sort()) diagnostics.push({ source, reason, fromMs, toMs });
  }
  return { evidence, partial, t3Partial, ciPartial, diagnostics };
}

type TraceHour = Awaited<ReturnType<typeof readThreadTraceSlice>>;
const maxHours = 64;
const maxBytes = 128 * 1024 * 1024;

function cacheThreadTraceHours(now: () => number) {
  const cached = new Map<string, { frame: string; expires: number }>();
  const pending = new Map<string, Promise<string>>();
  let bytes = 0;

  function remove(key: string) {
    const entry = cached.get(key);
    if (entry) {
      bytes -= 2 * entry.frame.length;
      cached.delete(key);
    }
  }

  return async (input: Window, endpoint: LokiEndpoint, refreshMs: number, read: () => Promise<TraceHour>): Promise<TraceHour> => {
    const key = JSON.stringify([endpoint.origin, endpoint.tenant, input.startNs, input.endNs]);
    const started = now();
    const entry = cached.get(key);
    if (entry && started < entry.expires) {
      cached.delete(key);
      cached.set(key, entry);
      return JSON.parse(entry.frame);
    }
    remove(key);
    let flight = pending.get(key);
    if (!flight) {
      flight = read().then(hour => {
        const frame = JSON.stringify(hour);
        const size = 2 * frame.length;
        const expires = started + refreshMs;
        if (!hour.partial && size <= maxBytes && now() < expires) {
          while (cached.size >= maxHours || bytes + size > maxBytes) {
            remove(cached.keys().next().value!);
          }
          cached.set(key, { frame, expires });
          bytes += size;
        }
        return frame;
      }).finally(() => pending.delete(key));
      pending.set(key, flight);
    }
    return JSON.parse(await flight);
  };
}

export function threadTraceHourReader(interval: (input: Window) => [bigint, bigint], read: TraceSource, now: () => number) {
  const cached = cacheThreadTraceHours(now);
  return async function* (input: Window, endpoint: LokiEndpoint, options: { codexCommandSyntax?: boolean } = {}) {
    const [start, end] = interval(input);
    const hour = 3_600_000_000_000n;
    for (let from = start; from < end;) {
      const boundary = (from / hour + 1n) * hour;
      const to = boundary < end ? boundary : end;
      const bounds = { startNs: String(from), endNs: String(to) };
      const readSlice = (codexSyntax: boolean) => readThreadTraceSlice(bounds, endpoint, read, codexSyntax);
      const codexSyntax = options.codexCommandSyntax === true;
      const age = BigInt(Date.now()) * 1_000_000n - to;
      if (to - from === hour && age >= 0n) {
        const batch = await cached(bounds, endpoint, (age < hour ? 2 : 10) * 60_000, () => readSlice(false));
        if (codexSyntax) {
          const overflow = await addCommandSyntax(batch.evidence, row =>
            row.reference.labels.plow_source === "codex_history" ? reviewedCommandPreview("codex_history", row.record) : undefined);
          yield overflow ? await readSlice(true) : batch;
        } else {
          yield batch;
        }
      } else {
        yield await readSlice(codexSyntax);
      }
      from = to;
    }
  };
}
