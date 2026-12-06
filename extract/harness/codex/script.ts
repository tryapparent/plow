import { createRequire } from "node:module";
import { Language, Parser, type Node } from "web-tree-sitter";

type Fields = Record<string, unknown>;
const require = createRequire(import.meta.url);
let javascript: Promise<Parser> | undefined;

async function load() {
  await Parser.init();
  const grammar = await Language.load(require.resolve("@repomix/tree-sitter-wasms/out/tree-sitter-javascript.wasm"));
  const parser = new Parser();
  parser.setLanguage(grammar);
  return parser;
}

function literal(node: Node | null): string | undefined {
  if (!node || (node.type !== "string" && node.type !== "template_string") ||
      node.namedChildren.some(child => child.type === "template_substitution")) return undefined;
  const raw = node.text.slice(1, -1);
  const text = node.type === "template_string" ? raw.replace(/\r\n?/g, "\n") : raw;
  const escaped = /\\(?:u\{([0-9a-fA-F]+)\}|u([0-9a-fA-F]{4})|x([0-9a-fA-F]{2})|(\r\n?|[\s\S]))/g;
  let valid = true;
  const decoded = text.replace(escaped, (full, point, unicode, hex, short, offset: number) => {
    if (point || unicode || hex) {
      const value = Number.parseInt(point ?? unicode ?? hex, 16);
      if (value <= 0x10ffff) return String.fromCodePoint(value);
      valid = false;
      return "";
    }
    switch (short) {
      case "\r\n":
      case "\r":
      case "\n": return "";
      case "n": return "\n";
      case "r": return "\r";
      case "t": return "\t";
      case "b": return "\b";
      case "f": return "\f";
      case "v": return "\v";
      case "0":
        if (!/\d/.test(text[offset + full.length] ?? "")) return "\0";
        break;
      case "x":
      case "u": break;
      default:
        if (!/[1-9]/.test(short)) return short;
    }
    valid = false;
    return "";
  });
  return valid ? decoded : undefined;
}

function toolCall(node: Node) {
  if (node.type !== "call_expression") return "";
  const callee = node.childForFieldName("function");
  if (callee?.type !== "member_expression" || callee.childForFieldName("object")?.text !== "tools") return "";
  const name = callee.childForFieldName("property")?.text;
  return name && /^[a-zA-Z0-9_]{1,128}$/.test(name) ? name : "";
}

function argumentsOf(node: Node): Fields | undefined {
  const args = node.childForFieldName("arguments")?.namedChildren.filter(child => child.type !== "comment");
  if (args?.length !== 1 || args[0].type !== "object") return undefined;
  const values: Fields = Object.create(null);
  for (const item of args[0].namedChildren) {
    if (item.type === "comment") continue;
    if (item.type !== "pair") return undefined;
    const key = item.childForFieldName("key");
    const name = key?.type === "property_identifier" ? key.text : literal(key);
    if (!name || Object.hasOwn(values, name)) return undefined;
    const value = item.childForFieldName("value");
    values[name] = (name === "session_id" || name === "number") && value?.type === "number" && /^\d{1,15}$/.test(value.text)
      ? Number(value.text) : literal(value);
  }
  return values;
}

function onlyChild(node: Node | null): Node | undefined {
  const children = node?.namedChildren.filter(child => child.type !== "comment");
  return children?.length === 1 ? children[0] : undefined;
}

function wrappedPatch(root: Node): boolean {
  const statement = onlyChild(root);
  if (statement?.type !== "expression_statement") return false;
  const expression = onlyChild(statement);
  const awaited = expression?.type === "call_expression" &&
    expression.childForFieldName("function")?.text === "text"
    ? onlyChild(expression.childForFieldName("arguments")) : expression;
  const call = awaited?.type === "await_expression" ? onlyChild(awaited) : undefined;
  if (call?.type !== "call_expression") return false;
  const callee = call.childForFieldName("function");
  if (callee?.type !== "member_expression" || callee.text.replace(/\s/g, "") !== "tools.apply_patch") return false;
  const argument = onlyChild(call.childForFieldName("arguments")) ?? null;
  return literal(argument) !== undefined;
}

