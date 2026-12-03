import type { List, Projected } from "../attempts.ts";
import { id, text, type Row } from "../http.ts";

type VerifierStep = { $: "Step"; number: number; label: string; status: string; conclusion: string; start: number; end: number; nativeOutcome: string; nativeElapsed: number };
export type VerifierJob = { $: "Job"; id: string; label: string; status: string; conclusion: string; created: number;
  start: number; end: number; steps: List<VerifierStep> };
export type Verifier = {
  cohort(repo: string, workflow: string, path: string, event: string, branch: string): boolean;
  native_compile_step(job: string, step: string): boolean;
  verifier_record(repo: string, run: string, attempt: number, head: string, runCreated: number, created: number, started: number,
    updated: number, first: number, last: number, conclusion: string, jobs: List<VerifierJob>): Projected;
};

export const platformVerifier = (repo: string, row: Row, verifier: Verifier | undefined) =>
  verifier?.cohort(repo, id(row.workflow_id), text(row.path), text(row.event), text(row.head_branch)) ?? false;
