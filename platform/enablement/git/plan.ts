import type { HookRules } from "./check-bend-paths.ts";
import { git, gitFields, list } from "./tree.ts";

const streams = ["extract", "transform", "load", "dashboard", "platform", "public"];
const manifests = streams.map(stream => `${stream}/enablement/verification.json`);

function readInputs(tree: string) {
  const inputs = new Map<string, string[]>();
  for (const entry of gitFields("ls-tree", "-z", tree, "--", ...manifests)) {
    const tab = entry.indexOf("\t");
    const [mode, , oid] = entry.slice(0, tab).split(" ");
    const path = entry.slice(tab + 1);
    try {
      if (mode !== "100644" && mode !== "100755") throw Error("Expected a regular file");
      const config = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(git("cat-file", "blob", oid)));
      if (!config || typeof config !== "object" || Array.isArray(config)) throw Error("Expected a JSON object");
      if (!Object.hasOwn(config, "inputs")) continue;
      if (!Array.isArray(config.inputs) || !config.inputs.every((pattern: unknown) =>
        typeof pattern === "string" && /^(?!\/)(?!.*\/\/)[^\u0000]+$/.test(pattern)
        && !pattern.split("/").some(part => part === "." || part === "..")
        && pattern.split("*").length <= 2 && !(pattern.includes("*") && pattern.endsWith("/")))) {
        throw Error("Expected inputs to be an array of repository-relative paths, directory prefixes, or patterns with one *");
      }
      inputs.set(path, config.inputs);
    } catch (error) {
      throw Error(`Cannot read ${path} at ${tree}: ${error instanceof Error ? error.message : error}`);
    }
  }
  return inputs;
}

export function verificationPlan(rules: HookRules, base: string, head: string): string[] {
  if (!base || !head || !rules.valid_tree_pair(base, head)) throw Error("Expected two Git object IDs");
  const changed = list(gitFields("diff", "--name-only", "--no-renames", "-z", base, head, "--"));
  const before = readInputs(base);
  const after = readInputs(head);
  let fallback: ReturnType<typeof readInputs> | undefined;
  const selected = rules.verification_required("hooks", changed, list([])) ? ["hooks"] : [];
  for (const [index, stream] of streams.entries()) {
    const path = manifests[index];
    const previous = before.get(path);
    const candidate = after.get(path);
    if (after.size && !candidate) throw Error(`Missing verification inputs in ${path} at ${head}`);
    const patterns = previous || candidate ? [...new Set([...(previous ?? []), ...(candidate ?? [])])]
      : (fallback ??= readInputs("HEAD")).get(path);
    if (!patterns) throw Error(`Missing verification inputs in ${path}`);
    if (rules.verification_required(stream, changed, list(patterns))) selected.push(stream);
  }
  return selected;
}
