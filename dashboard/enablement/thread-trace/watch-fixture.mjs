export function watchFixture(start, criticalThread, trigger, link, attempt, job) {
  const watchThread = 'fixture:watched-ci';
  const watchRun = (id, requested, started, completed) => ({
    ...criticalThread(id, 'completed', requested, started, completed), threadKey: watchThread,
  });
  const watching = { ...trigger(4, 't3_notification', 80_000), threadKey: watchThread, eventId: 'watch-trigger',
    t3RunId: 'watch-after' };
  const watchResult = { ...watching, kind: 't3_pr_watch_result', eventId: 'watch-result',
    createdMs: start + 20_000, repository: attempt.repository, prNumber: '84', headSha: attempt.headSha };
  return {
    t3: [
      watchRun('watch-before', 1_000, 2_000, 30_000),
      watchRun('watch-after', 80_000, 81_000, 98_000),
      watching, watchResult, { ...watchResult, status: 'failure' },
      { ...link, eventId: 'watch-pr', threadId: watchThread, prNumber: '84' },
    ],
    github: [
      { ...attempt, eventId: 'watched-clockless-attempt', runId: '9293', prNumber: '84', createdMs: start + 25_000,
        executionStartedMs: null, executionCompletedMs: null, timestampMs: start + 39_000,
        status: 'completed', conclusion: 'success', lastJobCompletedMs: start + 39_000 },
      { ...job, eventId: 'watched-earlier-job', runId: '9293', jobId: '930', jobName: 'Earlier check',
        createdMs: start + 25_000, startedMs: start + 26_000, completedMs: start + 39_000, timestampMs: start + 39_000 },
      { ...attempt, eventId: 'watched-attempt', runId: '94', prNumber: '84', createdMs: start + 40_000,
        executionStartedMs: start + 44_000, executionCompletedMs: null, timestampMs: start + 75_000,
        status: 'completed', conclusion: 'failure', lastJobCompletedMs: start + 75_000 },
      { ...job, eventId: 'watched-job', runId: '94', jobId: '940', createdMs: start + 45_000,
        startedMs: start + 49_000, completedMs: start + 75_000, timestampMs: start + 75_000 },
      { ...job, eventId: 'watched-parallel-job', runId: '94', jobId: '943', jobName: 'Short parallel job',
        createdMs: start + 51_000, startedMs: start + 52_000, completedMs: start + 65_000, timestampMs: start + 65_000 },
      { ...job, kind: 'github_actions_step', eventId: 'watched-shell-step', runId: '94', jobId: '940',
        createdMs: undefined, stepNumber: 1, stepName: 'Build and inspect', toolInput: 'npm ci; cat | head', logCoverage: 'available',
        conclusion: 'success', startedMs: start + 55_000, completedMs: start + 59_000, timestampMs: start + 59_000 },
      { ...job, eventId: 'watched-skipped-job', runId: '94', jobId: '941', createdMs: start + 45_000,
        startedMs: null, completedMs: null, timestampMs: start + 45_000, status: 'completed', conclusion: 'skipped' },
      { ...job, eventId: 'watched-incomplete-job', runId: '94', jobId: '942', createdMs: start + 45_000,
        startedMs: start + 49_000, completedMs: null, timestampMs: start + 49_000, status: 'completed', conclusion: 'failure' },
      { ...attempt, eventId: 'watched-later-retry', runId: '9294', attempt: '2', prNumber: '84',
        executionStartedMs: null, executionCompletedMs: null, timestampMs: start + 99_000,
        status: 'completed', conclusion: 'success', lastJobCompletedMs: start + 105_000 },
      { ...job, eventId: 'watched-carried-job', runId: '9294', attempt: '2', jobId: '946',
        createdMs: start + 100_000, startedMs: null, completedMs: null, timestampMs: start + 100_000,
        status: 'completed', conclusion: 'success', priorAttemptExecution: true },
      { ...attempt, eventId: 'new-head-attempt', runId: '95', headSha: 'c'.repeat(40), prNumber: '84',
        createdMs: start + 40_000, executionStartedMs: start + 44_000, executionCompletedMs: start + 85_000,
        timestampMs: start + 85_000 },
    ],
  };
}
