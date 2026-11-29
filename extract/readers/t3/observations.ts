import { join } from "node:path";
import { publish } from "../fixture.ts";
import { ms, text } from "./history.ts";

export type ThreadObservationPolicy = {
  thread_observation(...fields: string[]): string;
  thread_observation_admission(...fields: string[]): string;
  thread_observation_coverage(...fields: string[]): string;
};

const threadLimit = 511;

function optionalObject(input: unknown): Record<string, unknown> {
  return input && typeof input === "object" && !Array.isArray(input) ? input as Record<string, unknown> : {};
}

function wireFlag(input: unknown) {
  return typeof input === "boolean" ? String(input) : "";
}

export function stageThreadObservations(policy: ThreadObservationPolicy, spool: string, scope: string, entries: Record<string, unknown>[], observed: number) {
  const active = new Map<string, string[]>();
  const recent = new Map<string, string[]>();
  let candidates = 0;
  const seen = String(observed);
  for (const entry of entries) {
    const request = optionalObject(entry.pendingRuntimeRequest);
    const id = text(entry.id);
    const status = text(entry.status);
    const activeRun = text(entry.activeRunId);
    const activity = text(entry.activityRunStatus);
    const blocked = wireFlag(entry.blockedOnThreadWait);
    const kind = text(request.kind);
    const blocking = wireFlag(request.blocking);
    const revision = ms(entry.updatedAt);
    const admission = policy.thread_observation_admission(id, status, activeRun, activity, blocked, kind, blocking, revision, seen);
    if (!admission) continue;
    candidates++;
    const selected = admission === "active" ? active : recent;
    if (selected.size >= threadLimit || selected.has(id)) continue;
    selected.set(id, [scope, id, text(entry.title), status, seen, revision, text(entry.latestRunId),
      ms(entry.latestRunRequestedAt), ms(entry.latestRunStartedAt), ms(entry.latestRunCompletedAt),
      activeRun, activity, ms(entry.activityRunStartedAt), blocked, kind, ms(request.createdAt), blocking,
      ms(entry.archivedAt), ms(entry.settledAt), text(entry.settledOverride)]);
  }
  const eligible = [...active.values(), ...[...recent.entries()].filter(([id]) => !active.has(id)).map(([, fields]) => fields)];
  const lines = eligible.slice(0, threadLimit).map(fields => policy.thread_observation(...fields)).filter(Boolean);
  lines.push(policy.thread_observation_coverage(scope, seen, String(entries.length), String(candidates), String(lines.length)));
  publish(join(spool, "t3-observations"), scope, lines, 128);
}
