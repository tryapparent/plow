import { clock, count, object, text, type HarnessRecord } from "../wire.ts";

type SourceRecord = Record<string, unknown>;

function usage(value: unknown) {
  const raw = object(value);
  if (!raw) return undefined;
  const cache = object(raw.cache_creation);
  const output = object(raw.output_tokens_details);
  const counters = {
    inputTokens: count(raw.input_tokens),
    cacheReadInputTokens: count(raw.cache_read_input_tokens),
    cacheCreationInputTokens: count(raw.cache_creation_input_tokens),
    cacheCreationEphemeral5mInputTokens: count(cache?.ephemeral_5m_input_tokens),
    cacheCreationEphemeral1hInputTokens: count(cache?.ephemeral_1h_input_tokens),
    outputTokens: count(raw.output_tokens),
    thinkingTokens: count(output?.thinking_tokens),
  };
  return Object.values(counters).some(value => value !== undefined) ? counters : undefined;
}

function modelUsage(value: unknown) {
  const raw = object(value);
  if (!raw) return undefined;
  const models = Object.keys(raw).sort().flatMap(key => {
    const model = text(key);
    const details = object(raw[key]);
    if (!model || !details) return [];
    return [{
      model,
      canonicalModel: text(details.canonicalModel),
      provider: text(details.provider),
      inputTokens: count(details.inputTokens),
      cacheReadInputTokens: count(details.cacheReadInputTokens),
      cacheCreationInputTokens: count(details.cacheCreationInputTokens),
      cacheCreationEphemeral5mInputTokens: count(details.cacheCreationEphemeral5mInputTokens),
      cacheCreationEphemeral1hInputTokens: count(details.cacheCreationEphemeral1hInputTokens),
      outputTokens: count(details.outputTokens),
      thinkingTokens: count(details.thinkingTokens),
    }];
  });
  return models.length ? models : undefined;
}

function boolean(value: unknown) {
  return typeof value === "boolean" ? value : undefined;
}

export function decodeClaude(record: SourceRecord): HarnessRecord[] {
  const transcriptSession = text(record.sessionId);
  const streamSession = text(record.session_id);
  const sessionId = transcriptSession ?? streamSession;
  if (!sessionId) return [];
  const base = {
    sessionId,
    timestampMs: clock(record.timestamp),
    nativeEventId: text(record.uuid),
    parentEventId: text(record.parentUuid),
    parentCallId: text(record.parent_tool_use_id),
    agentId: text(record.agentId) ?? text(record.agent_id),
    wireFormat: transcriptSession ? "transcript" : "stream_json",
  };

  if (record.type === "result" && streamSession) {
    return [{
      ...base,
      kind: "session_result",
      subtype: text(record.subtype),
      userEventId: text(record.user_message_uuid),
      turnCount: count(record.num_turns),
      durationMs: count(record.duration_ms),
      apiDurationMs: count(record.duration_api_ms),
      ttftMs: count(record.ttft_ms),
      ttftStreamMs: count(record.ttft_stream_ms),
      isError: boolean(record.is_error),
      usage: usage(record.usage),
      modelUsage: modelUsage(record.modelUsage),
    }];
  }

  if (record.type !== "assistant" && record.type !== "user") return [];
  const message = object(record.message);
  if (!message) return [];
  const messageReceipt = {
    ...base,
    messageId: text(message.id),
    requestId: text(record.requestId),
    model: text(message.model),
    isReplay: boolean(record.isReplay),
  };
  const rows: HarnessRecord[] = [];
  if (record.type === "assistant") {
    const counters = usage(message.usage);
    if (counters) rows.push({ ...messageReceipt, kind: "message_usage", usage: counters });
  }
  if (!Array.isArray(message.content)) return rows;
  for (const entry of message.content) {
    const block = object(entry);
    if (!block) continue;
    if (record.type === "assistant" && block.type === "tool_use") {
      const callId = text(block.id);
      if (callId) rows.push({ ...messageReceipt, kind: "tool_use", callId, toolName: text(block.name) });
    } else if (record.type === "user" && block.type === "tool_result") {
      const callId = text(block.tool_use_id);
      if (callId) rows.push({ ...messageReceipt, kind: "tool_result", callId, isError: boolean(block.is_error) });
    }
  }
  return rows;
}
