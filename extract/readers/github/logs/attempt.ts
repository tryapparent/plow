import { bashSyntax } from "../../../syntax.ts";
import type { Job, Projected, Read, Run, StepPolicy } from "../attempts.ts";
import { clock, SourceError, text, u32 } from "../http.ts";
import { decodeNativeCompile, type NativeCompile } from "../verifier/buildkit.ts";
import type { Verifier } from "../verifier/input.ts";
import { archiveSteps, jobShellBlocks, numberedAction, numberedEntry, shellBlock, verificationCommands } from "./archive.ts";
import { workflowFiles } from "./workflow.ts";
import { workerPolicyClocks } from "./worker-policy.ts";

function combinedJobMatches(job: Job, raw: Buffer, policy: StepPolicy) {
  const matched = new Map<number, ReturnType<typeof shellBlock> | null>();
  const steps = job.steps.filter(row => text(row.conclusion) !== "skipped" && u32(row.number) > 0);
  for (const block of jobShellBlocks(raw)) {
    const matches = steps.filter(row => policy.matches_header(
      clock(row.started_at), clock(row.completed_at), block.timestamp, text(row.name) === block.name));
    const exact = matches.filter(row => text(row.name) === block.name);
    const eligible = exact.length ? exact : matches;
    if (eligible.length !== 1) continue;
    const number = u32(eligible[0].number);
    matched.set(number, matched.has(number) ? null : block);
  }
  return matched;
}

export async function stepEvidence(read: Read, repo: string, path: string, run: Run, jobs: Job[],
    loadSteps: () => Promise<StepPolicy>, detailed: boolean,
    metadata: { event: string; workflow: string; path: string; platformVerifier: boolean }, verifier?: Verifier) {
  const builds = new Map<string, NativeCompile>();
  if (!jobs.some(job => job.steps.some(row => u32(row.number) > 0))) return { records: [], pending: false, builds };
  let entries: ReturnType<typeof archiveSteps> | undefined;
  let absent = "unavailable";
  let failure: SourceError | undefined;
  try {
    const reply = await read(repo, path + "/logs");
    try {
      if (Buffer.isBuffer(reply.data)) entries = archiveSteps(reply.data);
    } catch {
      absent = "invalid";
    }
  } catch (error) {
    if (!(error instanceof SourceError) || error.limited) throw error;
    failure = error;
    absent = error.invalid ? "invalid" : "unavailable";
  }
  const policy = await loadSteps();
  if (failure && policy.retry_log(failure.status, failure.invalid)) return { records: [], pending: true, builds };
  const readAction = detailed && policy.verifier_scope(repo, metadata.workflow, metadata.path);
  const names = new Map<string, number>();
  const combinedNames = new Map<string, number>();
  for (const job of jobs) {
    names.set(job.name, (names.get(job.name) ?? 0) + 1);
    const name = job.name.replaceAll("/", "_");
    combinedNames.set(name, (combinedNames.get(name) ?? 0) + 1);
  }
  const result: Projected[] = [];
  const workingDirectory = workflowFiles(read, repo, run.head, metadata.path, metadata.event, policy);
  for (const job of jobs) {
    const name = job.name.replaceAll("/", "_");
    const combined = combinedNames.get(name) === 1 ? entries?.get(name) : null;
    let matched: ReturnType<typeof combinedJobMatches> | undefined;
    let invalidJob = false;
    if (combined && detailed) {
      try {
        matched = combinedJobMatches(job, combined.raw, policy);
      } catch {
        invalidJob = true;
      }
    }
    const numbers = new Set<number>();
    const repeated = new Set<number>();
    for (const row of job.steps) {
      const number = u32(row.number);
      if (numbers.has(number)) repeated.add(number);
      numbers.add(number);
    }
    for (const row of job.steps) {
      const number = u32(row.number);
      if (repeated.has(number)) continue;
      const label = text(row.name);
      const unique = names.get(job.name) === 1;
      const entry = unique && (!detailed || combinedNames.get(name) === 1)
        ? numberedEntry(entries, job.name, number, detailed) : undefined;
      let block: ReturnType<typeof shellBlock>;
      let coverage = entries ? (unique ? "unmatched" : "ambiguous") : absent;
      if (entry && (entry.name === label || (detailed && entry.name === label.replaceAll("/", "_")))) {
        try {
          block = shellBlock(entry.raw);
          if (block || entry.name === label) coverage = "available";
        } catch {
          coverage = "invalid";
        }
      } else if (entry === null || matched?.get(number) === null || (detailed && combined === null)) {
        coverage = "ambiguous_or_bounded";
      } else if (invalidJob) {
        coverage = "invalid";
      } else {
        block = matched?.get(number) ?? undefined;
        if (block) coverage = "available";
      }
      if (metadata.platformVerifier && verifier?.native_compile_step(job.name, label)) {
        const source = entry?.name === label ? entry : combined;
        const build = source && decodeNativeCompile(source.raw, clock(row.started_at), clock(row.completed_at));
        if (build) builds.set(job.id + "/" + number, build);
      }
      const action = readAction && !block && job.stepsComplete && combinedNames.get(name) === 1
        ? numberedAction(entries, job.name, number, label) : undefined;
      const args = [repo, run.run, run.attempt, job.id, run.head, number, text(row.status), text(row.conclusion),
        clock(row.started_at), clock(row.completed_at), coverage, block?.script ?? ""] as const;
      const syntax = detailed && block?.bash ? await bashSyntax(block.script, true) : undefined;
      const working = detailed && unique && block?.bash && policy.wrapper_candidate(block.script)
        ? await workingDirectory(job, number, label, block.script) : "";
      const commandEntry = readAction && unique && job.stepsComplete && entry?.name === label.replaceAll("/", "_")
        ? entry : undefined;
      let commands: ReturnType<typeof verificationCommands> = [];
      if (commandEntry) {
        try {
          commands = job.name === "platform / worker-policies" && label === "Prepare Platform worker policies"
            ? workerPolicyClocks(commandEntry.raw) : verificationCommands(commandEntry.raw);
        } catch {
          // A malformed log entry supplies no verified command clocks.
        }
      }
      const step = detailed ? policy.detailed_step(...args, label, JSON.stringify(syntax ?? {}),
        metadata.workflow, metadata.path, job.stepsComplete ? job.name : "", block?.bash ?? false, working, JSON.stringify(commands),
        action ? { $: "Some", value: action } : { $: "None" }) : policy.step(...args);
      if (step.$ === "Projected") result.push(step);
    }
  }
  return { records: result, pending: false, builds };
}
