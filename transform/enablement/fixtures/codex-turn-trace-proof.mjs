import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {createHash} from "node:crypto";

const module = process.argv[2];
const cutoff = 1796000400000;
const start = cutoff - 4000123;
const end = cutoff - 3000000 + 234;
const threadKey = "codex:fixture:native-session";
const sessionId = "native-session";
const turnId = "native-turn";
const row = (plow_source, record) => ({
  record, reference: { version:1, labels:{plow_source}, timestampNs:`${record.timestampMs}000000`,
    lineSha256:createHash("sha256").update(JSON.stringify(record)).digest("hex") },
});
const codex = record => row("codex_history", record);
const turn = (phase,eventId,timestampMs) => codex({
  kind:"codex_turn", scope:"fixture", threadKey, sessionId, turnId, rootTurnId:turnId,
  phase, eventId, timestampMs, startedSeconds:Math.floor(start/1000),
  completedSeconds:phase === "started" ? null : Math.floor(timestampMs/1000),
});
const started = turn("started","native-start",start);
const ended = turn("completed","native-end",end);
const request = codex({ kind:"function_call", eventId:"shell", sessionId, callId:"call-1",
  toolName:"exec_command", toolInput:"cargo check", timestampMs:start+10 });
const result = codex({ kind:"function_call_output", eventId:"shell-result", sessionId, callId:"call-1", timestampMs:start+60 });
const pr = codex({ kind:"codex_pr_link", eventId:"native-pr", threadId:threadKey, sessionId, repository:"fixture/repo",
  prNumber:"9", linkSource:"created", timestampMs:start+70, observedMs:start+90 });
const ci = row("github_history",{ kind:"github_actions_attempt", eventId:"native-ci", repository:"fixture/repo", prNumber:"9",
  runId:"19", attempt:"1", headSha:"f".repeat(40), createdMs:start+80, executionStartedMs:start+100,
  executionCompletedMs:end-1, timestampMs:end-1 });

function report(frames, mode="--thread-trace-stream") {
  const input = [{windowStartMs:cutoff-86400000,cutoffMs:cutoff,observedMs:cutoff},
    ...frames.map(evidence=>({evidence})),{complete:true}].map(JSON.stringify).join("\n")+"\n";
  return JSON.parse(execFileSync(process.execPath, ["transform/cli/main.ts",mode],{
    env:{...process.env,PLOW_THREAD_TRACE_MODULE:module},input,encoding:"utf8",
  }));
}
const publication = report([[started,request],[result,pr,ci,ended]]);
assert.equal(publication.partial,false);
assert.equal(publication.unlinkedCodex,0);
const thread = publication.threads.find(item=>item.threadKey===threadKey);
assert.ok(thread);
const run = thread.spans.find(span=>span.id==="run:native-turn");
assert.deepEqual([run.source,run.evidenceId,run.start,run.end],["codex_history","native-start",start,end]);
const call = thread.spans.find(span=>span.evidenceId==="call-1");
assert.deepEqual([call.parent,call.start,call.end],[run.id,start+10,start+60]);
assert.ok(thread.spans.some(span=>span.source==="github_history"&&span.evidenceId==="native-ci"));
assert.deepEqual(publication.runBindings,[{threadKey,runKey:run.id,sessionId,startMs:start,endMs:end,observedThroughMs:end,complete:true}]);
assert.deepEqual(report([[ended,result,ci],[pr,started,started,request]]),publication);
assert.equal(report([[started,turn("interrupted","competing-end",end+10),ended]]).partial,true);
const summary = report([[ended,result],[started,request]],"--critical-path-summary-stream");
assert.ok(summary.summary.timeline.some(item=>item.threadKey===threadKey&&item.runKey===run.id));

const witness = (clock, through, status = "running", id = turnId) => row("codex_thread_observation", {
  kind:"codex_thread_observation", schemaVersion:2, scope:"fixture", threadKey, sessionId,
  eventId:`native-active:${clock}`, timestampMs:clock, observedMs:clock, turnObservedMs:through, activeTurnId:id, status,
});
const seen = start + 500;
const running = witness(seen - 1, seen);
const waiting = witness(seen + 5, seen + 6, "waiting_for_input");
const unmatched = witness(seen + 7, seen + 8, "running", "different-turn");
const future = witness(cutoff - 1, cutoff + 1);
const observed = report([[waiting,unmatched,running,future],[request,started,result]]);
assert.equal(observed.partial,false);
assert.deepEqual(observed.runBindings,[{threadKey,runKey:run.id,sessionId,startMs:start,endMs:cutoff,observedThroughMs:seen,complete:false}]);
assert.deepEqual(report([[running,unmatched,waiting],[ended,request,started,result,pr,ci]]),publication);
assert.deepEqual(report([[running,unmatched]]).threads,[]);

const failed = codex({...ended.record,failed:true});
const recovered = report([[ended,started],[failed]]);
assert.equal(recovered.partial,false);
assert.equal(recovered.threads[0].spans.find(span=>span.id===run.id).status,"failed");
assert.deepEqual(report([[failed,started],[ended]]),recovered);
assert.equal(report([[ended,started,codex({...failed.record,eventId:"competing-failure"})]]).partial,true);

const legacyKey = "fixture:legacy-thread";
const legacyRun = row("t3_history",{ kind:"t3_activity_run", eventId:"legacy-run", threadKey:legacyKey,
  timestampMs:end, observedMs:end, run:{ id:"legacy-run", sessionId, requestedMs:start-1,
    startedMs:start, completedMs:end, status:"completed" } });
const legacyPR = row("t3_history",{ kind:"t3_pr_link", eventId:"legacy-pr", threadId:legacyKey,
  repository:"fixture/repo", prNumber:"9", timestampMs:start+70, observedMs:start+90 });
const mixed = report([[pr,started,request],[legacyPR,legacyRun,ci,result,ended]]);
assert.equal(mixed.partial,false);
assert.equal(mixed.unlinkedCodex,0);
assert.deepEqual(mixed.threads.map(item=>item.threadKey),[legacyKey]);
assert.deepEqual(mixed.runBindings.map(item=>item.runKey),["run:legacy-run"]);
assert.ok(mixed.threads[0].spans.some(span=>span.source==="github_history"&&span.evidenceId==="native-ci"));

console.log("Codex-only and mixed-source thread traces verified.");
