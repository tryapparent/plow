import { mkdirSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { join } from "node:path";
import { setTimeout as wait } from "node:timers/promises";
import { array, capturePolicy, checkpoint, health, ordered, publish, resume, scopeArg, wireList, type WireList as List } from "../spool.ts";
import { buildPolicy, loadPolicy } from "../../../platform/enablement/bend/compiler.ts";
import { archived, bindings, missing, ms, object, projectT3Run, read, reconcileRuns, repair, source, sourceURL, SourceError, text, timestamp,
  type RevisionPolicy } from "./history.ts";
import { stageThreadObservations, type ThreadObservationPolicy } from "./observations.ts";
import { historyReceipts } from "./receipts.ts";
import { watchResults } from "./pr-watch.ts";
import { inspectionFacts, shellFacts } from "../../harness/codex/input.ts";
import { bashCommand } from "../../shell.ts";
import { codexPolicy } from "../../harness/codex/read.ts";
import { commandMatcher, type CommandMatch } from "../../harness/codex/command-match.ts";

type Capture = Awaited<ReturnType<typeof capturePolicy>> & RevisionPolicy & ThreadObservationPolicy & {
  run_trigger(...fields: string[]): string;
  operation(...fields: string[]): string;
  pr_link(...fields: string[]): string;
  pr_watch(...fields: string[]): string;
  page(previous: string, next: string, more: boolean): boolean;
};

type Page = { lines: string[]; next: string; oldest: number; runHistoryGap: boolean; runRefs: string[]; openRuns: string[] };
type Inspection = { shell_inspection(commands: List<List<string>>, exact: string): string };

function page(policy: Capture, commandPolicy: Awaited<ReturnType<typeof codexPolicy>>, inspection: Inspection, match: CommandMatch,
    scope: string, thread: string, input: Record<string, unknown>, cursor: string, observed: number): Page {
  const next = cursor ? input.nextCursor : input.historyCursor;
  if ((next !== null && (typeof next !== "string" || next.length > 4096)) ||
      typeof input.hasMoreHistory !== "boolean" || !policy.page(cursor, text(next), input.hasMoreHistory) ||
      typeof input.snapshotSequence !== "number" || !Number.isSafeInteger(input.snapshotSequence) || input.snapshotSequence < 0) {
    throw Error("incomplete_projection");
  }
  const lines: string[] = [];
  const runRefs: string[] = [];
  const openRuns: string[] = [];
  let oldest = 0;
  let runHistoryGap = false;
  const receipt = String(observed);
  const observe = (value: number) => { if (value > 0) oldest = Math.min(oldest || value, value); };
  let items;
  if (cursor) {
    items = array(input.items, 4096).map(entry => ({ item: object(entry.item),
      owner: text(entry.sourceThreadId), visibility: text(entry.visibility) }));
  } else {
    const projection = object(input.projection);
    const head = object(projection.thread);
    if (head.id !== thread) throw Error("incomplete_projection");
    lines.push(...watchResults(policy, scope, thread, projection, observed));
    const refs = bindings(projection);
    const runs = array(projection.runs, 4096);
    const trace = policy.trace_data(JSON.stringify(projection.attempts ?? null), JSON.stringify(projection.providerTurns ?? null));
    runHistoryGap = policy.run_history_gap(input.hasMoreHistory, runs.length === 4096);
    for (const run of runs) {
      const line = policy.run(scope, thread, text(run.id), text(run.threadId), text(run.status),
        ms(run.requestedAt), ms(run.startedAt), ms(run.completedAt), ms(run.updatedAt ?? head.updatedAt), receipt, text(run.providerThreadId), refs,
        text(run.activeAttemptId), trace);
      if (!line) continue;
      lines.push(line);
      runRefs.push(text(run.id));
      if (policy.run_open(text(run.status))) openRuns.push(text(run.id));
      observe(timestamp(run.requestedAt) || timestamp(run.startedAt) || timestamp(run.completedAt));
    }
    for (const pr of array(head.pullRequests ?? [], 100)) {
      const link = policy.pr_link(scope, thread, text(pr.host), text(pr.repository), String(pr.number ?? ""),
        text(pr.source), ms(head.updatedAt), receipt, ms(head.createdAt));
      if (link) lines.push(link);
    }
    items = array(projection.turnItems, 4096).map(item => ({ item, owner: text(item.threadId), visibility: "local" }));
  }
  for (const { item, owner, visibility } of items) {
    if (cursor) {
      const id = policy.history_ref(thread, owner, text(item.threadId), visibility, text(item.runId));
      if (id) runRefs.push(id);
    }
    const native = object(item.nativeItemRef ?? {});
    const sourceInput = item.type === "command_execution" ? item.input : undefined;
    const script = bashCommand(sourceInput);
    const compound = inspectionFacts(sourceInput, script);
    const { command, exact } = shellFacts(script);
    const preview = (compound && inspection.shell_inspection(compound.commands, compound.exact))
      || commandPolicy.wrapped_shell_input(wireList(command), exact, text(sourceInput));
    const line = policy.operation(scope, thread, text(item.id), owner === text(item.threadId) ? owner : "", visibility,
      text(item.runId), text(item.type), text(native.driver), text(native.strength), ms(item.startedAt),
      ms(item.completedAt), ms(item.updatedAt), receipt, preview, match(script));
    if (owner === thread && visibility === "local") observe(timestamp(item.startedAt) || timestamp(item.updatedAt));
    if (line) lines.push(line);
    const trigger = policy.run_trigger(scope, thread, text(item.id), text(item.threadId), visibility === "local" && owner === thread ? "local" : "",
      text(item.runId), text(item.type), text(item.createdBy), text(item.creationSource), text(item.scheduledTaskId),
      text(item.senderThreadId), ms(item.startedAt), ms(item.updatedAt), receipt);
    if (trigger) lines.push(trigger);
  }
  return { lines, next: text(next), oldest, runHistoryGap, runRefs, openRuns };
}

type T3Mark = { revision: number; cursor: string; oldest: number; uncertain: boolean; previous: string[]; retry?: number;
  headRuns?: string[]; missingRuns?: string[]; openRuns?: string[]; runRevisionProjection?: true;
  triggerProjection?: true | 2; watchProjection?: true; prLinkProjection?: true };

type State = { last: number; lastRead?: number; oldest: number; count: number; marks: Record<string, T3Mark> };

async function capture(lane: string, once: boolean, origin: string, tokenFile: string) {
  const backfill = lane === "backfill";
  const scope = scopeArg(process.env.PLOW_CAPTURE_SCOPE);
  const { PLOW_CAPTURE_STATE: stateDir, PLOW_CAPTURE_SPOOL: spool } = process.env;
  if (!stateDir || !spool || (lane !== "live" && !backfill)) throw Error("Configure T3 capture state and spool");
  mkdirSync(stateDir, { recursive: true, mode: 0o700 });
  const policy = await capturePolicy(stateDir) as Capture;
  const commandPolicy = await codexPolicy(stateDir);
  const match = commandMatcher(stateDir);
  const inspection = await loadPolicy<Inspection>(process.env.PLOW_INSPECTION_MODULE ?? await buildPolicy(stateDir,
    new URL("../../harness/codex/inspection.bend", import.meta.url), "inspection.mjs"));
  const statePath = join(stateDir, "t3-" + scope + "-" + lane + ".json");
  const state = resume<State>(statePath, { last: 0, oldest: 0, count: 0, marks: {} });
  const receipts = historyReceipts(join(stateDir, "t3-" + scope + "-receipts.sqlite"), join(spool, "t3"), scope);
  Object.setPrototypeOf(state.marks, null);
  do {
    const observed = Date.now();
    let eligible = null;
    let scanned = 0;
    let newest = 0;
    let reason = "";
    let status = "retrying";
    try {
      receipts.stage(lane, []);
      const token = readFileSync(tokenFile, "utf8").trim();
      const inventory = await Promise.allSettled([
        source(sourceURL("/api/orchestration/shell", origin), token, 64 << 20, "GET", 15_000)
          .then(value => ({ value, observed: Date.now() })),
        archived(origin, token).then(value => ({ value, observed: null })),
      ]);
      const targets = new Map<string, number>();
      for (const result of inventory) {
        if (result.status === "rejected") {
          reason = result.reason instanceof SourceError && [401, 403].includes(result.reason.status) ? "access" : "source_unavailable";
          continue;
        }
        const threads = array(result.value.value.threads, 50_000);
        if (!backfill && result.value.observed !== null && result.value.value.schemaVersion === 2) {
          stageThreadObservations(policy, spool, scope, threads, result.value.observed);
        }
        for (const entry of threads) {
          const id = text(entry.id);
          if (id.length > 512 || !/^[A-Za-z0-9](?:[A-Za-z0-9:_-]|%[A-Fa-f0-9]{2})*$/.test(id)) continue;
          const stamp = timestamp(entry.updatedAt) || timestamp(entry.createdAt) || 0;
          targets.set(id, Math.max(stamp, targets.get(id) ?? 0));
        }
      }
      for (const stamp of targets.values()) newest = Math.max(newest, stamp);
      if (!reason) eligible = targets.size;
      const needsProjection = (mark: T3Mark | undefined, updated: number) =>
        backfill && (mark?.triggerProjection !== 2 || mark?.watchProjection !== true || mark?.prLinkProjection !== true)
          && updated >= observed - 8 * 86_400_000;
      const needsRunReconciliation = (mark: T3Mark | undefined, updated: number) =>
        backfill && !mark?.runRevisionProjection && updated >= observed - 2 * 86_400_000;
      const pending = [];
      for (const [id, updated] of targets) {
        const mark = state.marks[id];
        if (!mark || mark.revision < updated || (backfill && mark.cursor) || needsProjection(mark, updated)
          || needsRunReconciliation(mark, updated)) pending.push({ id, updated: mark?.cursor ? mark.oldest : updated, retry: mark?.retry });
        else scanned++;
      }
      for (const thread of ordered(policy, pending).slice(0, 8)) {
        const old = state.marks[thread];
        const revision = targets.get(thread)!;
        const cursor = backfill && !needsProjection(old, revision) ? old?.cursor ?? "" : "";
        const recoverRuns = !cursor && needsRunReconciliation(old, revision);
        try {
          const input = await read(origin, token, thread, cursor);
          const result = page(policy, commandPolicy, inspection, match, scope, thread, input, cursor, observed);
          const absent = backfill ? [] : missing(policy, result.runRefs, [], old?.openRuns ?? []);
          const revisions = await reconcileRuns(policy, scope, thread, observed, result.runRefs, absent,
            recoverRuns && result.runHistoryGap, () => read(origin, token, thread, null)).catch(error => {
              state.count += receipts.stage(lane, result.lines);
              state.lastRead = observed;
              throw error;
            });
          result.lines.push(...revisions.lines);
          if (backfill && !cursor && old?.watchProjection !== true && input.hasMoreHistory === true && revision >= observed - 2 * 86_400_000) {
            const head = object(object(input.projection).thread);
            if (array(head.pullRequests ?? [], 100).length) {
              const retained = await read(origin, token, thread, null).catch(() => null);
              if (retained) result.lines.push(...watchResults(policy, scope, thread, object(retained.projection), observed));
            }
          }
          if (cursor && result.next && old?.previous.includes(result.next)) throw Error("incomplete_projection");
          if (cursor && result.next && (old?.previous.length ?? 0) >= 10_000) throw Error("bounded_inventory");
          const headRuns = cursor ? old?.headRuns : result.runRefs;
          const missingRuns = cursor ? missing(policy, headRuns ?? [], old?.missingRuns ?? [], result.runRefs) : [];
          if (policy.repair_history(result.next, wireList(missingRuns))) {
            const rows = await repair(policy, scope, thread, observed, missingRuns, since => read(origin, token, thread, since), headRuns);
            for (const row of rows) result.lines.push(row);
          }
          const written = receipts.stage(lane, result.lines);
          const oldest = old?.oldest && result.oldest ? Math.min(old.oldest, result.oldest) : old?.oldest || result.oldest;
          state.marks[thread] = {
            revision: cursor && old ? old.revision : revision, triggerProjection: 2, watchProjection: true, prLinkProjection: true,
            ...(recoverRuns || old?.runRevisionProjection ? { runRevisionProjection: true } : {}),
            ...(!backfill ? { openRuns: [...result.openRuns, ...revisions.pending] } : {}),
            cursor: backfill ? result.next : "",
            oldest, uncertain: policy.run_history_gap(!!cursor, result.runHistoryGap),
            previous: result.next && backfill ? [...(cursor ? old!.previous : []), result.next] : [],
            ...(backfill && result.next ? { headRuns, missingRuns } : {}),
          };
          if (oldest) state.oldest = Math.min(state.oldest || oldest, oldest);
          state.count += written;
          state.lastRead = observed;
          scanned += Number(!state.marks[thread].cursor && state.marks[thread].revision === revision);
          checkpoint(statePath, state);
        } catch (error) {
          const retry = Date.now();
          const initial = { cursor: "", revision: -1, oldest: 0, previous: [], uncertain: false };
          state.marks[thread] = { ...(old ?? initial), retry };
          if (cursor && error instanceof SourceError && error.status === 400) {
            state.marks[thread] = { ...initial, oldest: old!.oldest, retry };
          }
          checkpoint(statePath, state);
          reason ||= error instanceof SourceError && [401, 403].includes(error.status) ? "access" : "source_unavailable";
        }
      }
      if (!reason) {
        status = scanned < targets.size ? "working" : backfill ? "complete" : "idle";
        if (status !== "working") state.last = state.lastRead = observed;
        checkpoint(statePath, state);
        if (Object.values(state.marks).some(mark => mark.uncertain)) reason = "incomplete_projection";
      }
    } catch (error) {
      reason = error instanceof Error && error.message === "bounded_inventory" ? "bounded_inventory" : "source_unavailable";
    }
    health(policy, spool, "t3", scope, lane, status, observed, state.lastRead ?? state.last, state.oldest, newest, scanned, eligible, state.count, reason);
    if (lane === "live") {
      const progress = resume<State>(join(stateDir, "t3-" + scope + "-backfill.json"), { last: 0, oldest: 0, count: 0, marks: {} });
      publish(join(spool, "t3"), scope + "-" + lane, [policy.coverage(scope, "t3_coverage", lane, status,
        String(observed), String(progress.oldest || state.oldest), String(state.last))], 128);
    }
    if (once && status === "retrying") process.exitCode = 1;
    if (!once) await wait(15_000);
  } while (!once);
}

async function main() {
  const [thread, run, ...extra] = process.argv.slice(2);
  const { PLOW_T3_ORIGIN: origin, PLOW_T3_READ_TOKEN_FILE: tokenFile } = process.env;
  if (thread === "--capture" && run && origin && tokenFile) {
    return capture(run, extra[0] === "--once", origin, tokenFile);
  }
  if (!origin || !tokenFile || !thread || !run || extra.length) {
    throw Error("Set PLOW_T3_ORIGIN and PLOW_T3_READ_TOKEN_FILE and pass THREAD RUN");
  }
  const scratch = mkdtempSync("/tmp/apparent-dev-plow-t3-run-");
  try {
    const data = await read(origin, readFileSync(tokenFile, "utf8").trim(), thread);
    process.stdout.write(await projectT3Run(scratch, thread, run, data) + "\n");
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

if (import.meta.main) await main();
