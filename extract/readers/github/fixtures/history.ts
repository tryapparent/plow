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
export const apparent = "tryapparent/apparent";
export const nativeName = "linux / Vérification (${{ inputs.runner }})";
export const jobCredential = "Authorization: Bearer synthetic-job-credential";

export function pr(number: number, updated: number, opened = updated - 1000) {
  const merged = number === 101;
  return { number, body: unrelated, user: { login: secret }, state: merged ? "closed" : "open",
    head: { sha }, base: { repo: { full_name: "Example/Demo" } }, merge_commit_sha: merge,
    created_at: iso(opened), updated_at: iso(updated), merged_at: merged ? iso(updated - 100) : null };
}

export function pullInventory(phase: number, newestFirst: boolean) {
  const pulls = Array.from({ length: 101 }, (_, index) => pr(index + 1, veryOld + index * 10_000));
  if (phase > 0) {
    const changing = pr(102, base - 60_000, base - 70_000);
    const closed = { ...pr(103, base - 30_000), state: "closed" };
    pulls.push(phase < 2 ? changing : {
      ...changing, state: "closed", merged_at: iso(base + 400_000), updated_at: iso(base + 401_000),
    }, closed);
  }
  return newestFirst ? pulls.sort((a, b) => Date.parse(b.updated_at) - Date.parse(a.updated_at)) : pulls;
}

export function verifyPullMerges(rows: Record<string, unknown>[]) {
  assert.deepEqual(rows.map(row => row.prNumber).sort(), ["101", "102"]);
  const liveMerge = rows.find(row => row.prNumber === "102");
  assert.equal(liveMerge?.openedMs, base - 70_000);
  assert.equal(liveMerge?.timestampMs, base + 400_000);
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

export function carriedJob(entry: ReturnType<typeof job>) {
  return { ...entry, id: 503, name: "carried result", conclusion: "success",
    started_at: iso(recent + 9000), completed_at: iso(recent + 48000) };
}
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";


export async function verifyJobNameUpgrade(root: string, checkpoint: string, at: number,
  cycle: (at: number, budget: number, overrides: Record<string, string>) => Promise<void>,
  records: (root: string) => Record<string, unknown>[]) {
  const state = JSON.parse(checkpoint);
  state.repositories = { [apparent]: state.repositories[repo] };
  const backfill = state.repositories[apparent].cursors.actions_backfill;
  assert(backfill.done);
  backfill.due = (base + day) / 1000;

  const directory = join(root, "apparent-state");
  const spool = join(root, "apparent-spool");
  mkdirSync(join(directory, "terminal"), { recursive: true, mode: 0o700 });
  writeFileSync(join(directory, "checkpoint.json"), JSON.stringify(state));
  const hash = (value: string) => createHash("sha256").update(value).digest("hex");
  const oldReceipt = hash(apparent + ":2:1:" + sha);
  writeFileSync(join(directory, "terminal", oldReceipt), "terminal\n");
  const env = { PLOW_GITHUB_STATE: directory, PLOW_SPOOL: spool,
    PLOW_GITHUB_REPOSITORIES: "apparent=" + apparent, PLOW_GITHUB_WORKFLOW_LOGS: "0" };
  const rows = () => records(join(spool, "github")).filter(row => row.kind !== "github_coverage");
  await cycle(at + 1000, 100, env);
  const oldRun = rows().filter(row => row.runId === "2");
  assert.equal(oldRun.length, 1);
  assert.equal(oldRun[0].kind, "github_actions_job");
  assert.equal(oldRun[0].jobName, nativeName);
  assert.equal(oldRun[0].completedMs, veryOld + 48_000);
  const { eventId, observedMs, ...body } = oldRun[0];
  assert.equal(String(eventId).split(":")[0], hash(JSON.stringify(body)));
  assert(rows().some(row => row.kind === "github_actions_job" && row.runId === "4" && row.jobName === "Other jobs"));
  assert(!JSON.stringify(rows()).includes(jobCredential));
  const namedIds = rows().map(row => row.eventId).sort();
  await cycle(at + 2000, 100, env);
  assert.deepEqual(rows().map(row => row.eventId).sort(), namedIds);
}
