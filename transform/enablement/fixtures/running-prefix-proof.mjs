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
