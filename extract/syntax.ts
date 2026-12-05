import { createRequire } from "node:module";
import { Language, Parser, type Node } from "web-tree-sitter";
import { bashCommand } from "./shell.ts";

type SyntaxNode = { type: string; named: boolean; parent: number; startIndex: number; endIndex: number; text?: string };
export type BashSyntax = { language: "bash"; hasError: boolean; nodes: SyntaxNode[] };

const require = createRequire(import.meta.url);
const maxSourceLength = 16_384;
const maxNodes = 4_096;
let parser: Promise<Parser> | undefined;

async function loadParser() {
  await Parser.init();
  const bash = await Language.load(require.resolve("tree-sitter-bash/tree-sitter-bash.wasm"));
  const parser = new Parser();
  parser.setLanguage(bash);
  return parser;
}

export async function bashSyntax(source: string, retainCommands = false): Promise<BashSyntax | undefined> {
  if (source.length > maxSourceLength) return undefined;
  parser ??= loadParser();
  const tree = (await parser).parse(source);
  if (!tree) throw Error("Bash syntax parser returned no tree");
  try {
    const nodes: SyntaxNode[] = [];
    const pending: { node: Node; parent: number }[] = [{ node: tree.rootNode, parent: -1 }];
    while (pending.length) {
      if (nodes.length >= maxNodes) return undefined;
      const { node, parent } = pending.pop()!;
      const index = nodes.length;
      const fact: SyntaxNode = { type: node.type, named: node.isNamed, parent, startIndex: node.startIndex, endIndex: node.endIndex };
      if (node.childCount === 0 || (retainCommands && node.type === "command"
          && (node.parent?.type === "program" || node.parent?.type === "pipeline"))) fact.text = node.text;
      nodes.push(fact);
      for (let i = node.childCount - 1; i >= 0; i--) {
        pending.push({ node: node.child(i)!, parent: index });
      }
    }
    return { language: "bash", hasError: tree.rootNode.hasError, nodes };
  } finally {
    tree.delete();
  }
}

const projectedPrograms = new Set("awk bash cargo cat chmod cmp cp curl date docker echo find git gh head jq ls mkdir mktemp mv node npm printf python python3 rg sed sh sort tail t3-build tee test timeout tr uniq wc xargs".split(" "));
const projectedActions = new Map([
  ["git", new Set("checkout clone commit diff fetch log merge pull push rebase restore rev-parse show status switch".split(" "))],
  ["cargo", new Set("build check clippy fmt test".split(" "))],
  ["npm", new Set("ci install test".split(" "))],
  ["docker", new Set("build compose inspect logs ps pull run".split(" "))],
  ["gh", new Set(["pr", "run"])],
]);
const projectedGroups = new Set("checks diff list ps run status up view watch".split(" "));

function approvedWords(program: string, action?: string, subcommand?: string): boolean {
  if (!projectedPrograms.has(program)) return false;
  if (action === undefined) return true;
  if (!projectedActions.get(program)?.has(action)) return false;
  return subcommand === undefined ||
    ((program === "gh" || (program === "docker" && action === "compose")) && projectedGroups.has(subcommand));
}

function commandWords(node: number, children: number[][], nodes: SyntaxNode[]) {
  const name = children[node].find(index => nodes[index].type === "command_name");
  if (name === undefined || children[name].length !== 1) return undefined;
  const program = nodes[children[name][0]].text ?? "";
  if (!projectedPrograms.has(program)) return undefined;
  const index = children[node].indexOf(name);
  const action = nodes[children[node][index + 1]]?.text;
  const subcommand = nodes[children[node][index + 2]]?.text;
  if (!action || !approvedWords(program, action)) return program;
  return subcommand && approvedWords(program, action, subcommand)
    ? [program, action, subcommand].join(" ")
    : [program, action].join(" ");
}

