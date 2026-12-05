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

function episode(index, start, duration, wait = duration) {
  const thread = `fixture:thread-${index}`;
  const sessionId = `fixture-session-${index}`;
  const id = `run-${index}`;
  const callId = `call-${index}`;
  const finish = start + duration + wait + Math.max(duration, 3);
  return [
    row("t3_history", {kind:"t3_activity_run", eventId:id, threadKey:thread, timestampMs:finish,
      run:{id, sessionId, requestedMs:start-1, startedMs:start, completedMs:finish, status:"completed"}}),
    row("t3_history", {kind:"operation", eventId:`command-${index}`, threadId:thread, t3RunId:id, operation:"command_execution",
      startedMs:start+1, completedMs:start+duration+1, timestampMs:start+duration+1, toolInput:command},syntax),
    row("codex_history", {kind:"function_call", eventId:`wait-${index}`, sessionId, callId,
      toolName:"exec", toolInput:"write_stdin (empty input)", timestampMs:start+duration+2}),
    row("codex_history", {kind:"function_call_output", eventId:`result-${index}`, sessionId, callId,
      timestampMs:start+duration+wait+2}),
    row("codex_history", {kind:"function_call", eventId:`shell-${index}`, sessionId, callId:`shell-${callId}`,
      toolName:"exec", toolInput:`exec_command: ${command}`, timestampMs:start+1},syntax),
    row("codex_history", {kind:"function_call_output", eventId:`shell-output-${index}`, sessionId, callId:`shell-${callId}`,
      timestampMs:start+2*duration+1}),
  ];
}

const baseline = Array.from({length:5}, (_, i) => episode(i, cutoff-3*3600000+i*10000, 1000)).flat();
const spike = episode(5,cutoff-10000,2000);
const run = (evidence, partial = false, spending, mode = "--critical-path-summary-stream") => {
  const input = [{windowStartMs:cutoff-day,cutoffMs:cutoff,observedMs:cutoff}, {evidence,partial},
    ...(spending ? [{spendEvidence:spending}] : []),
    {complete:true}].map(JSON.stringify).join("\n")+"\n";
  return JSON.parse(execFileSync(process.execPath, ["transform/cli/main.ts",mode], {
    env:{...process.env,PLOW_THREAD_TRACE_MODULE:process.argv[2]},input,encoding:"utf8"
  }));
};
const result = run([...baseline,...spike]);
assert.equal(result.summary.points.length,25);
assert.equal(result.summary.points.at(-1).timestampMs,cutoff);
assert.deepEqual(result.summary.points.at(-1).cumulative,result.summary.total);
assert.ok(result.summary.points.slice(0,-1).every(point=>point.timestampMs%3600000===0));
assert.deepEqual(result,run([...spike,...baseline].reverse()));
assert.deepEqual(result.summary.anomalies.map(a=>[a.metric,a.category,a.activity,a.observed,a.baseline,a.sampleSize,
  a.increase,a.deviationBasisPoints,a.reference.lineSha256]), [
  ["tool_call_elapsed_ms","command_execution","Rust lint",4000,434,5,3566,82000,spike[4].reference.lineSha256],
  ["wait_ms","process_wait","Wait for process output",2000,217,5,1783,82000,spike[2].reference.lineSha256],
]);
assert.deepEqual(result.summary.anomalyCoverage,{status:"outliers",recentGroups:2,eligibleGroups:2});
assert.deepEqual(run([...baseline.slice(6),...spike]).summary.anomalyCoverage,
  {status:"insufficient_history",recentGroups:2,eligibleGroups:0});
const incomplete = run([...baseline,...spike],true).summary;
assert.deepEqual(incomplete.anomalies,[]);
assert.deepEqual(incomplete.anomalyCoverage,{status:"incomplete_collection",recentGroups:2,eligibleGroups:0});

