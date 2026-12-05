export function processWaitFixture(start, codexCall, criticalThread) {
  const observer = 'process-observer';
  const exact = 'exact-ci-observer';
  const literal = 'literal-ci-observer';
  const render = 'render-process';
  const observerHead = 'f'.repeat(40);
  const observerCall = (id, from, to, request, result, phase, toolName = 'wait') => {
    const [call, reply] = codexCall(id, from, to, { toolName, waitRequest: request }, observer);
    return [call, { ...reply, waitResult: result, waitPhase: phase }];
  };
  const previous = criticalThread('process-observer-prior', 'completed', 1_000, 1_000, 7_000, observer);
  previous.run.sessionId = observer;
  const github = (kind, id, fields = {}) => ({ repository: 'fixture/repo', runId: '310',
    attempt: '1', headSha: observerHead, eventId: id, kind, timestampMs: start + 23_000, ...fields });
  const job = { jobId: '311', jobName: 'Verify main', createdMs: start + 10_000,
    startedMs: start + 12_000, completedMs: start + 23_000, conclusion: 'success' };
  const receipts = [
    github('github_actions_attempt', 'observer-workflow', { createdMs: start + 10_000 }),
    github('github_actions_job', 'observer-workflow-job', job),
    github('github_actions_step', 'observer-workflow-step', {
      ...job, createdMs: undefined, stepName: 'Verify source', stepNumber: 1, startedMs: start + 13_000, completedMs: start + 22_000,
    }),
    github('github_actions_attempt', 'observer-wrong-attempt', { attempt: '2', createdMs: start + 10_000 }),
    github('github_actions_job', 'observer-wrong-attempt-job', { ...job, attempt: '2' }),
    github('github_actions_job', 'observer-wrong-head-job', { ...job, jobId: '312', headSha: 'e'.repeat(40) }),
    github('github_actions_attempt', 'exact-workflow', { runId: '410', createdMs: start + 10_000, conclusion: 'failure' }),
    github('github_actions_job', 'exact-workflow-job', { ...job, runId: '410', jobId: '411', conclusion: 'failure' }),
    github('github_actions_attempt', 'exact-other-attempt', { runId: '410', attempt: '2', createdMs: start + 10_000 }),
    github('github_actions_job', 'exact-other-job', { ...job, runId: '410', attempt: '2', jobId: '412' }),
    github('github_actions_attempt', 'literal-workflow', { runId: '510', createdMs: start + 10_000 }),
    github('github_actions_job', 'literal-job', { ...job, runId: '510', jobId: '511' }),
  ];
  const exactCall = (id, from, to, request, result, toolName = 'exec') => {
    const [call, reply] = codexCall(id, from, to, { toolName, waitRequest: request }, exact);
    return [call, { ...reply, waitResult: result }];
  };
  const exactPoll = exactCall('exact-parallel-poll', 14_000, 15_000, 'processes|42|43', 'cell|g3:1');
  const renderInput = 'exec_command: kill -TERM 100 && /fixture/bin/t3-build --jobs 1 -- bash /fixture/render.sh';
  const renderCall = (id, from, to, request, result, toolName, toolInput) => {
    const [call, reply] = codexCall(id, from, to, { toolName, toolInput, waitRequest: request }, render);
    return [call, { ...reply, waitResult: result }];
  };
  const renderPoll = renderCall('render-poll-loop', 18_000, 19_000, 'process|42', 'cell|g2:3', 'exec', 'write_stdin (empty input)');
  const literalLaunch = codexCall('literal-launch', 9_000, 10_000,
    { toolName: 'exec', waitRequest: 'ci-observer|fixture/repo|510|1|' + observerHead }, literal);
  const literalPoll = codexCall('literal-poll', 14_000, 15_000,
    { toolName: 'write_stdin', waitRequest: 'process|42' }, literal);
  const renderOutput = (id, at) => ({ ...renderPoll[1], eventId: id, timestampMs: start + at, waitResult: '' });
  return { github: receipts, t3: [previous, criticalThread(observer, 'completed', 7_000, 8_000, 38_000),
    criticalThread(exact, 'completed', 7_000, 8_000, 38_000),
    criticalThread(render, 'completed', 7_000, 8_000, 70_000),
    criticalThread(literal, 'completed', 7_000, 8_000, 38_000)], codex: [
    literalLaunch[0], { ...literalLaunch[1], waitResult: 'process|42' }, ...literalPoll,
    ...exactCall('exact-command', 9_000, 10_000, 'ci-observer|fixture/repo|410|1|' + observerHead, 'process|42'),
    ...exactCall('exact-render', 11_000, 12_000, 'command', 'process|43'),
    { ...exactPoll[0], waitRequest: undefined },
    ...exactPoll,
    { ...exactPoll[1], eventId: 'exact-parallel-poll-output', timestampMs: start + 25_000, waitResult: '' },
    ...exactCall('exact-cell-wait', 16_000, 20_000, 'cell|g3:1', 'cell|g3:1', 'wait'),
    ...exactCall('exact-other-command', 22_000, 23_000, 'ci-observer|fixture/repo|410|2|' + observerHead, 'process|44'),
    ...exactCall('exact-ambiguous-poll', 26_000, 27_000, 'processes|42|44', ''),
    ...observerCall('observer-prior-command', 2_000, 3_000, 'command', 'process|17', '', 'exec'),
    ...observerCall('observer-prior-cell', 4_000, 5_000, 'process|17', 'cell|g1:2', '', 'exec'),
    ...observerCall('observer-command', 9_000, 10_000, 'post-merge|fixture/repo|' + observerHead, 'process|17', '', 'exec'),
    ...observerCall('observer-cell', 11_000, 12_000, 'process|17', 'cell|g1:2', '', 'exec'),
    ...observerCall('observer-wait-a', 13_000, 16_000, 'cell|g1:2', 'cell|g1:2', ''),
    ...observerCall('observer-wait-b', 15_000, 18_000, 'cell|g1:2', 'cell|g1:2', ''),
    ...observerCall('observer-wait-ci', 20_000, 24_000, 'cell|g1:2', 'cell|g1:2', 'ci-success|fixture/repo|310|1|' + observerHead),
    ...observerCall('observer-wait-rollout', 26_000, 30_000, 'cell|g1:2', '', ''),
    ...observerCall('observer-processor-collision-a', 31_000, 32_000, 'command', 'process|25', '', 'exec'),
    ...observerCall('observer-processor-collision-b', 32_000, 33_000, 'command', 'process|25', '', 'exec'),
    ...observerCall('observer-ambiguous-cell', 33_000, 34_000, 'process|25', 'cell|g1:9', '', 'exec'),
    ...observerCall('observer-ambiguous-wait', 35_000, 36_000, 'cell|g1:9', '', ''),
    ...observerCall('observer-legacy-wait', 36_000, 37_000, '', '', ''),
    ...renderCall('render-command', 9_000, 10_000, '', 'process|42', 'exec', renderInput),
    ...renderCall('render-first-poll', 12_000, 15_000, 'process|42', 'process|42', 'write_stdin', 'write_stdin (empty input)'),
    ...renderPoll,
    renderOutput('render-poll-progress', 23_000),
    renderOutput('render-poll-final', 38_000),
    ...renderCall('render-cell-wait', 21_000, 26_000, 'cell|g2:3', 'cell|g2:3', 'wait'),
    ...renderCall('render-final-wait', 29_000, 38_000, 'cell|g2:3', '', 'wait'),
    ...renderCall('render-second-command', 40_000, 41_000, '', 'process|43', 'exec_command', 'cargo build'),
    ...renderCall('render-other-poll', 43_000, 47_000, 'process|43', '', 'write_stdin', 'write_stdin (empty input)'),
    ...renderCall('render-parallel-command', 48_000, 49_000, 'parallel|2', 'parallel|44,45', 'exec',
      'exec_commands:\n/fixture/bin/t3-build --jobs 1 -- apparent video narrator\ncargo check'),
    ...renderCall('render-parallel-poll-one', 50_000, 52_000, 'process|44', '', 'write_stdin', 'write_stdin (empty input)'),
    ...renderCall('render-parallel-poll-two', 53_000, 55_000, 'process|45', '', 'write_stdin', 'write_stdin (empty input)'),
    ...renderCall('render-parallel-incomplete', 55_000, 56_000, 'parallel|3', 'parallel|46,-', 'exec',
      'exec_commands:\ncargo test\ncargo fmt'),
    ...renderCall('render-parallel-unresolved', 57_000, 58_000, 'process|46', '', 'write_stdin', 'write_stdin (empty input)'),
    ...codexCall('render-grafana-wrapper', 58_100, 58_200, {
      toolName: 'exec', nestedOperations: 'mcp__plow_grafana__grafana_api_request',
    }, render),
    ...codexCall('render-git-stage', 58_300, 58_400, { toolName: 'exec_command', toolInput: 'git add fixture.txt' }, render),
    ...renderCall('render-guarded-launch', 59_000, 60_000, 'command|platform/enablement/git/transport/push.sh',
      'cell|g4:3', 'exec', 'exec_command: bash platform/enablement/git/transport/push.sh'),
    ...renderCall('render-guarded-wait', 61_000, 64_000, 'cell|g4:3', '', 'wait'),
    ...codexCall('render-untyped-polls', 65_000, 66_000, {
      toolName: 'exec', nestedOperations: 'empty_process_poll,empty_process_poll',
    }, render),
    ...renderCall('render-patch', 67_000, 68_000, '', '', 'exec', 'apply_patch (arguments omitted)'),
    ...renderCall('dashboard-proof-launch', 68_000, 68_200, 'command', 'process|48', 'exec'),
    renderCall('dashboard-proof-launch', 68_000, 68_200, 'command|dashboard/enablement/thread-trace-proof.sh', 'process|48', 'exec')[0],
    ...renderCall('dashboard-proof-poller', 68_300, 68_500, 'process|48', 'cell|g4:4', 'exec'),
    ...renderCall('dashboard-proof-cell-wait', 68_800, 69_800, 'cell|g4:4', '', 'wait'),
  ] };
}
