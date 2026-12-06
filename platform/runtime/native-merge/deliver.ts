import { createHash, randomUUID } from "node:crypto";
import { closeSync, existsSync, fsyncSync, linkSync, openSync, readFileSync, readlinkSync, rmSync, symlinkSync, unlinkSync, writeFileSync } from "node:fs";
import { isAbsolute, join } from "node:path";
import { AppServer, object } from "../../../extract/harness/codex/source/lifecycle/app-server.ts";
import type { LokiEndpoint } from "../../../extract/loki.ts";
import { recoverNativeMergeDispatch } from "./recovery.ts";

export const dayMs = 86_400_000;

export type NativeMergeTarget = { socket: string; scope: string; sessionId: string };
type Submission = Omit<NativeMergeTarget, "socket">;
type Batch = { repository: string; pullRequests: string[]; sendBeforeMs: number };

export function validNativeTarget(target: NativeMergeTarget) {
  return typeof target.socket === "string" && isAbsolute(target.socket) && !/[:?#\r\n]/.test(target.socket) &&
    typeof target.scope === "string" && /^[a-zA-Z0-9_-]{1,48}$/.test(target.scope) &&
    typeof target.sessionId === "string" && /^[a-zA-Z0-9_:-]{1,128}$/.test(target.sessionId);
}

function missing(error: unknown) {
  return (error as NodeJS.ErrnoException).code === "ENOENT";
}

function syncDirectory(directory: string) {
  const fd = openSync(directory, "r");
  try { fsyncSync(fd); }
  finally { closeSync(fd); }
}

function lookupClaim(claim: string): Submission | undefined {
  try { return JSON.parse(readFileSync(claim, "utf8")); }
  catch (error) { if (!missing(error)) throw error; }
}

function claimBatch(directory: string, claim: string, identity: Submission) {
  const next = join(directory, `.${randomUUID()}.next`);
  try {
    const fd = openSync(next, "wx", 0o600);
    try {
      writeFileSync(fd, JSON.stringify(identity));
      fsyncSync(fd);
    } finally { closeSync(fd); }
    linkSync(next, claim);
    syncDirectory(directory);
  } finally { rmSync(next, { force: true }); }
}

function lockedBy(lock: string, batchId: string) {
  try { return readlinkSync(lock) === batchId; }
  catch (error) { if (missing(error)) return false; throw error; }
}

function reserveThread(directory: string, lock: string, batchId: string) {
  try {
    symlinkSync(batchId, lock);
    syncDirectory(directory);
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "EEXIST" || !lockedBy(lock, batchId)) {
      throw Error("Native Codex merge thread has a pending batch");
    }
  }
}

function releaseThread(directory: string, lock: string, batchId: string) {
  if (!lockedBy(lock, batchId)) return;
  unlinkSync(lock);
  syncDirectory(directory);
}

function prompt(batch: Batch, id: string) {
  return `Run $plow for ${batch.repository}. Merge batch ${id} covers PRs ${batch.pullRequests.join(", ")}.`;
}

export async function deliverNativeMerge(directory: string, target: NativeMergeTarget | undefined, batchId: string, batch: Batch,
    endpoint: LokiEndpoint) {
  if (!isAbsolute(directory) || !/^[a-f0-9]{64}$/.test(batchId) || (target && !validNativeTarget(target))) {
    throw Error("Invalid native merge dispatch settings");
  }
  const claim = join(directory, `${batchId}.json`);
  const prior = lookupClaim(claim);
  const owner = prior ?? target;
  if (!owner) throw Error("Native Codex merge target unavailable");
  const { scope, sessionId } = owner;
  const lockId = createHash("sha256").update(JSON.stringify([scope, sessionId])).digest("hex");
  const lock = join(directory, `${lockId}.thread`);
  const now = Date.now();
  const recovery = await recoverNativeMergeDispatch({ scope, sessionId, batchId }, batch.sendBeforeMs - dayMs, now, endpoint);
  if (recovery.finishedMs && recovery.turnId) {
    releaseThread(directory, lock, batchId);
    return { ...recovery, outcome: recovery.status, deliveryId: recovery.turnId };
  }
  if (recovery.status === "ambiguous") throw Error("Native Codex merge batch has competing submission receipts");
  if (recovery.status === "unavailable") throw Error("Native Codex merge batch evidence is unavailable");
  if (!target || prior || recovery.status !== "missing") throw Error("Native Codex merge batch awaits a terminal receipt");
  if (now >= batch.sendBeforeMs) throw Error("Native Codex merge batch expired before submission");

  reserveThread(directory, lock, batchId);
  let server: AppServer | undefined;
  const deadline = AbortSignal.timeout(10_000);
  const close = () => server?.close();
  deadline.addEventListener("abort", close, { once: true });
  try {
    server = new AppServer(target.socket);
    await server.connect(deadline, "plow-native-merge-dispatch");
    const metadata = object(await server.read("thread/read", { threadId: sessionId, includeTurns: false }).catch(() => undefined));
    const thread = object(metadata.thread);
    const status = object(thread.status);
    const current = thread.id === sessionId && status.type !== "notLoaded"
      ? thread : object(object(await server.resumeThread(sessionId)).thread);
    if (current.id !== sessionId || object(current.status).type !== "idle") throw Error("Native Codex merge thread is busy");
    if (Date.now() >= batch.sendBeforeMs) throw Error("Native Codex merge batch expired before submission");
    // App Server accepts duplicate client message IDs. Persist the one send claim before the RPC.
    claimBatch(directory, claim, { scope, sessionId });
    await server.startMergeTurn(sessionId, batchId, prompt(batch, batchId));
    throw Error("Native Codex merge batch awaits a terminal receipt");
  } finally {
    deadline.removeEventListener("abort", close);
    close();
    if (!existsSync(claim)) releaseThread(directory, lock, batchId);
  }
}