function projectedCommand(node: number, children: number[][], nodes: SyntaxNode[]): string | undefined {
  if (nodes[node].type === "command") return commandWords(node, children, nodes);
  if (nodes[node].type !== "redirected_statement") return undefined;
  const body = children[node].filter(index => !nodes[index].type.endsWith("_redirect"));
  if (body.length !== 1 || nodes[body[0]].type !== "command") return undefined;
  return commandWords(body[0], children, nodes);
}

function projectedStage(node: number, children: number[][], nodes: SyntaxNode[]) {
  if (nodes[node].type !== "pipeline") return projectedCommand(node, children, nodes);
  const members = children[node].filter(index => !["|", "|&"].includes(nodes[index].type));
  const parts = members.map(index => projectedCommand(index, children, nodes));
  return parts.length >= 2 && parts.every(Boolean) ? parts.join(" | ") : undefined;
}

// Decode only simple sequences and pipelines. Never serialize syntax nodes from private input.
export async function boundedCommandLabels(input: string): Promise<string> {
  const script = bashCommand(input);
  if (!script) return "";
  const facts = await bashSyntax(script);
  if (!facts || facts.hasError || facts.nodes[0]?.type !== "program") return "";
  const { nodes } = facts;
  if (nodes.some(node => ["command_substitution", "process_substitution", "&"].includes(node.type))) return "";
  const children: number[][] = nodes.map(() => []);
  for (let i = 1; i < nodes.length; i++) children[nodes[i].parent].push(i);
  const stages = children[0].filter(index => ![";", "comment", "variable_assignment"].includes(nodes[index].type));
  const plans = stages.map(index => projectedStage(index, children, nodes));
  const plan = plans.join("; ");
  const parts = plan.split(/; | \| /);
  return parts.length <= 24 && plans.every(Boolean) ? plan : "";
}

function retainedCommandLabels(input: unknown): string | undefined {
  if (typeof input !== "string" || input.length > 1024) return undefined;
  const parts = input.split(/; | \| /);
  if (parts.length > 24) return undefined;
  return parts.every(part => {
    const words = part.split(" ");
    return words.length <= 3 && words.every(Boolean) && approvedWords(words[0], words[1], words[2]);
  }) ? input : undefined;
}

export function reviewedCommandSyntax(input: string) {
  if (input.length > maxSourceLength || input.endsWith(" [arguments omitted]")) return undefined;
  const script = bashCommand(input);
  return script ? bashSyntax(script, true) : undefined;
}

function codexCommandPreview(record: Record<string, unknown>) {
  if (record.kind !== "function_call" || typeof record.toolInput !== "string" ||
      record.toolInput.length > 1038 || typeof record.toolName !== "string") return undefined;
  const tool = record.toolName.replace(/^(?:functions|unified_exec)\./, "");
  const labels = retainedCommandLabels(record.commandLabels);
  if (tool === "exec_command" || tool === "shell_command") return labels ?? record.toolInput;
  if (tool === "exec" && record.toolInput.startsWith("exec_command: ")) return labels ?? record.toolInput.slice(14);
}

export function reviewedCommandPreview(source: string, record: Record<string, unknown>) {
  if (source === "codex_history") return codexCommandPreview(record);
  if ((source === "t3_history" && record.kind === "operation" && record.operation === "command_execution") ||
      (source === "github_history" && record.kind === "github_actions_step")) return record.toolInput;
}

export async function addCommandSyntax<Row extends { syntax?: BashSyntax }>(rows: Row[], reviewed: (row: Row) => unknown,
    provider?: (row: Row) => unknown) {
  let nodes = 0;
  for (const row of rows) {
    const input = reviewed(row);
    const command = input ?? provider?.(row);
    if (typeof command !== "string") continue;
    if (nodes >= 100_000) return true;
    const syntax = typeof input === "string" ? await reviewedCommandSyntax(command) : await bashSyntax(command);
    nodes += syntax?.nodes.length ?? 0;
    if (nodes > 100_000) return true;
    row.syntax = syntax;
  }
  return false;
}
