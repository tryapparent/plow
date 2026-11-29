import { count, object, text, type HarnessRecord } from "../wire.ts";

function stepUsage(value: unknown) {
  const counters = object(value);
  if (!counters) return undefined;
  return {
    input_tokens: count(counters.input_tokens),
    output_tokens: count(counters.output_tokens),
    thinking_tokens: count(counters.thinking_tokens),
    cache_read_tokens: count(counters.cache_read_tokens),
    total_tokens: count(counters.total_tokens),
  };
}

function durationSeconds(value: unknown) {
  return typeof value === "number" && Number.isFinite(value) && value >= 0 ? value : undefined;
}

export function decodeAntigravity(record: Record<string, unknown>): HarnessRecord[] {
  if (record.event === "init") {
    const sessionId = text(record.conversation_id);
    if (!sessionId) return [];
    return [{
      kind: "antigravity_init",
      sessionId,
      timestampMs: null,
      model: text(object(record.init)?.model),
      agent: text(object(record.init)?.agent),
    }];
  }

  if (record.event === "step_update") {
    const step = object(record.step_update);
    if (!step) return [];
    const sessionId = text(step.conversation_id);
    if (!sessionId) return [];
    const tool = object(step.tool_info);
    const subagents = object(step.subagent_info)?.subagents;
    const children = Array.isArray(subagents) ? subagents.flatMap(value => {
      const child = object(value);
      const conversationId = text(child?.conversation_id);
      return conversationId ? [{ conversationId, typeName: text(child?.type_name), role: text(child?.role) }] : [];
    }) : undefined;
    return [{
      kind: "antigravity_step",
      sessionId,
      timestampMs: null,
      stepIndex: count(step.step_index),
      state: text(step.state),
      stepType: text(step.step_type),
      toolName: text(step.tool_name) ?? text(tool?.name),
      toolErrorType: text(object(tool?.error)?.type),
      durationSeconds: durationSeconds(step.duration_seconds),
      subagents: children,
      usage: stepUsage(step.usage),
    }];
  }

  if (record.event === "result") {
    const result = object(record.result);
    if (!result) return [];
    const sessionId = text(result.conversation_id);
    if (!sessionId) return [];
    return [{
      kind: "antigravity_result",
      sessionId,
      timestampMs: null,
      status: text(result.status),
      numTurns: count(result.num_turns),
      durationSeconds: durationSeconds(result.duration_seconds),
      usage: stepUsage(result.usage),
    }];
  }

  return [];
}
