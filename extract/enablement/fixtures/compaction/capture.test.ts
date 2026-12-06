import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { appendFileSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { buildPolicies } from "../../../../platform/enablement/bend/compiler.ts";

test("Codex capture proves a paid compaction across a collector restart", async t => {
  const dir = mkdtempSync("/tmp/apparent-dev-plow-compaction-fixture-");
  t.after(() => rmSync(dir,{recursive:true,force:true}));
  const policyPath = "../../../harness/codex/";
  await buildPolicies(dir,[
    [new URL(policyPath+"rollout.bend",import.meta.url),"collect.mjs"],
    [new URL(policyPath+"receipt.bend",import.meta.url),"codex.mjs"],
    [new URL("../../../readers/capture.bend",import.meta.url),"capture.mjs"],
  ]);
  const rollouts = join(dir,"rollout-usage.jsonl");
  const spool = join(dir,"spool");
  const state = join(dir,"state");
  const scope = "fixture";
  const env = {...process.env,PLOW_CAPTURE_SCOPE:scope,PLOW_CODEX_ROOTS:rollouts,PLOW_CAPTURE_STATE:state,
    PLOW_CAPTURE_SPOOL:spool,PLOW_CODEX_MODULE:join(dir,"codex.mjs"),PLOW_CAPTURE_MODULE:join(dir,"capture.mjs"),
    PLOW_COLLECT_MODULE:join(dir,"collect.mjs")};
  const capture = () => execFileSync(process.execPath,[fileURLToPath(new URL(policyPath+"read.ts",import.meta.url)),
    "backfill","--once"],{env,timeout:15_000});
  const at = Date.now()-60_000;
  const call = (ms: number, kind: string, payload: unknown) =>
    JSON.stringify({timestamp:new Date(at+ms).toISOString(),type:kind,payload})+"\n";
  const tokens = (input: number, output: number, total = input+output) => ({
    input_tokens:input,cached_input_tokens:0,cache_write_input_tokens:0,output_tokens:output,
    reasoning_output_tokens:0,total_tokens:total,
  });
  const native = (response_id: string, usage: ReturnType<typeof tokens>, cumulative: number) => ({
    session_id:"fixture-session",response_id,usage,thread_token_usage:{total_tokens:cumulative},
  });
  const legacy = (ms: number, last_token_usage: ReturnType<typeof tokens>, cumulative: number, extra = {}) =>
    call(ms,"event_msg",{type:"token_count",info:{last_token_usage,total_token_usage:{...extra,total_tokens:cumulative}}});
  const previous = tokens(100,50);
  const compaction = native("response-compaction",tokens(200,40),390);
  const next = tokens(150,25);
  writeFileSync(rollouts,call(1,"session_meta",{id:"fixture-session",model_provider:"openai"})+
    call(2,"turn_context",{model:"gpt-6.2-sol",turn_id:"fixture-turn"})+
    call(3,"token_usage_record",native("response-prior",previous,150))+legacy(4,previous,150)+
    call(5,"token_usage_record",compaction)+call(6,"compacted",{compaction_response_id:compaction.response_id,
      latest_token_usage_record:compaction,replacement_history:["PRIVATE_FIXTURE"]})+legacy(7,tokens(0,0,190),150));
  const rows = () => readdirSync(join(spool,"codex")).flatMap(file =>
    readFileSync(join(spool,"codex",file),"utf8").trim().split("\n"))
    .map(line=>line.replace(/^\{"chunkId":"[a-f0-9]{64}", */,"{"));
  const kind = (value: string) => rows().map(line=>JSON.parse(line)).filter(row=>row.kind===value);
  const charges = () => kind("token_count_compaction");
  const providerCharges = () => kind("token_count_provider").sort((left,right)=>left.timestampMs-right.timestampMs);
  capture();
  assert.deepEqual(charges(),[]);
  const legacyAnchor = rows().find(line=>JSON.parse(line).timestampMs===at+4);
  assert.ok(legacyAnchor);
  const [providerCharge] = providerCharges();
  assert.ok(providerCharge.eventId.startsWith("codex-provider:"));
  assert.deepEqual({session:providerCharge.sessionId,at:providerCharge.timestampMs,charge:providerCharge.chargeMs,
    digest:providerCharge.chargeSha256},{session:"fixture-session",at:at+3,charge:at+4,
    digest:createHash("sha256").update(legacyAnchor).digest("hex")});
  appendFileSync(rollouts,call(8,"token_usage_record",native("response-next",next,565))+legacy(9,next,325));
  capture();
  const [added] = charges();
  const reset = rows().find(line=>JSON.parse(line).timestampMs===at+7);
  const resumed = rows().find(line=>JSON.parse(line).timestampMs===at+9);
  assert.ok(reset&&resumed);
  assert.equal(providerCharges().length,2);
  const afterCompaction = providerCharges()[1];
  assert.deepEqual({at:afterCompaction.timestampMs,charge:afterCompaction.chargeMs,
    chargeDigest:afterCompaction.chargeSha256,prior:afterCompaction.priorUsageMs,
    priorDigest:afterCompaction.priorUsageSha256,total:afterCompaction.priorCumulative},
  {at:at+8,charge:at+9,chargeDigest:createHash("sha256").update(resumed).digest("hex"),
    prior:at+7,priorDigest:createHash("sha256").update(reset).digest("hex"),total:150});
  assert.deepEqual({session:added.sessionId,clock:added.timestampMs,model:added.model,last:added.last,reset:added.compactionResetMs,
    digest:added.retractedSha256},{session:"fixture-session",clock:at+5,model:"gpt-6.2-sol",last:compaction.usage,
    reset:at+7,digest:createHash("sha256").update(reset).digest("hex")});
  assert.doesNotMatch(JSON.stringify(added),/PRIVATE_FIXTURE/);
  capture();
  assert.deepEqual(charges(),[added]);
  assert.deepEqual(providerCharges(),[providerCharge,afterCompaction]);
  // Another compaction is already included by the next legacy counter.
  const billed = native("response-billed",tokens(200,40),805);
  appendFileSync(rollouts,call(10,"token_usage_record",billed)+call(11,"compacted",{
    compaction_response_id:billed.response_id,latest_token_usage_record:billed})+legacy(12,tokens(0,0,190),325)+
    call(13,"token_usage_record",native("response-last",next,980))+legacy(14,next,740));
  capture();
  assert.deepEqual(charges(),[added]);
  // The legacy increment includes the compaction, so it cannot prove the ordinary receipt.
  assert.deepEqual(providerCharges(),[providerCharge,afterCompaction]);
  appendFileSync(rollouts,call(15,"token_usage_record",native("response-last",next,980))+legacy(16,next,740));
  capture();
  assert.deepEqual(providerCharges(),[providerCharge,afterCompaction]);
  // This paired request advances both ledgers while retaining the offset.
  const final = native("response-final",next,1155);
  appendFileSync(rollouts,call(17,"token_usage_record",final)+legacy(18,next,915));
  capture();
  assert.equal(providerCharges().length,3);
  const finalCharge = providerCharges()[2];
  assert.equal(finalCharge.timestampMs,at+17);
  const anchor = rows().find(line=>JSON.parse(line).timestampMs===at+16);
  assert.ok(anchor);
  assert.deepEqual({at:finalCharge.priorUsageMs,total:finalCharge.priorCumulative,
    digest:finalCharge.priorUsageSha256},{at:at+16,total:740,
    digest:createHash("sha256").update(anchor).digest("hex")});

  appendFileSync(rollouts,legacy(19,next,915)+legacy(20,next,915));
  capture();
  assert.equal(providerCharges().length,3);
  appendFileSync(rollouts,call(21,"token_usage_record",native("response-after-replay",next,1330))+legacy(22,next,1090));
  capture();
  const afterReplay = providerCharges()[3];
  const canonical = rows().find(line=>JSON.parse(line).timestampMs===at+18);
  const current = rows().find(line=>JSON.parse(line).timestampMs===at+22);
  assert.ok(canonical&&current);
  assert.deepEqual({at:afterReplay.timestampMs,charge:afterReplay.chargeMs,
    chargeDigest:afterReplay.chargeSha256,prior:afterReplay.priorUsageMs,
    priorDigest:afterReplay.priorUsageSha256,total:afterReplay.priorCumulative},
  {at:at+21,charge:at+22,chargeDigest:createHash("sha256").update(current).digest("hex"),
    prior:at+18,priorDigest:createHash("sha256").update(canonical).digest("hex"),total:915});
  capture();
  assert.equal(providerCharges().length,4);

  appendFileSync(rollouts,legacy(23,next,1090,{cached_input_tokens:1})+
    call(24,"token_usage_record",native("response-after-conflict",next,1505))+legacy(25,next,1265));
  capture();
  assert.equal(providerCharges().length,4);
  assert.deepEqual(charges(),[added]);
});
