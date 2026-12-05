import { closeSync, constants, fstatSync, lstatSync, mkdirSync, openSync, readdirSync, readSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import { createHash } from "node:crypto";
import { setTimeout as wait } from "node:timers/promises";
import { buildPolicy, loadPolicy } from "../../../platform/enablement/bend/compiler.ts";
import { capturePolicy, checkpoint, health, ordered, publish, resume, scopeArg, type WireList } from "../../readers/spool.ts";

import { decode, longCommandLabels, toolDetails, usageContext, usageFacts, type ToolDetails, type UsageContext } from "./input.ts";
import { commandMatcher } from "./command-match.ts";
import { loadNestedCalls } from "./script.ts";
import { projectResults, type ResultPolicy } from "./results/input.ts";
import { archiveBytes, extendArchive } from "./source/archive.ts";
import { needsForkUsageReplay } from "./source/ownership.ts";

type CodexPolicy = ResultPolicy & {
  codex(kind: string, session: string, call: string, clock: string, turn: string, details: ToolDetails, labels: string): string;
  codex_usage(session: string, clock: string, provider: string, model: string, turn: string, forkedFrom: string,
    last: ReturnType<typeof usageFacts>["last"], cumulative: ReturnType<typeof usageFacts>["cumulative"],
    includesReasoning: string): string;
  codex_usage_retraction(legacy: string, parent: string, child: string, clock: string): string;
  wrapped_shell_input(command: WireList<string>, exact: string, wrapper: string): string;
};

export async function codexPolicy(scratch: string) {
  const path = process.env.PLOW_CODEX_MODULE ?? await buildPolicy(scratch, new URL("./receipt.bend", import.meta.url), "codex.mjs");
  return loadPolicy<CodexPolicy>(path);
}

type Step = { $: "Step"; session: string; line: string } | { $: "Rejected" };
type OwnerMode = "" | "regular" | "fork_prefix" | "fork_local" | "unknown";
type Projection = {
  rollout(session: string, envelope: string, kind: string, metadataId: string, callId: string,
    timestamp: string, ordinal: number, details: ToolDetails): Step;
  capture_owner(session: string, mode: OwnerMode, envelope: string, kind: string, id: string, fork: string,
    thread: string): { session: string; mode: OwnerMode | "invalid"; metadata: boolean; local: boolean };
};

const object = (value: unknown) => (value && typeof value === "object" ? value as Record<string, unknown> : {});
const string = (value: unknown) => typeof value === "string" ? value : "";
const millis = (value: unknown) => String(Date.parse(string(value)));

export async function fixturePolicy(scratch: string) {
  const path = process.env.PLOW_COLLECT_MODULE ?? await buildPolicy(scratch, new URL("./rollout.bend", import.meta.url), "collect.mjs");
  return loadPolicy<Projection>(path);
}

const patchProjectionRevision = 1;
const projectionRevision = 11;
const forkUsageReplayAgeMs = 28 * 24 * 60 * 60 * 1000;
const projectionReplayAgeMs = (7 * 24 + 1) * 60 * 60 * 1000;
const actionTurnReplayAgeMs = 48 * 60 * 60 * 1000;

type Mark = { inode: string; offset: number; session: string; anchor: string; updated: number; size: number; done: boolean;
  usage?: UsageContext; ownerMode?: OwnerMode; projectionRevision?: number; replayedThrough?: number;
  legacy?: { session: string; usage: UsageContext }; repairingFork?: boolean };
type CodexState = { started: number; last: number; oldest: number; newest?: number; count: number; paths: Record<string, Mark>; retries?: Record<string, number> };

function codexInventory(roots: string[]) {
  const items: { id: string; updated: number; size: number }[] = [];
  const queue = [...new Set(roots.map(root => resolve(root)))];
  let visited = 0;
  let compressed = false;
  while (queue.length) {
    const path = queue.pop()!;
    if (++visited > 100_000) throw Error("bounded_inventory");
    const st = lstatSync(path);
    if (st.isDirectory()) {
      for (const name of readdirSync(path)) queue.push(join(path, name));
    } else if (st.isFile() && /^rollout-.*\.jsonl(?:\.(?:gz|zst|zip))?$/.test(basename(path))) {
      if (path.endsWith(".zip")) compressed = true;
      else items.push({ id: path, updated: Math.max(0, Math.floor(st.mtimeMs)), size: st.size });
    }
  }
  return { items, compressed };
}

function readBytes(file: number, offset: number, size: number) {
  const buffer = Buffer.alloc(size);
  return buffer.subarray(0, readSync(file, buffer, 0, size, offset));
}

function anchor(file: number, offset: number) {
  const size = Math.min(offset, 256);
  return readBytes(file, offset - size, size).toString("base64");
}

async function codexFile(path: string, previous: Mark | undefined, reproject: boolean, project: Projection, policy: CodexPolicy,
    details: (payload: Record<string, unknown>) => ToolDetails, turnReplayAfter: number) {
  const file = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  let closeFile = true;
  try {
    const st = fstatSync(file);
    if (!st.isFile()) throw Error("source_unavailable");
    const inode = st.dev + ":" + st.ino;
    const zstd = path.endsWith(".zst");
    const compressed = zstd || path.endsWith(".gz");
    const updated = Math.floor(st.mtimeMs);
    const saved = previous?.inode === inode && (compressed
      ? previous.size === st.size && previous.updated === updated
      : previous.offset <= st.size && (previous.offset !== st.size || previous.updated === updated) &&
        previous.anchor === anchor(file, previous.offset)) ? previous : undefined;
    const prior = reproject || saved?.ownerMode === undefined || !saved.usage ? undefined : saved;
    const offset = prior?.offset ?? 0;
    const replayedThrough = prior?.replayedThrough ?? (prior ? 0 : Math.max(saved?.offset ?? 0, saved?.replayedThrough ?? 0));
    closeFile = !compressed;
    const read = (limit: number) => compressed ? archiveBytes(file, offset, limit, zstd) : {
      data: readBytes(file, offset, limit), eof: st.size - offset <= limit,
    };
    let { data, eof } = await read(8 << 20);
    let end = compressed && eof ? data.length - 1 : data.lastIndexOf(10);
    if (end < 0 && !eof) {
      const extended = compressed
        ? await extendArchive(path, st, offset, zstd)
        : await read((64 << 20) + 1);
      data = extended.data;
      eof = extended.eof;
      end = data.indexOf(10);
      if (end < 0 && !eof) throw Error("record_limit");
      if (end < 0 && compressed) end = data.length - 1;
    }
    const lines: string[] = [];
    let oldest = 0;
    let newest = 0;
    let session = prior?.session ?? "";
    let ownerMode = prior?.ownerMode ?? "";
    let usage = prior?.usage ?? { provider: "", model: "", turn: "", forkedFrom: "" };
    let legacy = prior?.legacy ?? { session: "", usage };
    for (let cursor = 0; cursor <= end;) {
      const recordOffset = offset + cursor;
      const newline = data.indexOf(10, cursor);
      const lineEnd = newline < 0 ? end + 1 : newline;
      const envelope = decode(data.toString("utf8", cursor, lineEnd));
      cursor = lineEnd + 1;
      const previouslyRead = offset + Math.min(cursor, end + 1) <= replayedThrough;
      const payload = object(envelope.payload);
      const t = millis(envelope.timestamp);
      const owner = project.capture_owner(session, ownerMode, string(envelope.type), string(payload.type), string(payload.id),
        payload.forked_from_id == null ? "" : string(payload.forked_from_id) || "?", string(payload.thread_id));
      if (owner.mode === "invalid") throw Error("incomplete_projection");
      session = owner.session;
      ownerMode = owner.mode;
      if (owner.metadata || (owner.local && envelope.type === "turn_context")) {
        usage = usageContext(usage, envelope.type, payload);
      }
      if (ownerMode === "fork_prefix" || ownerMode === "fork_local") {
        legacy = {
          session: envelope.type === "session_meta" ? string(payload.id) : legacy.session,
          usage: usageContext(legacy.usage, envelope.type, payload),
        };
      }
      if (Number(t) > 0) {
        oldest = oldest ? Math.min(oldest, Number(t)) : Number(t);
        newest = Math.max(newest, Number(t));
      }
      if (!owner.local) continue;
      if (envelope.type === "response_item") {
        if (!previouslyRead || Number(t) >= turnReplayAfter) {
          lines.push(...projectResults(policy, payload.type, payload.output,
            [session, string(payload.call_id), t, String(recordOffset)], previouslyRead));
        }
        const tool = details(payload);
        const recent = Number(t) >= turnReplayAfter;
        const assistant = payload.type === "message" && payload.role === "assistant";
        const labels = !previouslyRead || recent ? await longCommandLabels(tool) : "";
        const observedActionTurn = usage.turn && recent &&
          (payload.type === "function_call" || payload.type === "custom_tool_call" || tool.name === "web_search");
        const observedWait = recent && Boolean(tool.operations || tool.waitRequest || tool.waitResult || tool.waitPhase);
        if (!previouslyRead || (recent && assistant) || (ownerMode === "regular" && (tool.nested === "apply_patch" || observedActionTurn || observedWait || labels))) {
          const call = payload.type === "web_search_call" ? payload.id ?? payload.call_id : payload.call_id;
          const event = policy.codex(assistant ? "assistant_response" : string(payload.type), session, string(call), t, usage.turn, tool, labels);
          if (event) lines.push(event);
        }
      }
      if ((!previouslyRead || ownerMode === "fork_local") && envelope.type === "event_msg" && payload.type === "token_count") {
        const { last, cumulative, includesReasoning } = usageFacts(payload);
        const event = policy.codex_usage(session, t, usage.provider, usage.model, usage.turn, usage.forkedFrom,
          last, cumulative, includesReasoning);
        if (event) lines.push(event);
        if (ownerMode === "fork_local" && usage.turn && legacy.session === usage.forkedFrom) {
          const former = legacy.usage;
          const receipt = policy.codex_usage(legacy.session, t, former.provider, former.model, former.turn, former.forkedFrom,
            last, cumulative, includesReasoning);
          const retraction = policy.codex_usage_retraction(receipt, legacy.session, session, t);
          if (retraction) lines.push(retraction);
        }
      }
    }
    const next = offset + end + 1;
    const done = compressed ? eof && end === data.length - 1 : next === st.size;
    return { lines, oldest, newest, done,
      mark: { inode, offset: next, session, anchor: compressed ? "" : anchor(file, next), updated, size: st.size, done, usage, ownerMode,
        ...(ownerMode === "fork_prefix" || ownerMode === "fork_local" ? { legacy } : {}),
        replayedThrough: next < replayedThrough ? replayedThrough : undefined } };
  } finally {
    if (closeFile) closeSync(file);
  }
}

export async function captureCodex(lane: string, once: boolean) {
  const scope = scopeArg(process.env.PLOW_CAPTURE_SCOPE);
  const { PLOW_CODEX_ROOTS: roots, PLOW_CAPTURE_STATE: stateDir, PLOW_CAPTURE_SPOOL: spool } = process.env;
  if (!roots || !stateDir || !spool || !["live", "backfill"].includes(lane)) throw Error("Configure Codex capture roots, state and spool");
  mkdirSync(stateDir, { recursive: true, mode: 0o700 });
  const statePath = join(stateDir, "codex-" + scope + "-" + lane + ".json");
  const state = resume<CodexState>(statePath, { started: Date.now(), last: 0, oldest: 0, count: 0, paths: {} });
  const retries = state.retries ??= {};
  const policy = await capturePolicy(stateDir);
  const project = await fixturePolicy(stateDir);
  const events = await codexPolicy(stateDir);
  const match = commandMatcher(stateDir);
  const calls = await loadNestedCalls().catch(() => undefined);
  const details = (payload: Record<string, unknown>) => toolDetails(payload, match, calls);
  do {
    let eligible: number | null = null;
    let scanned = 0;
    let reason = "";
    let status = "retrying";
    let continuingRecentReplay = false;
    try {
      const { items, compressed } = codexInventory(roots.split(":").filter(Boolean));
      const now = Date.now();
      const replayAfter = now - projectionReplayAgeMs;
      const forkReplayAfter = now - forkUsageReplayAgeMs;
      const turnReplayAfter = now - actionTurnReplayAgeMs;
      const current = items.filter(item => lane === "backfill" || item.updated >= state.started || state.paths[item.id]);
      const forks = new Set(current.filter(({ id, updated }) => lane === "backfill" && updated >= forkReplayAfter &&
        state.paths[id] && needsForkUsageReplay(id, state.paths[id])).map(({ id }) => id));
      const repairing = new Set([...forks, ...current.filter(({ id }) => state.paths[id]?.repairingFork).map(({ id }) => id)]);
      const replay = new Set(current.filter(({ id, updated }) => {
        const mark = state.paths[id];
        const version = mark?.projectionRevision ?? 0;
        if (lane !== "backfill" || mark === undefined) return false;
        return forks.has(id) || (calls !== undefined &&
          ((version < patchProjectionRevision && updated >= replayAfter) ||
            (version < projectionRevision && updated >= turnReplayAfter)));
      }).map(({ id }) => id));
      eligible = compressed ? null : current.length;
      const pending = current.filter(item => {
        const mark = state.paths[item.id];
        return !mark?.done || !mark.usage || item.size !== mark.size || item.updated !== mark.updated ||
          replay.has(item.id);
      });
      scanned = current.length - pending.length;
      const queue = ordered(policy, pending.map(item => ({ ...item, retry: retries[item.id] })),
        lane === "backfill" ? replay : undefined, repairing);
      for (const file of queue.slice(0, 8)) {
        try {
          const previous = state.paths[file];
          const reproject = replay.has(file);
          const result = await codexFile(file, previous, reproject, project, events, details, turnReplayAfter);
          publish(join(spool, "codex"), scope + "-" + lane, result.lines, 1024);
          state.paths[file] = { ...result.mark, projectionRevision: calls ? projectionRevision : undefined,
            repairingFork: repairing.has(file) && !result.done ? true : undefined };
          delete retries[file];
          if (result.oldest) state.oldest = state.oldest ? Math.min(state.oldest, result.oldest) : result.oldest;
          state.newest = Math.max(state.newest ?? 0, result.newest);
          state.count += result.lines.length;
          scanned += Number(result.done);
          checkpoint(statePath, state);
          continuingRecentReplay ||= repairing.has(file) || (lane === "backfill" && policy.continues_recent_replay(
            result.done, reproject ? 0 : previous?.offset ?? 0, result.mark.offset, result.mark.updated, replayAfter));
        } catch (error) {
          retries[file] = Date.now();
          reason = error instanceof Error && ["record_limit", "incomplete_projection"].includes(error.message)
            ? error.message : "source_unavailable";
        }
      }
      if (compressed && !reason) reason = "unsupported_archive";
      status = reason ? "retrying" : scanned < current.length ? "working" : lane === "backfill" ? "complete" : "idle";
      if (!reason) state.last = Date.now();
      checkpoint(statePath, state);
    } catch (error) {
      reason = error instanceof Error && error.message === "bounded_inventory" ? "bounded_inventory" : "source_unavailable";
    }
    const observed = Date.now();
    health(policy, spool, "codex_history", scope, lane, status, observed, state.last, state.oldest, state.newest ?? 0, scanned, eligible, state.count, reason);
    publish(join(spool, "codex"), scope + "-" + lane, [
      policy.coverage(scope, "codex_coverage", lane, status, String(observed), state.oldest ? String(state.oldest) : "", state.last ? String(state.last) : ""),
    ], 1024);
    if (once && reason) process.exitCode = 1;
    if (!once) await wait(continuingRecentReplay && !reason ? 2_000 : 30_000);
  } while (!once);
}

if (import.meta.main) {
  await captureCodex(process.argv[2], process.argv[3] === "--once");
}
