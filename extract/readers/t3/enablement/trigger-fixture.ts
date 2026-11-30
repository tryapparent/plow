import assert from "node:assert/strict";

export function triggerItems(id: string, now: string) {
  const trigger = (thread: string, id: string, type: string, createdBy: string, creationSource: string) => ({
    id, threadId: thread, runId: thread + "-run", type, createdBy, creationSource,
    startedAt: now, updatedAt: now, text: "private trigger input",
  });
  return [
    trigger(id, "typed", "user_message", "user", "web"),
    trigger(id, "mcp", "user_message", "user", "mcp"),
    { ...trigger(id, "scheduled", "user_message", "agent", "mcp"), scheduledTaskId: "private-task-id", senderThreadId: "private-sender-id" },
    { ...trigger(id, "handoff", "user_message", "agent", "mcp"), senderThreadId: "private-sender-id" },
    { ...trigger(id, "self", "user_message", "agent", "mcp"), senderThreadId: id },
    trigger(id, "no-sender", "user_message", "agent", "mcp"),
    trigger(id, "delivery", "notification", "", ""),
    trigger("other", "foreign-trigger", "user_message", "user", "web"),
  ];
}

export function assertTriggers(rows: { eventId: string; kind: string; threadKey?: string; t3RunId?: string; startedMs?: number }[], clock: string) {
  const triggers = rows.filter(row => row.eventId.startsWith("fixture:trigger:"));
  assert.deepEqual(triggers.map(row => [row.eventId, row.kind]).sort(), [
    ["fixture:trigger:delivery", "t3_notification"], ["fixture:trigger:handoff", "t3_agent_handoff"],
    ["fixture:trigger:scheduled", "t3_scheduled_trigger"], ["fixture:trigger:typed", "t3_human_input"],
  ]);
  assert.ok(triggers.every(row => row.threadKey === "fixture:thread-active" && row.t3RunId === "thread-active-run"
    && row.startedMs === Date.parse(clock)));
  assert.doesNotMatch(JSON.stringify(rows), /private trigger input|private-task-id|private-sender-id/);
}