const commandsOnly = [...baseline,...spike].filter(({record}) => record.callId?.startsWith("shell-"));
assert.deepEqual(run(commandsOnly).summary.anomalies, result.summary.anomalies.slice(0,1));
const t3Only = [...baseline,...spike].filter(({reference}) => reference.labels.plow_source === "t3_history");
assert.deepEqual(run(t3Only).summary.anomalies, []);
assert.deepEqual(run(commandsOnly.filter(item => item !== spike[5])).summary.anomalies, []);
const compound = row("codex_history", {...spike[4].record, toolInput:"exec_command: cargo clippy | cat"},
    {...syntax,nodes:[
    syntax.nodes[0],
    {type:"pipeline",parent:0},
    ...syntax.nodes.slice(1).map(node=>({...node,parent:node.parent+1})),
    {type:"|",parent:1},
    {type:"command",text:"cat",parent:1},
    {type:"command_name",parent:7},
    {type:"word",text:"cat",parent:8},
  ]});
assert.deepEqual(run(commandsOnly.map(item => item === spike[4] ? compound : item)).summary.anomalies, []);
const multi = row("codex_history", {...spike[4].record, toolInput:"exec_commands:\ncargo clippy\ngit status"});
assert.deepEqual(run(commandsOnly.map(item => item === spike[4] ? multi : item)).summary.anomalies, []);
const substitution = row("codex_history", {...spike[4].record, toolInput:"exec_command: cargo clippy $(git status)"},
  {...syntax,nodes:[...syntax.nodes,{type:"command_substitution",parent:1}]});
assert.deepEqual(run(commandsOnly.map(item => item === spike[4] ? substitution : item)).summary.anomalies, []);

const comparison = Array.from({length:23}, (_, i) =>
  episode(i+30,cutoff-(i+2)*3600000+10000,1000,300000)).flat();
const longer = episode(60,cutoff-1800000,20000,600000);
assert.deepEqual(run([...comparison,...longer]).summary.anomalies.map(a=>[a.metric,a.increase,a.deviationBasisPoints,a.comparison]), [
  ["wait_ms",300000,10000,{recentSampleSize:1,priorPerObservation:300000,recentPerObservation:600000}],
  ["tool_call_elapsed_ms",38000,190000,{recentSampleSize:1,priorPerObservation:2000,recentPerObservation:40000}],
]);
const moreOften = Array.from({length:10}, (_, i) =>
  episode(i+70,cutoff-900000+i*10000,1000)).flat();
assert.deepEqual(run([...comparison,...moreOften]).summary.anomalies.map(a=>[a.metric,a.observed,a.baseline,a.increase,a.comparison]), [
  ["tool_call_elapsed_ms",20000,2000,18000,{recentSampleSize:10,priorPerObservation:2000,recentPerObservation:2000}],
]);

function ciEpisode(index, start, duration) {
  const identity = {repository:"fixture/repo",runId:String(120+index),attempt:"2",headSha:String(index).repeat(40)};
  const prNumber = String(70+index);
  const base = episode(index,start,duration)[0];
  const threadId = base.record.threadKey;
  const end = start+duration+3;
  return [
    base,
    row("t3_history",{kind:"t3_pr_link",eventId:`pr-link-${index}`,repository:identity.repository,
      threadId,prNumber,timestampMs:start}),
    row("github_history",{...identity,kind:"github_actions_attempt",eventId:`ci-${index}`,prNumber,
      createdMs:start,executionStartedMs:start+1,executionCompletedMs:end,timestampMs:end}),
    row("github_history",{...identity,kind:"github_actions_job",eventId:`ci-job-${index}`,jobId:"12",
      jobName:"Platform build",createdMs:start,startedMs:start+2,completedMs:end-1,timestampMs:end-1}),
  ];
}
const ciPrior = Array.from({length:5}, (_, i) => ciEpisode(i,cutoff-3*3600000+i*10000,1000)).flat();
const ciRecent = ciEpisode(5,cutoff-10000,2000);
const ciComparison = run([...ciPrior,...ciRecent]).summary.anomalies.find(a=>a.activity==="Platform build");
assert.deepEqual(ciComparison.comparison,{recentSampleSize:1,priorPerObservation:1000,recentPerObservation:2000});
assert.deepEqual(ciComparison.observedCommit,{repository:"fixture/repo",runId:"125",attempt:"2",headSha:"5".repeat(40)});
assert.equal(ciComparison.reference.lineSha256,ciRecent[3].reference.lineSha256);

