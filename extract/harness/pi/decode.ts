import { clock, count, object, text, type HarnessRecord } from "../wire.ts";

function nativeCall(value: unknown) {
  return typeof value === "string" && /^[A-Za-z0-9_./:@%+|=-]{1,768}$/.test(value) ? value : undefined;
}

function usage(value: unknown) {
  const raw = object(value);
  if (!raw) return undefined;
  return {
    input: count(raw.input),
    output: count(raw.output),
    cacheRead: count(raw.cacheRead),
    cacheWrite: count(raw.cacheWrite),
    cacheWrite1h: count(raw.cacheWrite1h),
    reasoning: count(raw.reasoning),
    totalTokens: count(raw.totalTokens),
  };
}

export function piSession() {
  let sessionId: string | undefined;
  return (entry: Record<string, unknown>): HarnessRecord[] | undefined => {
    const nativeEventId = text(entry.id);
    const timestampMs = clock(entry.timestamp);
    if (entry.type === "session") {
      if (!nativeEventId || sessionId) throw Error("Expected one Pi session per stream");
      sessionId = nativeEventId;
      return [{ kind: "pi_session", sessionId, timestampMs, version: count(entry.version) }];
    }
    if (!sessionId || !nativeEventId) return undefined;
    const base = { sessionId, nativeEventId, timestampMs, parentEventId: text(entry.parentId) };
    if (entry.type === "usage" || entry.type === "compaction") {
      const counters = usage(entry.usage);
      return counters ? [{
        ...base, kind: "pi_usage", usageKind: text(entry.kind) ?? entry.type, usage: counters,
        model: text(entry.model), provider: text(entry.provider),
      }] : [];
    }
    if (entry.type !== "message") return [];
    const message = object(entry.message);
    if (!message) return undefined;
    const messageTimestampMs = count(message.timestamp);
    const counters = usage(message.usage);
    if (message.role === "toolResult") {
      const callId = nativeCall(message.toolCallId);
      if (!callId) return undefined;
      const nested = object(message.nestedCalls);
      const calls = Array.isArray(nested?.calls) ? nested.calls.flatMap(value => {
        const call = object(value);
        const id = nativeCall(call?.id);
        return id ? [{ id, name: text(call?.name), status: text(call?.status), durationMs: count(call?.durationMs) }] : [];
      }) : undefined;
      return [{
        ...base, kind: "pi_tool_result", messageTimestampMs, callId, toolName: text(message.toolName),
        isError: typeof message.isError === "boolean" ? message.isError : undefined,
        usage: counters,
        nestedCalls: calls ? { calls, complete: typeof nested?.complete === "boolean" ? nested.complete : undefined } : undefined,
      }];
    }
    if (message.role !== "assistant") return [];
    const assistant = {
      ...base, messageTimestampMs, model: text(message.model), provider: text(message.provider),
      api: text(message.api), stopReason: text(message.stopReason),
      responseId: nativeCall(message.responseId), responseModel: text(message.responseModel),
    };
    const rows: HarnessRecord[] = [];
    if (counters) rows.push({ ...assistant, kind: "pi_message_usage", usage: counters });
    if (Array.isArray(message.content)) {
      for (const content of message.content) {
        const block = object(content);
        const callId = nativeCall(block?.id);
        if (block?.type === "toolCall" && callId) {
          rows.push({ ...assistant, kind: "pi_tool_call", callId, toolName: text(block.name), toolNamespace: text(block.namespace) });
        }
      }
    }
    return rows;
  };
}
