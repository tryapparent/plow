import { withHookPolicy } from "./bend/policy.ts";
import { candidateTrees, gitFields, gitText, list, type BendList } from "./tree.ts";

type TreeEntry = { $: "Entry"; mode: string; kind: string; path: string };
type Violation = { directory: string; files: number; directories: number; limit: number };
export type WidthPolicy = {
  valid_tree_pair(from: string, to: string): boolean;
  has_first_party_changes(paths: BendList<string>): boolean;
  check_width(before: BendList<TreeEntry>, after: BendList<TreeEntry>, changed: BendList<string>): BendList<Violation>;
};

function treeEntries(treeish: string): BendList<TreeEntry> {
  return list(gitFields("ls-tree", "-rz", "--full-tree", treeish).map((entry) => {
    const split = entry.indexOf("\t");
    const [mode, kind] = entry.slice(0, split).split(" ");
    return { $: "Entry", mode, kind, path: entry.slice(split + 1) };
  }));
}

export function checkDirectoryWidth(policy: WidthPolicy, base: string, candidate: string, changed: BendList) {
  if (!policy.has_first_party_changes(changed)) return true;
  const violations: Violation[] = [];
  const result = policy.check_width(treeEntries(base), treeEntries(candidate), changed);
  for (let node = result; node.$ === "Con"; node = node.tail) violations.push(node.head);
  violations.sort((a, b) => a.directory < b.directory ? -1 : a.directory > b.directory ? 1 : 0);
  for (const { directory: path, files, directories, limit } of violations) {
    console.error(`directory-width check: ${JSON.stringify(path || ".")} has ${files} files and ${directories} ordinary subdirectories (limit ${limit} each). Split changes by responsibility.`);
  }
  return !violations.length;
}

if (import.meta.main) {
  await withHookPolicy<WidthPolicy>(new URL("./policy/width.bend", import.meta.url), (policy) => {
    const { base, staged, fromIndex } = candidateTrees(policy, process.argv.slice(2));
    const changed = list(gitFields("diff", "--name-only", "--no-renames", "-z", base, staged, "--"));
    if (!checkDirectoryWidth(policy, base, staged, changed)) process.exitCode = 1;
    if (fromIndex && gitText("write-tree") !== staged) throw Error("Git index changed during the directory-width check");
  }).catch((error: unknown) => {
    console.error(`directory-width check: ${error instanceof Error ? error.message : error}`);
    process.exitCode = 1;
  });
}
