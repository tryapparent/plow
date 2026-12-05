import assert from "node:assert/strict";

export function longCommandFixtures() {
  const command = "npm test " + "PRIVATE_FIXTURE ".repeat(700);
  const call = {
    timestamp: "2025-06-03T12:00:12.900Z", type: "response_item",
    payload: { type: "custom_tool_call", name: "exec", call_id: "fixture-long-command",
      input: `text(await tools.exec_command(${JSON.stringify({cmd: command})}));` },
  };
  const longShell = (id, cmd) => JSON.stringify({
    ...call, payload: { ...call.payload, call_id: id,
      input: `text(await tools.exec_command(${JSON.stringify({cmd})}));` },
  });
  const privateBody = "PRIVATE_FIXTURE ".repeat(120);
  return [JSON.stringify(call),
    longShell("fixture-long-pipeline", `printf '%s' '${privateBody}' | head -1\ncat private-path\ngit status --short`),
    longShell("fixture-long-unknown", `printf '%s' '${privateBody}' | unknown-fixture-command private-path`),
    longShell("fixture-long-conditional", `printf '%s' '${privateBody}' && git status`)];
}

export function verifyCommandLabels(evidence, turnId) {
  const longCommand = evidence.find(row => row.record.callId === "fixture-long-command");
  assert.ok(longCommand);
  assert.equal(longCommand.record.toolInput, "exec_command: npm test [arguments omitted]");
  assert.equal(longCommand.record.commandLabels, "npm test");
  assert.equal(longCommand.record.toolInputRevision, 2);
  assert.equal(longCommand.record.turnId, turnId);
  const longPipeline = evidence.find(row => row.record.callId === "fixture-long-pipeline");
  assert.equal(longPipeline.record.toolInput, "exec_command: [input redacted]");
  assert.equal(longPipeline.record.commandLabels, "printf | head; cat; git status");
  assert.equal(longPipeline.syntax.hasError, false);
  assert.ok(!JSON.stringify(longPipeline.syntax).includes("PRIVATE_FIXTURE"));
  assert.ok(!JSON.stringify(longPipeline.record).includes("PRIVATE_FIXTURE"));
  assert.ok(!JSON.stringify(longPipeline.record).includes("private-path"));
  const longUnknown = evidence.find(row => row.record.callId === "fixture-long-unknown");
  assert.equal(longUnknown.record.commandLabels, undefined);
  const longConditional = evidence.find(row => row.record.callId === "fixture-long-conditional");
  assert.equal(longConditional.record.toolInput, "exec_command: [input redacted]");
  assert.equal(longConditional.record.commandLabels, undefined);
}
