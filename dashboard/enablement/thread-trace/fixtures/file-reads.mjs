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

export function repositoryRevisitFixture(start, t3, github, codex, criticalThread, command) {
  const repository = 'tryapparent/plow';
  const linkAttempt = (thread, repo, number) => {
    const id = 'revisit-ci-' + number;
    t3.push({kind:'t3_pr_link', eventId:'link-' + id, threadKey:'fixture:' + thread,
      repository:repo, prNumber:String(number), timestampMs:start + 30_000});
    github.push({kind:'github_actions_attempt', eventId:id, repository:repo,
      prNumber:String(number), runId:String(number + 100), attempt:'1', headSha:'d'.repeat(40),
      conclusion:'failure', createdMs:start + 3000, executionStartedMs:start + 4000,
      executionCompletedMs:start + 30_000, timestampMs:start + 30_000});
  };
  linkAttempt('file-reads', repository, 301);
  for (const [thread, repo, number] of [
    ['file-revisit-independent', repository, 302],
    ['file-revisit-other-repo', 'fixture/other', 303],
    ['file-revisit-ambiguous', repository, 304],
  ]) {
    t3.push(criticalThread(thread, 'completed', 4_000, 5_000, 36_000));
    linkAttempt(thread, repo, number);
    codex.push(...command(thread + '-first', 23_000, 24_000, 'cat build/Dockerfile', thread),
      ...command(thread + '-latest', 26_000, 27_000, "nl -ba build/Dockerfile | sed -n '8,40p'", thread));
  }
  linkAttempt('file-revisit-ambiguous', 'fixture/other', 305);
}
