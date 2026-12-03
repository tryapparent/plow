export function fileReadsFixture(t3, codex, criticalThread, codexCall, command) {
  t3.push(criticalThread('file-reads', 'completed', 4_000, 5_000, 36_000),
    criticalThread('other-file-run', 'completed', 40_000, 41_000, 47_000, 'file-reads'));
  const dockerRead = command('file-cat', 6_000, 7_000, 'cat build/Dockerfile', 'file-reads');
  codex.push(...dockerRead, ...dockerRead,
    ...codexCall('file-sed', 8_000, 9_000, {
      toolName: 'functions.exec', toolInput: 'exec_command: /bin/bash -lc "sed -n \'8,40p\' build/Dockerfile"',
    }, 'file-reads'),
    ...command('file-head', 10_000, 11_000, 'head -n 40 build/Dockerfile', 'file-reads'),
    ...command('file-search', 12_000, 13_000, 'rg FROM build/Dockerfile', 'file-reads'),
    ...command('file-pipe', 14_000, 15_000, 'cat build/Dockerfile | head', 'file-reads'),
    ...command('file-redacted', 16_000, 17_000, 'cat build/Dockerfile [arguments omitted]', 'file-reads'),
    ...command('file-dynamic', 18_000, 19_000, 'cat build/*', 'file-reads'),
    ...command('file-single', 20_000, 21_000, 'tail README.md', 'file-reads'),
    ...command('file-other-run', 42_000, 43_000, 'cat build/Dockerfile', 'other-file-run'));
}
