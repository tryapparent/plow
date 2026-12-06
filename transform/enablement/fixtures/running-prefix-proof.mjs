import assert from "node:assert/strict";

export function verifyObservedPrefix({run, row, receipts, unobserved, start, cutoff}) {
  const observedTrace = run(receipts,false,undefined,"--thread-trace-stream");
  assert.deepEqual(observedTrace.threads[0].timingGapWindows,[{fromMs:start+2000,toMs:0}]);
  assert.deepEqual(observedTrace.threads[0].criticalPath.map(({classification,start,end})=>[classification,start,end]),
    [["running",start,start+2000]]);
  assert.deepEqual(observedTrace.runBindings,[{threadKey:"fixture:active",runKey:"run:active",sessionId:"active",
    startMs:start,endMs:cutoff,observedThroughMs:start+2000,complete:false}]);
  const unobservedTrace = run([unobserved],false,undefined,"--thread-trace-stream");
  assert.deepEqual(unobservedTrace.threads[0].timingGapWindows,[{fromMs:start,toMs:0}]);
  assert.deepEqual(unobservedTrace.threads[0].criticalPath,[]);

  const latest = receipts.at(-1).record;
  const observe = (observedMs, revisionMs = latest.revisionMs, sessionId = latest.run.sessionId) =>
    row("t3_history",{...latest,observedMs,revisionMs,run:{...latest.run,sessionId}});
  const afterCutoff = observe(cutoff+74,start+10);
  const trace = evidence => run(evidence,false,undefined,"--thread-trace-stream",cutoff+181);
  const late = trace([...receipts,afterCutoff]);
  assert.equal(late.threads[0].spans.find(span=>span.id==="run:active").end,cutoff);
  assert.deepEqual(late.runBindings,observedTrace.runBindings);
  assert.deepEqual(trace([afterCutoff,...receipts.slice().reverse()]).runBindings,late.runBindings);
  assert.deepEqual(trace([...receipts,observe(cutoff+74)]).runBindings,late.runBindings);

  assert.equal(trace([afterCutoff]).runBindings[0].observedThroughMs,0);
  const conflicting = observe(start+3000,latest.revisionMs,"different-session");
  assert.equal(trace([...receipts,conflicting,afterCutoff]).runBindings[0].observedThroughMs,0);
  const changedOwner = trace([...receipts,observe(cutoff+74,start+10,"different-session")]);
  assert.equal(changedOwner.runBindings[0].sessionId,"different-session");
  assert.equal(changedOwner.runBindings[0].observedThroughMs,0);
  assert.equal(trace([...receipts,observe(cutoff,start+10)]).runBindings[0].observedThroughMs,cutoff);
}

export function verifyPrefixOperations({run, row, receipts, start}) {
  const trace = (evidence) => run(evidence,false,undefined,"--thread-trace-stream").threads[0];
  const call = (id, from, to, toolName, request = "", result = "") => [
    row("codex_history",{kind:"function_call",eventId:id,sessionId:"active",callId:id,timestampMs:start+from,toolName,
      toolInput:toolName==="exec" ? "exec_command: cargo clippy" : "",waitRequest:request}),
    row("codex_history",{kind:"function_call_output",eventId:id+"-result",sessionId:"active",callId:id,
      timestampMs:start+to,waitResult:result}),
  ];
  const tool = call("inside-prefix",200,900,"exec");
  const observed = trace([...receipts,...tool]);
  const child = observed.spans.find(span=>span.evidenceId==="inside-prefix");
  assert.deepEqual([child.parent,child.start,child.end],["run:active",start+200,start+900]);
  assert.deepEqual(observed.criticalPath.map(({classification,start,end})=>[classification,start,end]),[
    ["running",start,start+200],["command_execution",start+200,start+900],["running",start+900,start+2000],
  ]);
  assert.deepEqual(trace([...receipts,...tool].reverse()).criticalPath,observed.criticalPath);
  const [prCall, prResult] = call("shared-prs", 1000, 1300, "exec");
  const prPreview = "Shared PR targets and other work: fixture/repo#410,fixture/repo#411\nexec_command: cargo clippy";
  const richer = row("codex_history", {...prCall.record,toolInput:prPreview,toolInputRevision:3,
    nestedOperations:"mcp__t3_code__pull_request_read,mcp__t3_code__pull_request_read"});
  const shared = trace([...receipts,prCall,richer,prResult]).spans.find(span=>span.evidenceId==="shared-prs");
  assert.deepEqual([shared.name,shared.toolInput,shared.start,shared.end],
    ["Mixed tool batch",prPreview,start+1000,start+1300]);
  const crossing = trace([...receipts,...call("crossing",1900,2100,"exec")]);
  assert.equal(crossing.spans.find(span=>span.evidenceId==="crossing").parent,"");

  const completed = (id, from, to) => row("t3_history",{kind:"t3_activity_run",eventId:id,threadKey:"fixture:active",
    timestampMs:start+to,run:{id,sessionId:"active",status:"completed",startedMs:start+from,completedMs:start+to}});
  const competing = trace([...receipts,completed("competing",50,1200),...tool]);
  assert.equal(competing.spans.find(span=>span.evidenceId==="inside-prefix").parent,"");
  const oldLaunch = call("old-launch",-1900,-1800,"exec","command","process|17");
  const poll = call("new-poll",250,750,"write_stdin","process|17");
  const reused = trace([...receipts,completed("previous",-2000,-1000),...oldLaunch,...poll]);
  const unresolved = reused.spans.find(span=>span.evidenceId==="new-poll");
  assert.deepEqual([unresolved.parent,unresolved.name],["run:active","Process poll · launch unresolved"]);
}
