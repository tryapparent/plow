import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {createHash} from "node:crypto";

const cutoff = 1796000100000;
const day = 86400000;
const command = "cargo clippy";
const syntax = {language:"bash",hasError:false,nodes:[
  {type:"program",named:true,parent:-1,startIndex:0,endIndex:12},
  {type:"command",named:true,parent:0,startIndex:0,endIndex:12,text:command},
  {type:"command_name",named:true,parent:1,startIndex:0,endIndex:5},
  {type:"word",named:true,parent:2,startIndex:0,endIndex:5,text:"cargo"},
  {type:"word",named:true,parent:1,startIndex:6,endIndex:12,text:"clippy"},
]};
const reference = (source, record) => ({
  version: 1, labels: {plow_source: source}, timestampNs: String(BigInt(record.timestampMs) * 1000000n),
  lineSha256: createHash("sha256").update(JSON.stringify(record)).digest("hex"),
});
const row = (source, record, syntax) => ({reference: reference(source, record), record, ...(syntax && {syntax})});

function episode(index, start, duration) {
  const thread = `fixture:thread-${index}`;
  const sessionId = `fixture-session-${index}`;
  const id = `run-${index}`;
  const callId = `call-${index}`;
  const finish = start + 3 * duration;
  return [
    row("t3_history", {kind:"t3_activity_run", eventId:id, threadKey:thread, timestampMs:finish,
      run:{id, sessionId, requestedMs:start-1, startedMs:start, completedMs:finish, status:"completed"}}),
    row("t3_history", {kind:"operation", eventId:`command-${index}`, threadId:thread, t3RunId:id, operation:"command_execution",
      startedMs:start+1, completedMs:start+duration+1, timestampMs:start+duration+1, toolInput:command},syntax),
    row("codex_history", {kind:"function_call", eventId:`wait-${index}`, sessionId, callId,
      toolName:"exec", toolInput:"write_stdin (empty input)", timestampMs:start+duration+2}),
    row("codex_history", {kind:"function_call_output", eventId:`result-${index}`, sessionId, callId,
      timestampMs:start+2*duration+2}),
  ];
}

const baseline = Array.from({length:5}, (_, i) => episode(i, cutoff-2*day+i*10000, 1000)).flat();
const spike = episode(5,cutoff-10000,2000);
const run = (evidence, partial = false) => {
  const input = [{windowStartMs:cutoff-7*day,cutoffMs:cutoff,observedMs:cutoff}, {evidence,partial},
    {complete:true}].map(JSON.stringify).join("\n")+"\n";
  return JSON.parse(execFileSync(process.execPath, ["transform/cli/main.ts","--critical-path-summary-stream"], {
    env:{...process.env,PLOW_THREAD_TRACE_MODULE:process.argv[2]},input,encoding:"utf8"
  }));
};
const result = run([...baseline,...spike]);
assert.deepEqual(result,run([...spike,...baseline].reverse()));
assert.deepEqual(result.summary.anomalies.map(a=>[a.metric,a.category,a.activity,a.observed,a.baseline,a.sampleSize,
  a.deviationBasisPoints,a.reference.lineSha256]), [
  ["runtime_ms","command_execution","Rust lint",2000,1000,5,10000,spike[1].reference.lineSha256],
  ["wait_ms","process_wait","Wait for process output",2000,1000,5,10000,spike[2].reference.lineSha256],
]);
assert.deepEqual(run([...baseline.slice(4),...spike]).summary.anomalies,[]);
assert.deepEqual(run([...baseline,...spike],true).summary.anomalies,[]);
console.log("Time anomaly stream verified comparable wait and runtime samples, exact evidence, and sparse and partial coverage.");
