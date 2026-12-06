import assert from "node:assert/strict";

export function verifyObservedPrefix({run, receipts, unobserved, start, cutoff}) {
  const observedTrace = run(receipts,false,undefined,"--thread-trace-stream");
  assert.deepEqual(observedTrace.threads[0].timingGapWindows,[{fromMs:start+2000,toMs:0}]);
  assert.deepEqual(observedTrace.threads[0].criticalPath.map(({classification,start,end})=>[classification,start,end]),
    [["running",start,start+2000]]);
  assert.deepEqual(observedTrace.runBindings,[{threadKey:"fixture:active",runKey:"run:active",sessionId:"active",
    startMs:start,endMs:cutoff,observedThroughMs:start+2000,complete:false}]);
  const unobservedTrace = run([unobserved],false,undefined,"--thread-trace-stream");
  assert.deepEqual(unobservedTrace.threads[0].timingGapWindows,[{fromMs:start,toMs:0}]);
  assert.deepEqual(unobservedTrace.threads[0].criticalPath,[]);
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
