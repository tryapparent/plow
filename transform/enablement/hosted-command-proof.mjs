import assert from "node:assert/strict";

export function verifyHostedCommands({cutoff,ciEpisode,row,run}) {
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
  const parent = wrappers[1].record;
  parent.scriptCommands = {
    first:{name:"platform/enablement/self-host/verify.sh --etl",start:parent.startedMs+400,end:parent.startedMs+2200,status:0},
    second:{name:"platform/enablement/verification/etl.sh --etl",start:parent.startedMs+1500,end:parent.startedMs+2600,status:7},
  };
  const trace = run([
    watchRun("watch-before",watchStart+1000,watchStart+2000,watchStart+30_000),
    watchRun("watch-after",watchStart+80_000,watchStart+81_000,watchStart+98_000),
    ...watched.slice(1),
    row("t3_history",{...watch,kind:"t3_notification",eventId:"watch-trigger"}),
    row("t3_history",{...watch,kind:"t3_pr_watch_result",eventId:"watch-result",repository:identity.repository,
      prNumber:watched[2].record.prNumber,headSha:identity.headSha,status:"failure"}),
    ...wrappers,
    row("github_history",{...parent,eventId:"wrapper-sparse-replay",scriptCommands:undefined,
      observedMs:watchStart+98_000,stepName:"Verify source",toolInput:"bash"}),
  ],false,undefined,"--thread-trace-stream").threads.find(thread=>thread.threadKey===ownerThread);
  const credits = new Map();
  for (const interval of trace.criticalPath.filter(x=>x.investigation?.startsWith("fixture/repo · "))) {
    assert.equal(interval.estimated,false);
    credits.set(interval.investigation,(credits.get(interval.investigation) ?? 0)+interval.end-interval.start);
  }
  assert.deepEqual(Object.fromEntries(credits),{
    [wrappers[0].record.scriptOperation]:3000,
    [parent.scriptOperation]:800,
    "fixture/repo · platform/enablement/self-host/verify.sh --etl":1100,
    "fixture/repo · platform/enablement/verification/etl.sh --etl":1100,
  });
  assert.equal(trace.spans.find(x=>x.id.endsWith("/command/second")).status,"failure");
}
