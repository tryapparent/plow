import assert from "node:assert/strict";

export function responseFixtures(recent) {
  return [
    recent("response_item", { type: "message", role: "assistant", content: [{ type: "output_text", text: "PRIVATE_FIXTURE" }] }),
    recent("response_item", { type: "message", role: "user", content: [{ type: "input_text", text: "PRIVATE_FIXTURE" }] }),
  ];
}

export const responseSelector =
  '{plow_source="codex_history"} |= "assistant_response" | json response_kind="kind" | response_kind="assistant_response"';

export function verifyResponses(responses) {
  assert.equal(responses.partial,false);
  assert.ok(responses.evidence.length >= 1);
  assert.equal(new Set(responses.evidence.map(({record})=>record.eventId)).size,1);
  for (const {record,reference} of responses.evidence) {
    assert.equal(record.sessionId,"fixture-replay-turn");
    assert.equal(record.turnId,"fixture-retained-turn");
    assert.equal(reference.timestampNs,String(BigInt(record.timestampMs)*1000000n));
    assert.equal(record.content,undefined);
    assert.equal(record.role,undefined);
  }
  assert.doesNotMatch(JSON.stringify(responses), /PRIVATE_FIXTURE/);
}
