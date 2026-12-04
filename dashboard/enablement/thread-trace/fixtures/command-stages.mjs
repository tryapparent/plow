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
  );
}