const watchStart = cutoff - 100_000;
const watched = ciEpisode(8,watchStart+40_000,20_000);
const ownerThread = watched[0].record.threadKey;
const identity = watched[3].record;
const watchRun = (id, requestedMs, startedMs, completedMs) => row("t3_history", {
  ...watched[0].record, eventId:id, timestampMs:completedMs,
  run:{id,status:"completed",requestedMs,startedMs,completedMs},
});
const watch = {threadKey:ownerThread,t3RunId:"watch-after",createdMs:watchStart+10_000,
  startedMs:watchStart+80_000,timestampMs:watchStart+80_000};
const wrappers = ["dashboard/enablement/verify.sh", "platform/enablement/verify.sh"].map((path,index) => {
  const startedMs = watchStart+45_000+index*4000;
  const completedMs = startedMs+3000;
  const toolInput = "bash " + path + " --etl";
  return row("github_history",{...identity,kind:"github_actions_step",eventId:"wrapper-"+index,
    startedMs,completedMs,createdMs:undefined,timestampMs:completedMs,stepNumber:index+1,conclusion:index ? "failure" : "success",
    stepName:"Run verifier",toolInput,scriptOperation:identity.repository+" · "+path+" --etl"});
});
const trace = run([
  watchRun("watch-before",watchStart+1000,watchStart+2000,watchStart+30_000),
  watchRun("watch-after",watchStart+80_000,watchStart+81_000,watchStart+98_000),
  ...watched.slice(1),
  row("t3_history",{...watch,kind:"t3_notification",eventId:"watch-trigger"}),
  row("t3_history",{...watch,kind:"t3_pr_watch_result",eventId:"watch-result",repository:identity.repository,
    prNumber:watched[2].record.prNumber,headSha:identity.headSha,status:"failure"}),
  ...wrappers,
  row("github_history",{...wrappers[0].record,eventId:"wrapper-sparse-replay",scriptOperation:undefined,
    observedMs:watchStart+98_000,stepName:"Verify source",toolInput:"bash"}),
],false,undefined,"--thread-trace-stream").threads.find(thread=>thread.threadKey===ownerThread);
assert.deepEqual(trace.criticalPath.filter(x=>x.investigation?.startsWith("fixture/repo · "))
  .map(x=>[x.investigation,x.end-x.start,x.estimated]),wrappers.map(x=>[x.record.scriptOperation,3000,false]));

const completedOperation = row("t3_history", {...spike[1].record, revisionMs:spike[1].record.completedMs}, syntax);
const startOnlyOperation = row("t3_history", {...completedOperation.record,
  timestampMs:completedOperation.record.startedMs, completedMs:null});
const completedEpisode = spike.map(item => item === spike[1] ? completedOperation : item);
const completionReport = run([...baseline,...completedEpisode]);
assert.equal(completionReport.partial,false);
assert.deepEqual(completionReport.summary.anomalies.find(a => a.metric === "tool_call_elapsed_ms").reference, {
  version:1, plowSource:"codex_history", plowHour:"", timestampNs:spike[4].reference.timestampNs,
  lineSha256:spike[4].reference.lineSha256,
});
assert.deepEqual(run([...baseline,startOnlyOperation,...completedEpisode]),completionReport);
assert.deepEqual(run([...baseline,...completedEpisode,startOnlyOperation]),completionReport);
const disputedEnd = row("t3_history", {...completedOperation.record,
  completedMs:completedOperation.record.completedMs+1, timestampMs:completedOperation.record.timestampMs+1},syntax);
const disputedStart = row("t3_history", {...startOnlyOperation.record,
  startedMs:startOnlyOperation.record.startedMs-1, timestampMs:startOnlyOperation.record.timestampMs-1});
