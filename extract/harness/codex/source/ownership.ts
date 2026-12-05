import { basename } from "node:path";

type Checkpoint = { session: string; ownerMode?: string; legacy?: unknown };

export function needsForkUsageReplay(path: string, mark: Checkpoint) {
  // An old checkpoint can hold an embedded parent's ID. The filename
  // schedules a reread only. The rollout proves ownership.
  const oldMisassigned = mark.ownerMode === undefined && mark.session && !basename(path).includes(mark.session);
  return !mark.legacy && (mark.ownerMode === "fork_local" || mark.ownerMode === "fork_prefix" || oldMisassigned);
}
