const start = Number(process.argv[2]);
const ci = { repository: 'tryapparent/plow', runId: '94', attempt: '1', headSha: 'a'.repeat(40) };
const attempt = { ...ci, kind: 'github_actions_attempt', eventId: 'verifier-attempt', prNumber: '95',
  createdMs: start + 10_000, executionStartedMs: start + 20_000, executionCompletedMs: start + 500_000,
  timestampMs: start + 500_000 };
const job = { ...ci, kind: 'github_actions_job', eventId: 'verifier-job', jobId: '733', jobName: 'grafana-integration',
  createdMs: start + 22_000, startedMs: start + 30_000, completedMs: start + 490_000, timestampMs: start + 490_000 };
const step = { ...ci, kind: 'github_actions_step', eventId: 'grafana-verifier', jobId: job.jobId, stepNumber: 4,
  stepName: 'Grafana integration', program: 'bash', action: 'platform/enablement/grafana.sh',
  toolInput: 'bash platform/enablement/grafana.sh', conclusion: 'success',
  startedMs: start + 35_000, completedMs: start + 461_000, timestampMs: start + 461_000, observedMs: start + 502_000 };
const platformJob = { ...job, eventId: 'platform-job', jobId: '735', jobName: 'platform' };
const platformStep = { ...step, eventId: 'platform-verifier', jobId: platformJob.jobId,
  stepName: 'Platform verification (action)', action: 'platform/enablement/verify.sh',
  toolInput: 'bash platform/enablement/verify.sh --etl' };
const commandsJob = { ...job, eventId: 'commands-job', jobId: '736', jobName: 'Command checks',
  createdMs: start + 490_000, startedMs: start + 490_000, completedMs: start + 500_000, timestampMs: start + 500_000 };
const commands = { ...step, eventId: 'ci-compound-commands', jobId: commandsJob.jobId, stepNumber: 1,
  stepName: 'Build and inspect', program: null, action: null, logCoverage: 'available',
  toolInput: 'npm ci; cat | head', startedMs: start + 491_000, completedMs: start + 495_000, timestampMs: start + 495_000 };
const link = { kind: 't3_pr_link', eventId: 'verifier-link', repository: ci.repository, prNumber: attempt.prNumber,
  threadId: 'fixture:verifier', timestampMs: start + 8_000 };
const sessionId = 'fixture-verifier-session';
const local = { kind: 't3_activity_run', eventId: 'verifier-local-run', threadKey: link.threadId, timestampMs: start + 20_000,
  run: { id: 'verifier-local-run', sessionId, status: 'completed', startedMs: start + 1000, completedMs: start + 20_000 } };
const codex = ['time bash platform/enablement/grafana.sh', 'bash platform/enablement/grafana.sh && echo done']
  .flatMap((toolInput, index) => {
    const callId = 'local-grafana-' + index;
    return [
      { kind: 'function_call', eventId: callId + '-request', sessionId, callId, toolName: 'exec_command',
        toolInput, timestampMs: start + 2000 + index * 6000 },
      { kind: 'function_call_output', eventId: callId + '-result', sessionId, callId,
        timestampMs: start + 6000 + index * 6000 },
    ];
  });
const rows = [
  { ...step, eventId: 'earlier-grafana-verifier', stepName: 'Run bash', program: null, action: null,
    toolInput: 'bash', observedMs: start + 501_000 },
  step, step,
  { ...step, eventId: 'sparse-grafana-replay', stepName: null, program: null, action: null, toolInput: null,
    logCoverage: 'unmatched', observedMs: start + 504_000 },
  { ...step, eventId: 'legacy-verifier', stepNumber: 5, program: null, action: null, stepName: 'Run bash',
    toolInput: 'bash', startedMs: start + 462_000, completedMs: start + 464_000, timestampMs: start + 464_000 },
  { ...step, eventId: `${'b'.repeat(64)}:github_actions_step:${ci.repository}:${ci.runId}:${ci.attempt}:${job.jobId}:6`, stepNumber: 6, stepName: 'Grafana integration (action)',
    startedMs: start + 465_000, completedMs: start + 488_000, timestampMs: start + 488_000 },
  { ...platformStep, eventId: 'generic-platform-replay', stepName: 'Run bash', program: null, action: null, toolInput: 'bash',
    observedMs: start + 504_000 },
  { ...commands, eventId: 'ci-failed-commands', stepNumber: 2, stepName: 'Failed build and inspect',
    conclusion: 'failure', startedMs: start + 495_000, completedMs: start + 499_000, timestampMs: start + 499_000 },
  commands, commandsJob, platformStep, platformJob, job, attempt,
];
const stream = (source, records) => ({ stream: { plow_source: source },
  values: records.map(row => [String(BigInt(row.timestampMs) * 1_000_000n), JSON.stringify(row)]) });
console.log(JSON.stringify({ streams: [stream('t3_history', [local, link]), stream('github_history', rows), stream('codex_history', codex)] }));
