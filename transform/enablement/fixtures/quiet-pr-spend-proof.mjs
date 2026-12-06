import assert from "node:assert/strict";

export function verifyQuietPrSpend(transform) {
  const start=1795996800000, cutoff=start+150000, floor=start-27*86400000;
  const mergeAt=start+100000, nativeAt=mergeAt+200, legacyAt=mergeAt+250;
  const ref=(source,record,index)=>({record,reference:{version:1,labels:{plow_source:source,plow_hour:""},
    timestampNs:String(BigInt(record.timestampMs)*1000000n),lineSha256:String(index).padStart(64,"0")}});
  const repo="fixture/quiet-portion", id="fixture:quiet-portion", session="fixture-session";
  const merges=[ref("github_history",{kind:"github_pr",repository:repo,prNumber:"1",eventId:"merged",
    status:"merged",timestampMs:mergeAt,openedMs:start+20000,mergedMs:mergeAt},1)];
  const links=[ref("t3_history",{kind:"t3_pr_link",repository:repo,prNumber:"1",eventId:"linked",threadId:id,
    threadCreatedMs:start-1000,timestampMs:start+20000,observedMs:start+20000},2)];
  const earlier=ref("t3_history",{kind:"t3_activity_run",eventId:"run-primary",threadKey:id,timestampMs:start+5000,
    run:{id:"run-primary",sessionId:session,status:"completed",startedMs:start-1000,requestedMs:start-1000,
      completedMs:start+5000}},3);
  const quiet=ref("t3_history",{kind:"t3_activity_run",eventId:"run-quiet",threadKey:id,timestampMs:start+120000,
    run:{id:"run-quiet",sessionId:session,status:"completed",startedMs:mergeAt-100,requestedMs:mergeAt-100,
      completedMs:start+120000}},4);
  const usage=(event,clock,count,index)=>ref("codex_history",{kind:"token_count",sessionId:session,eventId:event,
    timestampMs:clock,provider:"openai",model:"gpt-6.2-sol",lastIncludesReasoning:true,
    last:{input_tokens:125,cached_input_tokens:100,cache_write_input_tokens:0,output_tokens:25,reasoning_output_tokens:18,total_tokens:150},
    cumulative:{total_tokens:count}},index);
  const anchor=usage("first",start+1000,150,5);
  const late=usage("late",legacyAt,300,6);
  const witness=ref("codex_history",{kind:"token_count_provider",sessionId:session,eventId:"codex-provider:fixture",
    timestampMs:nativeAt,chargeMs:legacyAt,chargeSha256:late.reference.lineSha256,priorUsageMs:anchor.record.timestampMs,
    priorUsageSha256:anchor.reference.lineSha256,priorCumulative:anchor.record.cumulative.total_tokens},7);
  const observe=(usageEvidence,run=quiet)=>{
    const reply=transform({mode:"transform-pr-cycle-time-v1",windowStartMs:floor,cutoffMs:cutoff,
      t3WindowStartMs:floor,usageWindowStartMs:floor,evidence:[...merges,...links,earlier,run],usageEvidence});
    const result=reply.deliveryCycle.samples.find(row=>row.repository===repo);
    assert.ok(result);
    return [result.spendStatus,result.pricedRequests,result.estimatedUsdNano];
  };
  const missing=observe([anchor,late]);
  const covered=observe([anchor,late,witness,witness]);
  const conflicted=observe([anchor,late,witness,{...witness,reference:{...witness.reference,lineSha256:"f".repeat(64)}}]);
  const wrongCounter=observe([anchor,late,{...witness,record:{...witness.record,priorCumulative:149}}]);
  const uncovered=observe([anchor,late,{...witness,record:{...witness.record,priorUsageMs:mergeAt-50}}]);
  const active=ref("t3_history",{...quiet.record,timestampMs:mergeAt-70,revisionMs:mergeAt-50,observedMs:mergeAt-50,
    run:{...quiet.record.run,status:"running",completedMs:null}},8);
  const runUnknown=observe([anchor,late,witness],active);
  assert.deepEqual(missing,["partial-usage",1,null]);
  assert.deepEqual(covered,["measured",1,310000]);
  assert.deepEqual(conflicted,missing);
  assert.deepEqual(wrongCounter,missing);
  assert.deepEqual(uncovered,missing);
  assert.deepEqual(runUnknown,missing);

  const nativeOwner = ref("codex_history", {
    ...links[0].record, kind:"codex_pr_link", eventId:"native-link", linkSource:"created",
    threadId:"codex:fixture:linked",
  },8);
  const legacyAgent = ref("t3_history", { ...links[0].record, linkSource:"agent" },9);
  const legacyCreator = ref("t3_history", { ...links[0].record, linkSource:"created" },10);
  const ownership = evidence => {
    const reply = transform({ mode:"transform-pr-cycle-time-v1", windowStartMs:floor, cutoffMs:cutoff,
      t3WindowStartMs:floor, usageWindowStartMs:floor, evidence:[...merges,...evidence] });
    const sample = reply.deliveryCycle.samples.find(row => row.repository === repo);
    return [sample.status, sample.threadKey];
  };
  assert.deepEqual(ownership([nativeOwner]),["missing-start","codex:fixture:linked"]);
  assert.deepEqual(ownership([legacyAgent,nativeOwner]),ownership([nativeOwner]));
  assert.deepEqual(ownership([legacyCreator,nativeOwner]),["ambiguous",null]);
  assert.deepEqual(ownership([{...nativeOwner,record:{...nativeOwner.record,observedMs:cutoff+1}}]),["unlinked",null]);

  const firstMs=start-877, lastMs=mergeAt+1456;
  const turn = (phase,timestampMs,index,seconds=Math.floor(firstMs/1000),id="owned-turn") => ref("codex_history", {
    kind:"codex_turn", eventId:"turn-"+index, threadKey:nativeOwner.record.threadId,
    scope:"fixture", sessionId:"linked", turnId:id, rootTurnId:id,
    phase,timestampMs,startedSeconds:seconds,completedSeconds:phase === "started" ? null : Math.floor(timestampMs/1000),
  },index);
  const begun=turn("started",firstMs,11);
  const ended=turn("completed",lastMs,12);
  const charges=[usage("native-baseline",firstMs-100,150,13),usage("native-before",start+1000,300,14),
    usage("native-after",start+30000,450,15)].map(receipt=>({...receipt,record:{...receipt.record,sessionId:"linked"}}));
  const nativeCycle = receipts => {
    const reply = transform({ mode:"transform-pr-cycle-time-v1", windowStartMs:floor, cutoffMs:cutoff,
      t3WindowStartMs:floor, usageWindowStartMs:floor, evidence:[...merges,nativeOwner,...receipts],usageEvidence:charges });
    const sample = reply.deliveryCycle.samples[0];
    return [sample.startedMs,sample.elapsedMs,sample.spendStatus,sample.estimatedUsdNano,
      sample.pricedRequests,reply.deliveryCycle.threadPartial,sample.status,sample.humanWaitMs,sample.adjustedElapsedMs,
      sample.beforeOpenAdjustedMs,sample.afterOpenAdjustedMs];
  };
  const measured = [firstMs,mergeAt-firstMs,"measured",620000,2,false,
    "measured",0,mergeAt-firstMs,start+20000-firstMs,mergeAt-(start+20000)];
  assert.deepEqual(nativeCycle([begun,ended]),measured);
  assert.deepEqual(nativeCycle([ended,begun,ended]),measured);
  const conflictedEnd = nativeCycle([begun,ended,turn("interrupted",lastMs+1,16)]);
  assert.equal(conflictedEnd[0],firstMs);
  assert.equal(conflictedEnd[3],null);
  assert.equal(conflictedEnd[5],true);
  const absentStart = nativeCycle([ended]);
  assert.equal(absentStart[0],null);
  assert.equal(absentStart[5],true);
  const resumedAt = start+25000;
  const resumedSecond = Math.floor(resumedAt/1000);
  assert.deepEqual(nativeCycle([begun,turn("completed",start+15000,17),
    turn("started",resumedAt,18,resumedSecond,"resumed-turn"),
    turn("completed",lastMs,19,resumedSecond,"resumed-turn")]),
  [firstMs,mergeAt-firstMs,"measured",620000,2,false,"partial-human-wait",null,null,null,null]);
}
