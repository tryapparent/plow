import { closeSync, constants, createReadStream, fstatSync, lstatSync, mkdirSync, openSync, readdirSync, readSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import { createHash } from "node:crypto";
import { createGunzip, createZstdDecompress } from "node:zlib";
import { setTimeout as wait } from "node:timers/promises";
import { buildPolicy, loadPolicy } from "../../../platform/enablement/bend/compiler.ts";
import { capturePolicy, checkpoint, health, ordered, publish, resume, scopeArg, type WireList } from "../../readers/spool.ts";

import { decode, noToolDetails, toolDetails, usageContext, usageFacts, type ToolDetails, type UsageContext } from "./input.ts";
import { commandMatcher } from "./command-match.ts";
import { loadNestedCalls } from "./script.ts";
import { decodeResult } from "./results/input.ts";

type CodexPolicy = {
  codex(kind: string, session: string, call: string, clock: string, turn: string, details: ToolDetails): string;
  codex_push_result(session: string, call: string, clock: string, offset: string, exit: string,
    lines: NonNullable<ReturnType<typeof decodeResult>>["lines"]): string;
  codex_usage(session: string, clock: string, provider: string, model: string, turn: string, forkedFrom: string,
    last: ReturnType<typeof usageFacts>["last"], cumulative: ReturnType<typeof usageFacts>["cumulative"],
    includesReasoning: string): string;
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
const projectionRevision = 3;
const projectionReplayAgeMs = (7 * 24 + 1) * 60 * 60 * 1000;
const actionTurnReplayAgeMs = 48 * 60 * 60 * 1000;

type Mark = { inode: string; offset: number; session: string; anchor: string; updated: number; size: number; done: boolean;
  usage?: UsageContext; ownerMode?: OwnerMode; projectionRevision?: number; replayedThrough?: number };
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

async function archiveBytes(file: number, offset: number, limit: number, zstd: boolean) {
  const input = createReadStream("", { fd: file, start: 0 });
  const closed = new Promise<void>(resolve => input.once("close", resolve));
  const decoder = zstd ? createZstdDecompress() : createGunzip();
  const forward = (error: Error) => decoder.destroy(error);
  input.on("error", forward);
  input.pipe(decoder);
  const chunks: Buffer[] = [];
  let position = 0;
  try {
    for await (const block of decoder) {
      const end = position + block.length;
      if (offset < end) chunks.push(block.subarray(Math.max(0, offset - position), Math.min(block.length, offset + limit - position)));
      position = end;
      if (position >= offset + limit) return { data: Buffer.concat(chunks), eof: false };
    }
    return { data: Buffer.concat(chunks), eof: true };
  } finally {
    input.destroy();
    decoder.destroy();
    await closed;
  }
}

async function extendArchive(path: string, prior: ReturnType<typeof fstatSync>, offset: number, zstd: boolean) {
  const file = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  try {
    const st = fstatSync(file);
    if (!st.isFile() || st.dev !== prior.dev || st.ino !== prior.ino ||
        st.size !== prior.size || st.mtimeMs !== prior.mtimeMs) throw Error("source_unavailable");
  } catch (error) {
    closeSync(file);
    throw error;
  }
  return archiveBytes(file, offset, (64 << 20) + 1, zstd);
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
      if (Number(t) > 0) {
        oldest = oldest ? Math.min(oldest, Number(t)) : Number(t);
        newest = Math.max(newest, Number(t));
      }
      if (!owner.local) continue;
      if (envelope.type === "response_item") {
        if (!previouslyRead) {
          const result = decodeResult(payload.type, payload.output);
          if (result) {
            const receipt = policy.codex_push_result(session, string(payload.call_id), t, String(recordOffset), result.exit, result.lines);
            if (receipt) lines.push(receipt);
          }
        }
        const tool = details(payload);
        const observedActionTurn = usage.turn !== "" && Number(t) >= turnReplayAfter &&
          (payload.type === "function_call" || payload.type === "custom_tool_call");
        const observedWait = Number(t) >= turnReplayAfter && Boolean(tool.waitRequest || tool.waitResult || tool.waitPhase);
        if (!previouslyRead || (ownerMode === "regular" && (tool.nested === "apply_patch" || observedActionTurn || observedWait))) {
          const event = policy.codex(string(payload.type), session, string(payload.call_id), t, usage.turn, tool);
          if (event) lines.push(event);
        }
      }
      if (!previouslyRead && envelope.type === "event_msg" && payload.type === "token_count") {
        const { last, cumulative, includesReasoning } = usageFacts(payload);
        const event = policy.codex_usage(session, t, usage.provider, usage.model, usage.turn, usage.forkedFrom,
          last, cumulative, includesReasoning);
        if (event) lines.push(event);
      }
    }
    const next = offset + end + 1;
    const done = compressed ? eof && end === data.length - 1 : next === st.size;
    return { lines, oldest, newest, done,
      mark: { inode, offset: next, session, anchor: compressed ? "" : anchor(file, next), updated, size: st.size, done, usage, ownerMode,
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
      const turnReplayAfter = now - actionTurnReplayAgeMs;
      const current = items.filter(item => lane === "backfill" || item.updated >= state.started || state.paths[item.id]);
      const replay = new Set(current.filter(({ id, updated }) => {
        const mark = state.paths[id];
        const version = mark?.projectionRevision ?? 0;
        return calls && lane === "backfill" && mark !== undefined &&
          ((version < patchProjectionRevision && updated >= replayAfter) ||
            (version < projectionRevision && updated >= turnReplayAfter));
      }).map(({ id }) => id));
      eligible = compressed ? null : current.length;
      const pending = current.filter(item => {
        const mark = state.paths[item.id];
        return !mark?.done || !mark.usage || item.size !== mark.size || item.updated !== mark.updated ||
          replay.has(item.id);
      });
      scanned = current.length - pending.length;
      const queue = ordered(policy, pending.map(item => ({ ...item, retry: retries[item.id] })), lane === "backfill" ? replay : undefined);
      for (const file of queue.slice(0, 8)) {
        try {
          const previous = state.paths[file];
          const reproject = replay.has(file);
          const result = await codexFile(file, previous, reproject, project, events, details, turnReplayAfter);
          publish(join(spool, "codex"), scope + "-" + lane, result.lines, 1024);
          state.paths[file] = { ...result.mark, projectionRevision: calls ? projectionRevision : undefined };
          delete retries[file];
          if (result.oldest) state.oldest = state.oldest ? Math.min(state.oldest, result.oldest) : result.oldest;
          state.newest = Math.max(state.newest ?? 0, result.newest);
          state.count += result.lines.length;
          scanned += Number(result.done);
          checkpoint(statePath, state);
          continuingRecentReplay ||= lane === "backfill" && policy.continues_recent_replay(
            result.done, reproject ? 0 : previous?.offset ?? 0, result.mark.offset, result.mark.updated, replayAfter);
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
