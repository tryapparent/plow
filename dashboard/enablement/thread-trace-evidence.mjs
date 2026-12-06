import preExecution from './thread-trace/fixtures/pre-execution.mjs';
import { commandStagesFixture } from './thread-trace/fixtures/command-stages.mjs';
import { fileReadsFixture, repositoryRevisitFixture } from './thread-trace/fixtures/file-reads.mjs';
import { processWaitFixture } from './thread-trace/fixtures/process-wait.mjs';
import { watchFixture } from './thread-trace/watch-fixture.mjs';

const start = Number(process.argv[2]);
const thread = 'fixture:thread-selected';
const ci = { repository: 'fixture/repo', runId: '72', attempt: '2', headSha: 'a'.repeat(40) };
const attempt = { ...ci, kind: 'github_actions_attempt', eventId: 'attempt', prNumber: '78', createdMs: start + 10_000,
  executionStartedMs: start + 20_000, executionCompletedMs: start + 100_000, timestampMs: start + 100_000 };
const job = { ...ci, kind: 'github_actions_job', eventId: 'job', jobId: '733', jobName: 'Test and build',
  createdMs: start + 22_000, startedMs: start + 30_000, completedMs: start + 90_000, timestampMs: start + 90_000 };
const step = { ...ci, kind: 'github_actions_step', eventId: 'step', jobId: '733', stepNumber: 2, program: 'cargo', action: 'build',
  startedMs: start + 31_000, completedMs: start + 60_000, timestampMs: start + 60_000, conclusion: 'failure' };
const namedStep = { ...step, eventId: 'named-step', stepNumber: 6, stepName: 'Build and test',
  program: null, action: null, toolInput: 'cargo build; cargo test | cat', conclusion: 'success',
  startedMs: start + 61_000, completedMs: start + 81_000, timestampMs: start + 81_000 };
const op = { kind: 'operation', eventId: 'command-a', threadId: thread, t3RunId: 'fixture-run',
  operation: 'command_execution', startedMs: start + 14_000, completedMs: start + 55_000, timestampMs: start + 55_000 };
const linked = { ...op, eventId: 'command-linked', startedMs: start + 14_000, completedMs: start + 19_000,
  timestampMs: start + 19_000 };
const digest = 'a'.repeat(64);
const ambiguous = 'b'.repeat(64);
const t3 = [
  { kind: 't3_activity_run', eventId: 'fixture:fixture-run', threadKey: thread, timestampMs: start + 70_000,
    run: { id: 'fixture-run', threadId: 'thread-selected', sessionId: 'fixture-session', status: 'completed',
      requestedMs: start + 1_000, startedMs: start + 7_000, completedMs: start + 70_000 } },
  op, { ...op, toolInput: `/bin/bash -lc "nl -ba extract/alloy/config.txt | sed -n '238,270p'"` },
  linked, { ...linked, toolInput: '/bin/bash -lc "cargo test"' },
  { ...op, eventId: 'command-b', startedMs: start + 20_000, completedMs: start + 48_000, timestampMs: start + 48_000 },
  { ...op, eventId: 'command-ambiguous', startedMs: start + 38_000, completedMs: start + 42_000,
    timestampMs: start + 42_000, toolInput: 'cargo build', commandMatch: ambiguous },
  { ...op, eventId: 'command-digest', startedMs: start + 46_001, completedMs: start + 56_000,
    timestampMs: start + 56_000, toolInput: "rg -n foo extract/a.ts | sed -n '1,2p'", commandMatch: digest },
  { ...op, eventId: 'command-digest-second', startedMs: start + 46_002, completedMs: start + 50_000,
    timestampMs: start + 50_000, toolInput: "rg -n foo extract/b.ts | sed -n '1,2p'", commandMatch: digest },
  { ...op, eventId: 'command-sequential', startedMs: start + 16_000, completedMs: start + 24_000,
    timestampMs: start + 24_000, toolInput: 'cargo test; cargo build' },
  { ...op, eventId: 'command-parallel', startedMs: start + 25_000, completedMs: start + 29_000,
    timestampMs: start + 29_000, toolInput: "rg -n foo extract/a.ts | sed -n '1,2p'" },
  { ...op, eventId: 'command-conditional', startedMs: start + 57_000, completedMs: start + 61_000,
    timestampMs: start + 61_000, toolInput: 'git status && git diff' },
  { ...op, eventId: 't3-function-call', operation: 'function_call', startedMs: start + 45_000,
    completedMs: start + 46_100, timestampMs: start + 46_100 },
  { ...op, eventId: 'command-unrelated', threadId: 'fixture:other-thread' },
  { kind: 't3_pr_link', eventId: 'link', repository: ci.repository, prNumber: '78', threadId: thread,
    timestampMs: start + 15_000 },
  { kind: 't3_pr_link', eventId: 'shared-a', repository: ci.repository, prNumber: '83', threadId: thread,
    timestampMs: start + 15_000 },
  { kind: 't3_pr_link', eventId: 'shared-b', repository: ci.repository, prNumber: '83', threadId: 'fixture:other-thread',
    timestampMs: start + 15_000 },
];
const run = (n, requested, started, completed) => ({
  kind: 't3_activity_run', eventId: 'fixture:run-' + n, threadKey: thread, timestampMs: start + completed,
  run: { id: 'run-' + n, status: 'completed', requestedMs: start + requested, startedMs: start + started, completedMs: start + completed },
});
const trigger = (n, kind, time) => ({ kind, eventId: 'trigger-' + n + '-' + time, threadKey: thread,
  t3RunId: 'run-' + n, timestampMs: start + time, startedMs: start + time });
