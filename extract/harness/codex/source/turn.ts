export type TurnPolicy = {
  codex_turn(kind: string, scope: string, session: string, turn: string, root: string, clock: string,
    started: string, completed: string, failed: boolean): string;
  merge_submission(event: string, kind: string, scope: string, session: string, owner: string, turn: string,
    item: string, client: string, clock: string, completed: string): string;
};

const object = (value: unknown) => (value && typeof value === "object" ? value as Record<string, unknown> : {});
const text = (value: unknown) => typeof value === "string" ? value : "";
const clock = (value: unknown) => typeof value === "number" && Number.isSafeInteger(value) ? String(value) : "";

export function turnReceipt(policy: TurnPolicy, scope: string, session: string, payload: Record<string, unknown>, at: string) {
  const kind = text(payload.type);
  const turn = text(payload.turn_id);
  if (kind === "item_completed") {
    const item = object(payload.item);
    return policy.merge_submission(kind, text(item.type), scope, session, text(payload.thread_id), turn,
      text(item.id), text(item.client_id), at, clock(payload.completed_at_ms));
  }
  return policy.codex_turn(kind, scope, session, turn, text(payload.root_turn_id), at,
    clock(payload.started_at), clock(payload.completed_at), typeof object(payload.error).message === "string");
}
