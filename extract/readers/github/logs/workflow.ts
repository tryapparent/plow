import { parse } from "yaml";
import type { Job, Read, StepPolicy } from "../attempts.ts";
import { SourceError } from "../http.ts";

const pathPattern = /^\.github\/workflows\/[a-zA-Z0-9_.-]+\.ya?ml$/;

export function workflowFiles(read: Read, repo: string, head: string, path: string, event: string, policy: StepPolicy) {
  const files = new Map<string, Promise<string>>();
  function workflow(file: string) {
    if (!files.has(file)) files.set(file, load(file));
    return files.get(file)!;
  }
  async function load(file: string) {
    let source: unknown;
    try {
      source = (await read(repo, "contents/" + file + "?ref=" + head)).data;
    } catch (error) {
      if (error instanceof SourceError && !error.limited) return "{}";
      throw error;
    }
    const row = source as Record<string, unknown> | null;
    if (row?.type !== "file" || row.path !== file || row.encoding !== "base64" ||
        typeof row.content !== "string" || row.content.length > 180_000) return "{}";
    try {
      return JSON.stringify(parse(Buffer.from(row.content, "base64").toString("utf8"), { maxAliasCount: 0 })) ?? "{}";
    } catch {
      return "{}";
    }
  }

  return async (job: Job, number: number, label: string, script: string): Promise<string> => {
    // The run's head is an immutable workflow reference for push events. Other
    // events can execute a different workflow revision from the reported head.
    if (event !== "push" || !pathPattern.test(path) || !/^[0-9a-f]{40}$/.test(head) || !job.stepsComplete) return "";
    let definition = await workflow(path);
    let name = job.name;
    const separator = name.indexOf(" / ");
    if (separator >= 0) {
      const called = policy.called_workflow(definition, name.slice(0, separator));
      if (!called.startsWith("./") || !pathPattern.test(called.slice(2))) return "";
      definition = await workflow(called.slice(2));
      name = name.slice(separator + 3);
    }
    const successful = job.steps.filter(row => row.conclusion === "success" && Number(row.number) < number).map(row => row.name);
    return policy.working_directory(definition, name, script, label, JSON.stringify(successful));
  };
}