t3.push(run(2, 76_000, 78_000, 84_000), run(3, 85_000, 87_000, 92_000), run(4, 96_000, 97_000, 100_000),
  trigger(2, 't3_human_input', 76_000), trigger(3, 't3_notification', 85_000), trigger(4, 't3_human_input', 98_000));
const github = [attempt, { ...attempt, eventId: "attempt-replayed-without-pr", prNumber: null }, job, step, step, namedStep,
  { ...step, headSha: 'b'.repeat(40), eventId: 'other-head', stepNumber: 3 },
  { ...attempt, eventId: 'other-attempt', attempt: '1', prNumber: null },
  { ...attempt, eventId: 'shared-attempt', runId: '81', prNumber: '83' },
  { ...attempt, eventId: 'disputed', runId: '92' },
  { ...attempt, eventId: 'disputed', runId: '92', executionStartedMs: start + 21_000 },
  { ...job, eventId: 'disputed-attempt-job', runId: '92', jobId: '735' },
  { ...step, eventId: 'disputed-child', runId: '92', jobId: '735', stepNumber: 4 },
  { ...attempt, eventId: 'disputed-owner', runId: '93' },
  { ...attempt, eventId: 'disputed-owner', runId: '93', prNumber: '83' },
  { ...step, eventId: 'disputed-owner-child', runId: '93', stepNumber: 5 },
  { ...job, eventId: 'other-job', attempt: '1', jobId: '734' }];
const codexCall = (callId, requested, completed, metadata = {}, sessionId = 'fixture-session') => [
  { kind: 'function_call', eventId: callId + '-start', sessionId, callId, timestampMs: start + requested, ...metadata },
  { kind: 'function_call_output', eventId: callId + '-end', sessionId, callId, timestampMs: start + completed },
];
const localCall = codexCall('call-local', 12_000, 30_000, { toolName: 'exec_command', toolInput: 'cargo test', toolInputRevision: 1 });
const [shortLocalCall] = codexCall('call-local', 12_000, 30_000, { toolName: 'exec_command', toolInput: 'cargo test [arguments omitted]' });
const [legacyLocalCall] = codexCall('call-local', 12_000, 30_000);
const namedCall = codexCall('call-named', 33_000, 34_000, { toolName: 'fixture_tool' });
const codex = [legacyLocalCall, ...localCall, shortLocalCall,
  codexCall('call-mismatch', 11_000, 31_000, { toolName: 'exec_command', toolInput: 'cargo check', toolInputRevision: 1 })[0],
  ...codexCall('call-mismatch', 11_000, 31_000, { toolName: 'exec_command', toolInput: 'cargo fmt', toolInputRevision: 1 }),
  ...codexCall('call-wait', 32_000, 32_513, { toolName: 'exec', toolInput: 'write_stdin (empty input)',
    excludedFixtureValue: 'UNPROJECTED_SYNTHETIC_VALUE' }),
  ...namedCall, ...namedCall,
  ...codexCall('call-legacy/opaque', 35_000, 36_000),
  ...codexCall('call-max-preview', 36_000, 36_031, { toolName: 'exec', toolInput: 'exec_command: echo ' + 'x'.repeat(1019), toolInputRevision: 1 }),
  ...codexCall('call-ambiguous-a', 37_000, 45_000, { toolName: 'exec_command', toolInput: 'cargo build', commandMatch: ambiguous }),
  ...codexCall('call-ambiguous-b', 37_000, 45_000, { toolName: 'exec_command', toolInput: 'cargo build', commandMatch: ambiguous }),
  ...codexCall('call-digest', 46_000, 46_037, { toolName: 'exec', commandMatch: digest }),
  { ...codexCall('call-no-start-clock', 60_000, 60_500, { toolName: 'exec', commandMatch: digest })[0],
    timestampMs: null, indexedMs: start + 60_000 },
  codexCall('call-no-start-clock', 60_000, 60_500)[1],
  codexCall('call-no-result-clock', 62_000, 62_500, { toolName: 'exec', commandMatch: digest })[0],
  { ...codexCall('call-no-result-clock', 62_000, 62_500)[1], timestampMs: null, indexedMs: start + 62_500 },
  ...codexCall('call-before-window', -49 * 3_600_000, -49 * 3_600_000 + 500),
  ...codexCall('call-unlinked', 12_000, 30_000, {}, 'different-session'),
];
const criticalThread = (id, status, requested, started, completed, owner = id) => ({
  kind: 't3_activity_run', eventId: id, threadKey: 'fixture:' + owner, timestampMs: start + (completed ?? started),
  run: { id, sessionId: id, status, requestedMs: start + requested, startedMs: start + started,
    completedMs: completed == null ? null : start + completed },
});
const running = {...criticalThread('observed-running', 'running', 92_000, 95_000, null),
  revisionMs: start + 95_000, observedMs: start + 98_000};
