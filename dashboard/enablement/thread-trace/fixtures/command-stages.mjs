export function commandStagesFixture(t3, codex, criticalThread, codexCall) {
  const compound = 'compound-command';
  t3.push(criticalThread(compound, 'completed', 1000, 2000, 9000));
  // Trace previews reconcile by call ID. Give each observation its own receipt
  // ID so the trace fixture does not add conflicts to the spend fixture.
  const [older] = codexCall('call-compound', 3000, 3212, {
    toolName: 'exec', toolInput: 'exec_command: git [arguments omitted]',
  }, compound);
  const [disputed] = codexCall('call-compound-disputed', 4000, 4280, {
    toolName: 'exec', toolInput: 'exec_command: git status; cat notes.md', toolInputRevision: 1,
  }, compound);
  codex.push(
    ...codexCall('call-compound', 3000, 3212, {
      toolName: 'exec', toolInput: 'exec_command: git switch -c fixture\nsed -n \'2,4p\' notes.md\ncat notes.md | head -15',
      toolInputRevision: 1,
    }, compound),
    { ...older, eventId: older.eventId + '-older-preview' },
    { ...disputed, eventId: disputed.eventId + '-conflicting-preview' },
    ...codexCall('call-compound-disputed', 4000, 4280, {
      toolName: 'exec', toolInput: 'exec_command: git log; cat notes.md', toolInputRevision: 1,
    }, compound),
    ...codexCall('call-compound-unreviewed', 4400, 4500, {
      toolName: 'exec', toolInput: 'exec_command: git status && cat notes.md', toolInputRevision: 1,
    }, compound),
    codexCall('call-compound-launch', 5000, 5250, {
      toolName: 'exec_command', toolInput: "git checkout fixture-two; sed -n '1p' report.md; cat report.md | head -5",
    }, compound)[0],
    { ...codexCall('call-compound-launch', 5000, 5250, {}, compound)[1], waitResult: 'process|301' },
    ...codexCall('call-compound-poll', 5400, 6800, {
      toolName: 'write_stdin', toolInput: 'write_stdin (empty input)', waitRequest: 'process|301',
    }, compound),
    ...codexCall('call-investigation-git', 7000, 7170, {
      toolName: 'exec_command', toolInput: 'git status --short',
    }, compound),
    ...codexCall('call-investigation-sleep', 7500, 8000, {
      toolName: 'exec_command', toolInput: 'sleep 1',
    }, compound),
  );
}