for (const disputed of [disputedEnd,disputedStart]) {
  for (const receipts of [[...completedEpisode,disputed],[disputed,...completedEpisode]]) {
    const report = run([...baseline,...receipts]);
    assert.equal(report.partial,true);
    assert.equal(report.ciPartial,false);
    assert.equal(report.summary.anomalyCoverage.status,"incomplete_collection");
    assert.deepEqual(report.summary.anomalies,[]);
  }
}

const start = cutoff-20000;
const owner = episode(6,start,1000)[0];
const edit = row("codex_history",{kind:"function_call",eventId:"edit",sessionId:"fixture-session-6",
  timestampMs:start+10,toolName:"functions.apply_patch"});
const usage = row("codex_history",{kind:"token_count",eventId:"usage",sessionId:"fixture-session-6",
  timestampMs:start+20,provider:"openai",model:"gpt-6.2-sol",lastIncludesReasoning:true,
  last:{input_tokens:125,cached_input_tokens:100,cache_write_input_tokens:0,output_tokens:25,
    reasoning_output_tokens:18,total_tokens:150},cumulative:{total_tokens:150}});
const timeline = run([...baseline,...spike,owner],false,[edit,usage]).summary.timeline;
const lane = timeline.find(x=>x.runKey==="run:run-6");
assert.equal(lane.threadKey,"fixture:thread-6");
assert.equal(lane.status,"completed");
assert.deepEqual(lane.blocks.map(b=>[b.startMs,b.endMs,b.classification,b.modelMs]),[
  [start,start+3000,"Implement",3000],
]);
assert.equal(lane.blocks[0].segments[0].spendActivity,"Implement");
const running = (id, startedMs, observedMs, status = "running") => row("t3_history", {
  kind:"t3_activity_run", eventId:id, threadKey:`fixture:${id}`, timestampMs:startedMs || start,
  observedMs, revisionMs:start, run:{id,status,startedMs,completedMs:null},
});
const firstSeen = running("active",start,start+1000);
const lastSeen = running("active",start,start+2000);
const recentEvidence = [firstSeen,lastSeen,running("queued",null,start+3000,"queued"),
  running("missing-start",null,start+3000),running("missing-observation",start,0),
  running("outside-window",cutoff-7205000,cutoff-7201000)];
const active = run([...baseline,...spike,...recentEvidence]).summary;
assert.deepEqual(active,run([...recentEvidence].reverse().concat(baseline,spike)).summary);
assert.deepEqual(active.total,result.summary.total);
assert.deepEqual(active.anomalies,result.summary.anomalies);
assert.deepEqual(active.timeline.filter(x=>x.runKey!=="run:run-5"),[{
  threadKey:"fixture:active",runKey:"run:active",status:"running",startMs:start,endMs:start+2000,
  blocks:[{startMs:start,endMs:start+2000,classification:"running",modelMs:0,
    segments:[{startMs:start,endMs:start+2000,classification:"running",spendActivity:""}]}],
}]);
const completed = row("t3_history", {...lastSeen.record,timestampMs:start+3000,observedMs:start+3000,revisionMs:start+3000,
  run:{...lastSeen.record.run,status:"completed",completedMs:start+3000}});
const resolved = run([completed,lastSeen,firstSeen]).summary;
assert.deepEqual(resolved.timeline.map(x=>[x.runKey,x.status,x.endMs,x.blocks[0].classification]),[
  ["run:active","completed",start+3000,"Unattributed"],
]);
const retained = Array.from({length:16000}, (_, i) => episode(i, cutoff-20*3600000, 1000)[0]);
const rolling = run([...retained,episode(retained.length,cutoff-day-5000,1000)[0]]).summary;
assert.equal(rolling.total.durationMs,retained.length*3000);
assert.equal(rolling.total.modelMs,rolling.total.durationMs);
assert.deepEqual(rolling.timeline,[]);
console.log("Trace verified.");
