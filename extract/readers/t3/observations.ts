import { join } from "node:path";
import { publish } from "../fixture.ts";
import { ms, text } from "./history.ts";

export type ThreadObservationPolicy = { thread_observation(...fields: string[]): string };

function optionalObject(input: unknown): Record<string, unknown> {
  return input && typeof input === "object" && !Array.isArray(input) ? input as Record<string, unknown> : {};
}

function wireFlag(input: unknown) {
  return typeof input === "boolean" ? String(input) : "";
}

export function stageThreadObservations(policy: ThreadObservationPolicy, spool: string, scope: string, entries: Record<string, unknown>[], observed: number) {
  const lines: string[] = [];
  for (const entry of entries) {
    const session = optionalObject(entry.session);
    const turn = optionalObject(entry.latestTurn);
    const ownSession = session.threadId === entry.id ? session : {};
    const line = policy.thread_observation(scope, text(entry.id), text(entry.title), text(ownSession.status), String(observed),
      ms(entry.updatedAt), ms(ownSession.updatedAt), text(turn.turnId), text(turn.state), ms(turn.requestedAt), ms(turn.startedAt),
      ms(turn.completedAt), wireFlag(entry.hasPendingApprovals), wireFlag(entry.hasPendingUserInput), text(entry.backgroundLiveness),
      ms(entry.archivedAt), ms(entry.settledAt), text(entry.settledOverride));
    if (!line) continue;
    lines.push(line);
    if (lines.length === 256) publish(join(spool, "t3-observations"), scope, lines.splice(0), 128);
  }
  publish(join(spool, "t3-observations"), scope, lines, 128);
}