t3.push(running, {...running, observedMs: start + 103_000});
t3.push(...preExecution(start, criticalThread));
t3.push(criticalThread('critical-a', 'completed', 7_000, 8_000, 38_000),
  criticalThread('critical-b', 'running', 8_000, 9_000, null),
  { kind: 't3_human_input', eventId: 'critical-b-input', threadKey: 'fixture:critical-b',
    t3RunId: 'critical-b', timestampMs: start + 8_000, startedMs: start + 8_000 });
const overlap = 'critical-overlap';
const overlapTrigger = (id, kind, time) => ({ ...trigger(id, kind, time), threadKey: 'fixture:' + overlap,
  t3RunId: id });
t3.push(
  criticalThread('unresolved-prior-run', 'running', 1_000, 2_000, null, overlap),
  criticalThread(overlap, 'completed', 3_000, 4_000, 24_250),
  criticalThread('after-overlap', 'completed', 24_000, 25_000, 32_000, overlap),
  criticalThread('scheduled-run', 'completed', 49_000, 50_000, 60_000, overlap),
  criticalThread('handoff-run', 'completed', 80_000, 81_000, 90_000, overlap),
  overlapTrigger('scheduled-run', 't3_human_input', 49_000),
  overlapTrigger('scheduled-run', 't3_scheduled_trigger', 49_000),
  overlapTrigger('handoff-run', 't3_agent_handoff', 80_000));
const command = (id, from, to, toolInput, session) => codexCall(id, from, to, { toolName: 'exec_command', toolInput }, session);
commandStagesFixture(t3, codex, criticalThread, codexCall);
fileReadsFixture(t3, codex, criticalThread, codexCall, command);
repositoryRevisitFixture(start, t3, github, codex, criticalThread, command);
codex.push(
  ...command('critical-overlap-command', 23_000, 24_000, 'git status', overlap),
  ...command('critical-test-a', 8_000, 15_000, 'cargo test', 'critical-a'),
  ...command('critical-test-b', 15_000, 22_000, 'cargo test', 'critical-a'),
  ...command('critical-overlap', 20_000, 29_000, 'cargo fmt', 'critical-a'),
  ...command('critical-build-a', 22_000, 30_000, 'cargo build', 'critical-a'),
  ...command('critical-build-b', 12_000, 29_000, 'cargo build', 'critical-b'));
const processWait = processWaitFixture(start, codexCall, criticalThread);
t3.push(...processWait.t3);
codex.push(...processWait.codex);
github.push(...processWait.github);
const watch = watchFixture(start, criticalThread, trigger, t3.find(row => row.eventId === 'link'), attempt, job);
t3.push(...watch.t3);
github.push(...watch.github);
const observations = [{ kind: 't3_thread_observation', schemaVersion: 2, eventId: 'thread-title',
  threadKey: thread, title: 'Verify deploy workflow', observedMs: start + 105_000, timestampMs: start + 105_000, status: 'running',
  activeRunId: 'fixture-follow-up', activityRunStatus: 'running', activityRunStartedMs: start + 103_000 },
  { kind: 't3_thread_observation', schemaVersion: 2, eventId: 'overlap-title', threadKey: 'fixture:' + overlap,
    title: 'Scheduled work and agent handoff', observedMs: start + 106_000, timestampMs: start + 106_000,
    status: 'running', activeRunId: 'unresolved-prior-run', activityRunStatus: 'running', activityRunStartedMs: start + 2_000 },
  { kind: 't3_thread_observation', schemaVersion: 2, eventId: 'running-title', threadKey: 'fixture:observed-running',
    title: 'Review a running thread', observedMs: start + 103_000, timestampMs: start + 103_000, status: 'running',
    activeRunId: 'observed-running', activityRunStatus: 'running', activityRunStartedMs: start + 95_000 }];
const indexedAt = row => row.indexedMs ?? row.timestampMs;
const stream = (source, rows) => ({stream: {plow_source: source},
  values: rows.sort((a,b) => indexedAt(a) - indexedAt(b)).map(row => [String(BigInt(indexedAt(row)) * 1000000n), JSON.stringify(row)])});
console.log(JSON.stringify({streams: [stream('t3_history', t3), stream('github_history', github), stream('codex_history', codex),
  stream('t3_thread_observation', observations)]}));
