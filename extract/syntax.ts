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

export function reviewedCommandSyntax(input: string) {
  if (input.length > maxSourceLength || input.endsWith(" [arguments omitted]")) return undefined;
  const script = bashCommand(input);
  return script ? bashSyntax(script, true) : undefined;
}

function codexCommandPreview(record: Record<string, unknown>) {
  if (record.kind !== "function_call" || typeof record.toolInput !== "string" ||
      record.toolInput.length > 1038 || typeof record.toolName !== "string") return undefined;
  const tool = record.toolName.replace(/^(?:functions|unified_exec)\./, "");
  if (tool === "exec_command" || tool === "shell_command") return record.toolInput;
  if (tool === "exec" && record.toolInput.startsWith("exec_command: ")) return record.toolInput.slice(14);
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
