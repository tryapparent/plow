import { reviewedCommandSyntax, type BashSyntax } from "../../../syntax.ts";

type Node = BashSyntax["nodes"][number];

const directShell = new Set(["exec_command", "functions.exec_command", "unified_exec.exec_command", "shell_command"]);
const idPattern = /^[1-9][0-9]{0,19}$/;
const repository = /^github\.com\/([a-z0-9][a-z0-9-]{0,38})\/([a-z0-9_.-]{1,100})$/i;
const endpoint = /^repos\/([a-zA-Z0-9][a-zA-Z0-9-]{0,38})\/([a-zA-Z0-9_.-]{1,100})\/actions\/runs\/([1-9][0-9]{0,19})(?:\/attempts\/([1-9][0-9]{0,19}))?(?:\/jobs)?$/;

function literal(node: Node, children: Node[]) {
  if ((node.type === "word" || node.type === "number") && node.text && /^[a-z0-9_.,:/=-]+$/i.test(node.text)) {
    return node.text;
  }
  if (node.type === "raw_string" && node.text) return node.text.slice(1, -1);
  if (node.type === "string" && children.length === 1 && children[0].type === "string_content" &&
      typeof children[0].text === "string" && !children[0].text.includes("\\")) return children[0].text;
}

async function argumentsFor(tool: string, input: string) {
  if (!directShell.has(tool) || input.length > 1_024 || !/(?:^|[\t '"])gh[\t ]/.test(input)) return;
  const syntax = await reviewedCommandSyntax(input);
  if (!syntax || syntax.hasError) return;
  const { nodes } = syntax;
  const root = nodes.filter(node => node.parent === 0);
  if (nodes[0].type !== "program" || root.length !== 1 || root[0].type !== "command") return;
  const children = (node: Node) => nodes.filter(child => child.named && child.parent === nodes.indexOf(node));
  const [name, ...args] = children(root[0]);
  const [executable] = name ? children(name) : [];
  if (name?.type !== "command_name" || executable?.type !== "word" || executable.text !== "gh") return;
  const values = args.map(node => literal(node, children(node)));
  if (values.every(value => value !== undefined)) return values;
}

function readOptions(args: string[], aliases: Record<string, string>, switches: readonly string[], parameters: readonly string[]) {
  const options = new Map<string, string>();
  let operand: string | undefined;
  for (let index = 0; index < args.length; index++) {
    const argument = args[index];
    if (!argument.startsWith("-")) {
      if (operand !== undefined) return;
      operand = argument;
      continue;
    }
    const equals = argument.indexOf("=");
    const flag = equals < 0 ? argument : argument.slice(0, equals);
    const key = aliases[flag] ?? flag;
    if (options.has(key)) return;
    if (switches.includes(key) && equals < 0) {
      options.set(key, "");
      continue;
    }
    if (!parameters.includes(key)) return;
    const value = equals < 0 ? args[++index] : argument.slice(equals + 1);
    if (!value || value.startsWith("-")) return;
    options.set(key, value);
  }
  if (operand !== undefined) return { operand, options };
}

function target(owner: string, repo: string, runId: string, attempt?: string) {
  if (repo === "." || repo === ".." || (attempt && !/^(?:[1-9][0-9]{0,2}|1000)$/.test(attempt))) return;
  return { host: "github.com", repo: (owner + "/" + repo).toLowerCase(), runId, ...(attempt && { attempt }) };
}

async function githubRunLookup(tool: unknown, preview: unknown) {
  if (typeof tool !== "string" || typeof preview !== "string") return;
  const args = await argumentsFor(tool, preview);
  if (!args) return;
  const [group, action, ...rest] = args;
  if (group === "run" && (action === "view" || action === "watch")) {
    const selection = action === "view"
      ? readOptions(rest, { "-R": "--repo", "-a": "--attempt", "-q": "--jq" },
          ["--exit-status", "--log", "--log-failed"], ["--repo", "--attempt", "--json", "--jq"])
      : readOptions(rest, { "-R": "--repo", "-i": "--interval" },
          ["--exit-status", "--compact"], ["--repo", "--interval"]);
    if (!selection || !idPattern.test(selection.operand)) return;
    const { operand, options } = selection;
    const repo = repository.exec(options.get("--repo") ?? "");
    const attempt = options.get("--attempt");
    const interval = options.get("--interval");
    if (repo && (!interval || idPattern.test(interval))) {
      return target(repo[1], repo[2], operand, attempt);
    }
  }
  if (group === "api") {
    const selection = readOptions(args.slice(1), { "-X": "--method", "-q": "--jq" },
      [], ["--hostname", "--method", "--jq"]);
    if (!selection || selection.options.get("--hostname") !== "github.com" ||
        (selection.options.has("--method") && selection.options.get("--method") !== "GET")) return;
    const path = endpoint.exec(selection.operand);
    if (path) return target(path[1], path[2], path[3], path[4]);
  }
}

const spendFields = ["kind", "sessionId", "eventId", "timestampMs", "callId", "turnId", "toolName", "toolInput",
  "provider", "model", "lastIncludesReasoning", "forkedFromSessionId", "last"];

export function codexSpendRecord(record: Record<string, unknown>) {
  const cumulative = record.cumulative;
  return {
    ...Object.fromEntries(spendFields.map(field => [field, record[field]])),
    cumulative: cumulative !== null && typeof cumulative === "object" && !Array.isArray(cumulative)
      ? { total_tokens: (cumulative as Record<string, unknown>).total_tokens } : undefined,
  };
}

export async function codexSpendRecordWithRunTarget(record: Record<string, unknown>) {
  const projected = codexSpendRecord(record);
  if (record.kind !== "function_call") return projected;
  try {
    const lookup = await githubRunLookup(record.toolName, record.toolInput);
    return lookup ? { ...projected, githubRunLookup: lookup } : projected;
  } catch {
    return { ...projected, retryTargetPartial: true };
  }
}
