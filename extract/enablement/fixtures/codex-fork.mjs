export function forkRollouts(base) {
  const parent = "fixture-fork-parent";
  const child = "fixture-fork-child";
  const unbound = "fixture-fork-unbound";
  const event = (ms, type, payload) => ({ timestamp: new Date(base + ms).toISOString(), type, payload });
  const metadata = (ms, id, fields) => event(ms, "session_meta", {
    id, instructions: "PRIVATE_FIXTURE", model_provider: "openai", ...fields,
  });
  const settings = (ms, thread_id) => event(ms, "event_msg", { type: "thread_settings_applied", thread_id });
  const turn = (ms, turn_id) => event(ms, "turn_context", { turn_id, model: "gpt-6.2-sol" });
  const action = (ms, call_id) => event(ms, "response_item", { type: "function_call", name: "apply_patch", call_id });
  const usage = (ms, total, input = 125) => event(ms, "event_msg", { type: "token_count", info: {
    last_usage_includes_reasoning: true,
    last_token_usage: { input_tokens: input, cached_input_tokens: 100, cache_write_input_tokens: 0,
      output_tokens: 150 - input, reasoning_output_tokens: 18, total_tokens: 150 },
    total_token_usage: { total_tokens: total },
  } });
  const parentRecords = [metadata(0, parent), turn(1, "parent-turn"), usage(40, 150)];
  const prefix = [metadata(10, child, { forked_from_id: parent }),
    metadata(11, parent, { model_provider: "copied-provider" }), settings(12, parent),
    turn(16, "copied-turn"), action(17, "copied-action"), usage(18, 300)];
  const local = [settings(20, child), turn(24, "child-turn"), usage(30, 450),
    metadata(31, child), action(35, "child-action"), usage(40, 600, 120), usage(50, 600, 120)];
  const ambiguous = [metadata(10, unbound, { forked_from_id: parent }), ...prefix.slice(1), ...local];
  return { parent, child, parentRecords, prefix, local, ambiguous };
}

export function rolloutLines(events) {
  return events.map(event => JSON.stringify(event) + "\n").join("");
}
