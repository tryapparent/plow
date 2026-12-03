import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { buildPolicy, loadPolicy } from "../../../platform/enablement/bend/compiler.ts";
import { fixturePolicy } from "../../harness/codex/read.ts";
import { decode, toolDetails } from "../../harness/codex/input.ts";

type RunProjection = { run(id: string, thread: string, session: string, started: string, completed: string): string };

const object = (value: unknown) => (value && typeof value === "object" ? value as Record<string, unknown> : {});
const string = (value: unknown) => typeof value === "string" ? value : "";
const millis = (value: unknown) => String(Date.parse(string(value)));

export async function fixtureRunPolicy(scratch: string) {
  const path = process.env.PLOW_T3_RUN_MODULE ?? await buildPolicy(scratch, new URL("../../readers/project.bend", import.meta.url), "t3-run.mjs");
  return loadPolicy<RunProjection>(path);
}

export function projectRun(policy: RunProjection, raw: string) {
  const run = object(JSON.parse(raw));
  const line = policy.run(string(run.id), string(run.threadId), string(run.sessionId), millis(run.startedAt), millis(run.completedAt));
  if (!line) throw Error("Invalid T3 run identity or clocks");
  return line;
}

export function projectRollout(policy: Awaited<ReturnType<typeof fixturePolicy>>, raw: string) {
  let session = "";
  const output: string[] = [];
  for (const [index, line] of raw.split("\n").entries()) {
    const envelope = decode(line);
    const payload = object(envelope.payload);
    const step = policy.rollout(session, string(envelope.type), string(payload.type), string(payload.id),
      string(payload.call_id),
      millis(envelope.timestamp), index + 1, toolDetails(payload));
    if (step.$ === "Rejected") throw Error("Invalid Codex session identity");
    session = step.session;
    if (step.line) output.push(step.line);
  }
  return output;
}

if (import.meta.main) {
  const [workdir, ...extra] = process.argv.slice(2);
  if (!workdir || extra.length) throw Error("Expected the candidate work directory");
  const policy = await fixturePolicy(workdir);
  const runPolicy = await fixtureRunPolicy(workdir);
  const fixture = (name: string) => readFileSync(new URL(`./${name}`, import.meta.url), "utf8");
  const events = projectRollout(policy, fixture("codex.jsonl"));
  const run = projectRun(runPolicy, fixture("t3.json"));
  const spool = join(workdir, "spool");
  mkdirSync(spool, { mode: 0o700 });
  writeFileSync(join(spool, "codex.jsonl"), events.join("\n") + "\n", { flag: "wx", mode: 0o600 });
  writeFileSync(join(spool, "t3.jsonl"), run + "\n", { flag: "wx", mode: 0o600 });
}
