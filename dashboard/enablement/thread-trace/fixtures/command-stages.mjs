export function commandStagesFixture(t3, codex, criticalThread, codexCall) {
  const compound = 'compound-command';
  t3.push(criticalThread(compound, 'completed', 1000, 2000, 9000));
  codex.push(
    ...codexCall('call-compound', 3000, 3212, {
      toolName: 'exec', toolInput: 'exec_command: git switch -c fixture\nsed -n \'2,4p\' notes.md\ncat notes.md | head -15',
      toolInputRevision: 1,
    }, compound),
    codexCall('call-compound', 3000, 3212, { toolName: 'exec', toolInput: 'exec_command: git [arguments omitted]' }, compound)[0],
    codexCall('call-compound-disputed', 4000, 4280, {
      toolName: 'exec', toolInput: 'exec_command: git status; cat notes.md', toolInputRevision: 1,
    }, compound)[0],
    ...codexCall('call-compound-disputed', 4000, 4280, {
      toolName: 'exec', toolInput: 'exec_command: git log; cat notes.md', toolInputRevision: 1,
    }, compound),
  );
}
