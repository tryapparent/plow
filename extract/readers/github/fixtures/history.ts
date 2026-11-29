export const base = Date.parse("2026-07-10T18:00:00Z");
export const day = 86_400_000;
export const iso = (value: number) => new Date(value).toISOString().replace(".000Z", "Z");
export const sha = "a".repeat(40);
export const merge = "b".repeat(40);
export const recent = base - 600_000;
export const veryOld = base - 24 * day;
export const secret = "fixture-secret";
export const unrelated = "Synthetic Private Person";
export const repo = "example/demo";

export function pr(number: number, updated: number, opened = updated - 1000) {
  const merged = number === 101;
  return { number, body: unrelated, user: { login: secret }, state: merged ? "closed" : "open",
    head: { sha }, base: { repo: { full_name: "Example/Demo" } }, merge_commit_sha: merge,
    created_at: iso(opened), updated_at: iso(updated), merged_at: merged ? iso(updated - 100) : null };
}

export function run(runId: number, attempt: number, at: number, status: string, conclusion: string | null) {
  return { id: runId, run_attempt: attempt, head_sha: sha, created_at: iso(at), run_started_at: iso(at + 4000),
    updated_at: iso(at + 50_000), workflow_id: 4, status, conclusion, actor: { login: unrelated }, repository: { id: 40 },
    pull_requests: [{ number: 101, base: { repo: { id: 40 } } }] };
}

export function job(runId: number, attempt: number, at: number, status: string, conclusion: string | null) {
  return { id: runId * 100 + attempt, run_id: runId, run_attempt: attempt, head_sha: sha, runner_id: 4,
    name: attempt === 2 ? unrelated : "build", status, conclusion, created_at: iso(at + 6000),
    started_at: iso(at + 9000), completed_at: status === "completed" ? iso(at + 48_000) : null,
    runner_name: unrelated, steps: [{ name: secret }], log_url: "/private/path" };
}