function awaitedStatement(root: Node): Node | undefined {
  const expression = onlyChild(onlyChild(root) ?? null);
  const wrapped = expression?.type === "call_expression" &&
    expression.childForFieldName("function")?.text === "text"
    ? onlyChild(expression.childForFieldName("arguments")) : expression;
  return wrapped?.type === "await_expression" ? onlyChild(wrapped) : undefined;
}

function groupCalls(call: Node | undefined): Node[] {
  const callee = call?.childForFieldName("function")?.text;
  if (call?.type !== "call_expression" || (callee !== "Promise.allSettled" && callee !== "Promise.all")) return [];
  const array = onlyChild(call.childForFieldName("arguments"));
  if (array?.type !== "array") return [];
  const calls = array.namedChildren.filter(child => child.type !== "comment");
  const commas = array.children.filter(child => child.type === ",").length;
  return calls.length >= 2 && calls.length <= 8 && (commas === calls.length - 1 ||
    (commas === calls.length && array.children.filter(child => child.type !== "comment").at(-2)?.type === ",")) ? calls : [];
}

function prAction(name: string, values: Fields | undefined): string {
  const repository = "[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}";
  if (name === "mcp__t3_code__watch_pull_request" && typeof values?.url === "string") {
    if (Object.hasOwn(values, "repository") || Object.hasOwn(values, "number")) return "";
    const target = new RegExp(`^https://github\\.com/(${repository})/pull/([1-9][0-9]{0,9})$`).exec(values.url);
    return target ? target[1].toLowerCase() + "#" + target[2] : "";
  }
  if (!prTool(name) ||
      typeof values?.repository !== "string" || !new RegExp(`^${repository}$`).test(values.repository) ||
      typeof values.number !== "number" || values.number < 1 || values.number > 9_999_999_999 ||
      Object.hasOwn(values, "stack")) return "";
  return values.repository.toLowerCase() + "#" + values.number;
}

function prTool(name: string): boolean {
  return /^mcp__t3_code__(watch_pull_request|pull_request_read|pull_request_merge)$/.test(name);
}

function awaitedValue(expression: Node | undefined): Node | undefined {
  if (expression?.type === "member_expression") return awaitedValue(expression.childForFieldName("object") ?? undefined);
  if (expression?.type === "parenthesized_expression") return awaitedValue(onlyChild(expression));
  if (expression?.type === "await_expression") return onlyChild(expression);
}

function prCalls(root: Node, calls: Node[]): string {
  // Only top-level awaited calls and literal awaited groups establish targets.
  // Reject the whole wrapper if any other call uses the tools object.
  const statements = root.namedChildren.filter(child => child.type !== "comment");
  const expressions = statements.flatMap(statement => statement.type === "lexical_declaration"
    ? statement.namedChildren.map(node => node.childForFieldName("value") ?? undefined)
    : [statement.type === "expression_statement" ? onlyChild(statement) : undefined]);
  const toolStatements = expressions.flatMap(expression => {
    const wrapped = expression?.type === "call_expression" &&
      expression.childForFieldName("function")?.text === "text"
      ? onlyChild(expression.childForFieldName("arguments")) : expression;
    const call = awaitedValue(wrapped);
    return call ? (toolCall(call) ? [call] : groupCalls(call)) : [];
  });
  if (!calls.length || calls.length !== toolStatements.length ||
      calls.some(call => !toolStatements.some(statement => statement.id === call.id))) return "";
  const targets = calls.map(call => prAction(toolCall(call), argumentsOf(call)));
  if (calls.some((call, index) => !targets[index] && prTool(toolCall(call)))) return "";
  const prs = [...new Set(targets.filter(Boolean))].sort().join(",");
  return prs && targets.some(target => target === "") ? prs + "|" : prs;
}

