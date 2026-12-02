import assert from "node:assert/strict";

export function watchMessages(id: string, time: string, watch: string) {
  return ["fixture", "unbound"].map(suffix => ({
    id: "message:pr-watch:" + suffix, threadId: id, runId: id + "-run", createdAt: time,
    notification: { source: { kind: "monitor", pullRequest: { host: "github.com", repository: "Fixture/Repo",
      number: 42, headSha: "a".repeat(40), watchStartedAt: watch } },
      outcome: "failed", summary: "#42: checks failed" },
  }));
}

export function assertWatchResults(rows: Record<string, unknown>[], now: string, old: string) {
  const watches = rows.filter(row => row.kind === "t3_pr_watch_result");
  assert.equal(watches.length, 1);
  assert.equal(watches[0].eventId, "fixture:message:pr-watch:fixture");
  assert.equal(watches[0].repository, "fixture/repo");
  assert.equal(watches[0].headSha, "a".repeat(40));
  assert.equal(watches[0].status, "failure");
  assert.equal(watches[0].startedMs, Date.parse(now));
  assert.equal(watches[0].createdMs, Date.parse(old));
}
