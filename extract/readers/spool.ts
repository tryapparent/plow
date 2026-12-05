import { closeSync, fsyncSync, linkSync, mkdirSync, openSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { createHash, randomUUID } from "node:crypto";
import { buildPolicy, loadPolicy } from "../../platform/enablement/bend/compiler.ts";

export type WireList<T> = { $: "Nil" } | { $: "Con"; head: T; tail: WireList<T> };
type Target = { $: "Target"; id: string; updated: number; replayRetry: boolean };

export function wireList<T>(items: T[]): WireList<T> {
  return items.reduceRight<WireList<T>>((tail, head) => ({ $: "Con", tail, head }), { $: "Nil" });
}

export type Capture = {
  health(...fields: string[]): string;
  coverage(...fields: string[]): string;
  poll_priority(updated: number, retry: number, now: number): number;
  inventory(items: WireList<Target>): WireList<{ id: string }>;
  backfill_inventory(items: WireList<Target>): WireList<{ id: string }>;
  continues_recent_replay(done: boolean, prior: number, next: number, updated: number, recentAfter: number): boolean;
};

export async function capturePolicy(scratch: string) {
  const path = process.env.PLOW_CAPTURE_MODULE ?? await buildPolicy(scratch, new URL("./capture.bend", import.meta.url), "capture.mjs");
  return loadPolicy<Capture>(path);
}

function durableFile(path: string, content: string, immutable: boolean) {
  const directory = resolve(path, "..");
  mkdirSync(directory, { recursive: true, mode: 0o700 });
  const stage = join(directory, "." + randomUUID() + ".next");
  try {
    const file = openSync(stage, "wx", 0o600);
    try {
      writeFileSync(file, content);
      fsyncSync(file);
    } finally {
      closeSync(file);
    }
    if (immutable) {
      try { linkSync(stage, path); }
      catch (error) { if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error; }
    } else {
      renameSync(stage, path);
    }
    const folder = openSync(directory, "r");
    try { fsyncSync(folder); }
    finally { closeSync(folder); }
  } finally {
    rmSync(stage, { force: true });
  }
}

export function chunkWire(body: string, fingerprintBytes: number) {
  const digest = createHash("sha256").update(body).digest("hex");
  const field = '{"chunkId":"' + digest + '",';
  const padding = fingerprintBytes - Buffer.byteLength(body) - field.length + 1;
  const wire = fingerprintBytes ? field + " ".repeat(Math.max(0, padding)) + body.slice(1) : body;
  return { digest, wire };
}

export function publish(directory: string, prefix: string, lines: string[], fingerprintBytes = 0) {
  if (!lines.length) return;
  const { digest, wire } = chunkWire(lines.join("\n") + "\n", fingerprintBytes);
  const version = fingerprintBytes ? "-v2-" : "-";
  durableFile(join(directory, prefix + version + digest + ".jsonl"), wire, true);
}

export function checkpoint(path: string, value: unknown) {
  durableFile(path, JSON.stringify(value) + "\n", false);
}

export function resume<T>(path: string, initial: T): T {
  try { return JSON.parse(readFileSync(path, "utf8")) as T; }
  catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
    return initial;
  }
}

export function ordered(policy: Capture, items: { id: string; updated: number; retry?: number }[],
    replay?: ReadonlySet<string>, reserved?: ReadonlySet<string>) {
  const output: string[] = [];
  const now = Date.now();
  const ranked = wireList<Target>(items.map(({ id, updated, retry }) => ({
    $: "Target", id, updated: policy.poll_priority(updated, retry ?? 0, now),
    replayRetry: reserved?.has(id) === true || ((retry ?? 0) > 0 && replay?.has(id) === true),
  })));
  for (let list = replay ? policy.backfill_inventory(ranked) : policy.inventory(ranked);
    list.$ === "Con"; list = list.tail) output.push(list.head.id);
  return output;
}

export function scopeArg(value: string | undefined) {
  if (!value || !/^[a-zA-Z0-9_-]{1,48}$/.test(value)) throw Error("Set a safe PLOW_CAPTURE_SCOPE alias");
  return value;
}

export function health(policy: Capture, spool: string, collector: string, scope: string, lane: string, status: string,
  observed: number, last: number, oldest: number, newest: number, scanned: number, eligible: number | null, ingested: number, reason: string) {
  const known = (value: number | null) => value === null ? "" : String(value);
  const line = policy.health(collector, scope, lane, status, String(observed), last ? String(last) : "",
    newest ? String(newest) : "", oldest ? String(oldest) : "", known(scanned), known(eligible), known(ingested),
    collector === "t3" ? "thread" : "session", reason);
  publish(join(spool, "health"), collector + "-" + scope + "-" + lane, [line]);
}

export function array(input: unknown, cap: number) {
  if (!Array.isArray(input) || input.length > cap) throw Error("bounded_inventory");
  return input.map(value => {
    if (!value || typeof value !== "object" || Array.isArray(value)) throw Error("Invalid source row");
    return value as Record<string, unknown>;
  });
}