function parallelCommands(calls: Node[]): string[] {
  const commands = calls.map(call => toolCall(call) === "exec_command" ? argumentsOf(call)?.cmd : undefined);
  return commands.every(cmd => typeof cmd === "string" && cmd.trim() && !cmd.includes("\0")) ? commands as string[] : [];
}

function parallelPolls(calls: Node[]): string[] {
  const ids = calls.map(call => {
    const args = toolCall(call) === "write_stdin" ? argumentsOf(call) : undefined;
    return args?.chars === "" && typeof args.session_id === "number" && args.session_id > 0 ? String(args.session_id) : "";
  });
  return ids.every(Boolean) && new Set(ids).size === ids.length ? ids : [];
}

function mappedPolls(root: Node): string[] {
  // Only decode the literal ID array of an unconditional map of empty polls.
  const statement = onlyChild(root);
  if (statement?.type !== "expression_statement") return [];
  const map = /^await\s+Promise\.all(?:Settled)?\(\[([1-9][0-9]{0,14}(?:,\s*[1-9][0-9]{0,14}){1,7})\]\.map\(([\s\S]+)\)\);?$/.exec(statement.text);
  const poll = /^async\s+(\w+)\s*=>\s*text\(\{\1,\s*\.\.\.await\s+tools\.write_stdin\(\{session_id:\s*\1,\s*chars:\s*(?:""|'')(?:,\s*yield_time_ms:\s*[0-9]{1,6})?(?:,\s*max_output_tokens:\s*[0-9]{1,6})?\}\)\}\)$/;
  if (!map || !poll.test(map[2])) return [];
  const ids = map[1].split(/,\s*/);
  return new Set(ids).size === ids.length ? ids : [];
}

export async function loadNestedCalls() {
  javascript ??= load();
  const parser = await javascript;
  return (input: unknown) => {
    if (typeof input !== "string" || input.length > 16_384) return undefined;
    const tree = parser.parse(input);
    if (!tree) return undefined;
    try {
      if (tree.rootNode.hasError) return undefined;
      if (wrappedPatch(tree.rootNode)) return { name: "apply_patch", values: {} };
      const batch = groupCalls(awaitedStatement(tree.rootNode));
      const parallel = parallelCommands(batch);
      if (parallel.length > 0) return { name: "", values: {}, commands: parallel, parallel: parallel.length };
      const directPolls = parallelPolls(batch);
      const polls = directPolls.length > 0 ? directPolls : mappedPolls(tree.rootNode);
      if (polls.length > 0) return { name: "", values: {}, polls, operations: polls.map(() => "empty_process_poll") };
      const direct = awaitedStatement(tree.rootNode);
      const singleLaunch = Boolean(direct && toolCall(direct) === "exec_command");
      let found: { name: string; values: Fields } | undefined;
      const commands: string[] = [];
      const operations: string[] = [];
      const calls: Node[] = [];
      let count = 0;
      let toolReferences = 0;
      let shellCount = 0;
      let scanned = 0;
      const pending = [tree.rootNode];
      while (pending.length > 0) {
        const node = pending.pop()!;
        if (++scanned > 4_096) return undefined;
        if (node.type === "identifier" && node.text === "tools") toolReferences++;
        const name = toolCall(node);
        if (name) {
          if (++count > 8) return undefined;
          calls.push(node);
          const values = argumentsOf(node);
          if ((name === "exec_command" || name === "write_stdin") && ++shellCount === 1 && values) found = { name, values };
          if (name === "exec_command" && typeof values?.cmd === "string") commands.push(values.cmd);
          if (name === "write_stdin" && values?.chars === "" &&
              typeof values.session_id === "number" && values.session_id > 0) operations.push("empty_process_poll");
          if (name !== "exec_command" && name !== "write_stdin") operations.push(name);
        }
        pending.push(...node.namedChildren.reverse());
      }
      return { ...(shellCount === 1 && found ? found : { name: "", values: {}, commands }), operations, singleLaunch,
        prTargets: toolReferences === count ? prCalls(tree.rootNode, calls) : "" };
    } finally {
      tree.delete();
    }
  };
}
