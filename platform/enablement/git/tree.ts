import { execFileSync } from "node:child_process";

export type BendList<T = string> = { $: "Nil" } | { $: "Con"; head: T; tail: BendList<T> };

export const git = (...args: string[]) => execFileSync("git", args, {
  maxBuffer: 64 * 1024 * 1024, stdio: ["pipe", "pipe", "pipe"],
});
export const gitText = (...args: string[]) => git(...args).toString("utf8").trim();
export const gitFields = (...args: string[]) =>
  new TextDecoder("utf-8", { fatal: true }).decode(git(...args)).split("\0").filter(Boolean);

export function list<T>(values: readonly T[]): BendList<T> {
  return values.reduceRight<BendList<T>>((tail, head) => ({ $: "Con", head, tail }), { $: "Nil" });
}

export function candidateTrees(rules: { valid_tree_pair(from: string, to: string): boolean }, args: string[]) {
  const [from, to] = args;
  if ((args.length !== 0 && args.length !== 2) || !rules.valid_tree_pair(from ?? "", to ?? "")) {
    throw Error("Expected two Git object IDs, or no arguments to check the index");
  }
  if (from && to) return { base: from, staged: to, fromIndex: false };
  const staged = gitText("write-tree");
  try {
    return { base: gitText("rev-parse", "--verify", "--quiet", "HEAD^{tree}"), staged, fromIndex: true };
  } catch (error) {
    if ((error as { status?: number }).status !== 1) throw error;
    return { base: gitText("hash-object", "-t", "tree", "-w", "--stdin"), staged, fromIndex: true };
  }
}
