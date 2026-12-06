import assert from "node:assert/strict";
import { readCodexActions, readTraceSource } from "../../loki.ts";

export function responseFixtures(recent) {
  return [
    recent("response_item", { type: "message", role: "assistant", content: [{ type: "output_text", text: "PRIVATE_FIXTURE" }] }),
    recent("response_item", { type: "message", role: "user", content: [{ type: "input_text", text: "PRIVATE_FIXTURE" }] }),
  ];
}

const responseSelector =
  '{plow_source="codex_history"} |= "assistant_response" | json response_kind="kind" | response_kind="assistant_response"';

function verifyResponses(responses) {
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

export async function verifySpendResponses(recent, endpoint) {
  const responses = await readTraceSource(recent, endpoint, responseSelector);
  verifyResponses(responses);
  const actions = await readCodexActions(recent, endpoint, { assistantResponses: true });
  const receipts = actions.evidence.filter(({record}) => record.kind === "assistant_response");
  verifyResponses({ partial: actions.partial, evidence: receipts });
  assert.deepEqual(receipts.map(({reference}) => reference), responses.evidence.map(({reference}) => reference));
}
