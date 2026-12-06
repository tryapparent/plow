export default function preExecution(start, criticalThread) {
  const lifecycle = (id, status, seen, began = null, completed = null) => ({
    kind: 't3_activity_run', eventId: id, threadKey: 'fixture:pre-execution',
    timestampMs: start + seen, revisionMs: start + seen, observedMs: start + seen,
    run: { id, sessionId: id, status, requestedMs: start + 8_000, startedMs: began,
      completedMs: completed },
  });
  return [
    criticalThread('completed-neighbor', 'completed', 7_000, 8_000, 10_000, 'pre-execution'),
    lifecycle('queued-and-cancelled', 'queued', 11_000),
    lifecycle('queued-and-cancelled', 'cancelled', 12_000, null, start + 12_000),
    lifecycle('queued-only', 'queued', 13_000),
    lifecycle('missing-queue', 'cancelled', 14_000, null, start + 14_000),
    lifecycle('observed-start-and-cancel', 'queued', 15_000),
    lifecycle('observed-start-and-cancel', 'running', 16_000, start + 16_000),
    lifecycle('observed-start-and-cancel', 'cancelled', 17_000, null, start + 17_000),
  ];
}
