import { wireList, type WireList } from "../../readers/spool.ts";
import { bashCommand } from "../../shell.ts";
import { boundedCommandLabels } from "../../syntax.ts";
import { count } from "../wire.ts";
import { waitOutput } from "./results/input.ts";

type Fields = Record<string, unknown>;
type NestedCall = { name: string; values: Fields; commands?: string[]; operations?: string[]; parallel?: number; polls?: string[]; singleLaunch?: boolean; prTargets?: string[] };
type NestedCalls = (input: unknown) => NestedCall | undefined;

type ShellDetails = {
  $: "ShellDetails";
  words: WireList<string>;
  exact: string;
  input: string;
};

export type ToolDetails = {
  $: "ToolDetails";
  name: string;
  nested: string;
  operations: string;
  shell: WireList<ShellDetails>;
  stdin: string;
  commandMatch: string;
  waitRequest: string;
  waitResult: string;
  waitPhase: string;
  prTargets: string;
};
const maxInputLength = 16_384;
const object = (value: unknown): Fields | undefined =>
  value !== null && typeof value === "object" && !Array.isArray(value) ? value as Fields : undefined;

export function decode(line: string) {
  try {
    return object(JSON.parse(line)) ?? {};
  } catch {
    return {};
  }
}

export const noToolDetails: ToolDetails = { $: "ToolDetails", name: "", nested: "", operations: "", shell: wireList([]), stdin: "", commandMatch: "", waitRequest: "", waitResult: "", waitPhase: "", prTargets: "" };

export type UsageContext = {
  provider: string;
  model: string;
  turn: string;
  forkedFrom: string;
};

export function usageIdentifier(value: unknown) {
  return typeof value === "string" && /^[A-Za-z0-9._:-]{1,128}$/.test(value) ? value : "";
}

export function usageContext(prior: UsageContext, envelope: unknown, payload: Fields): UsageContext {
  if (envelope === "session_meta") {
    return { provider: usageIdentifier(payload.model_provider), model: "", turn: "",
      forkedFrom: usageIdentifier(payload.forked_from_id) };
  }
  if (envelope === "turn_context") {
    return { ...prior, model: usageIdentifier(payload.model), turn: usageIdentifier(payload.turn_id) };
  }
  return prior;
}

type UsageCounter = { $: "UsageCounter"; key: string; value: string };
const usageKeys = [
  "input_tokens", "cached_input_tokens", "cache_write_input_tokens", "output_tokens",
  "reasoning_output_tokens", "total_tokens",
];

export function usageCounters(value: unknown): WireList<UsageCounter> {
  const raw = object(value);
  return wireList(usageKeys.flatMap(key => {
    const value = count(raw?.[key]);
    return value === undefined ? [] : [{ $: "UsageCounter", key, value: String(value) }];
  }));
}

export function usageFacts(payload: Fields) {
  const info = object(payload.info);
  const includesReasoning = info?.last_usage_includes_reasoning;
  return {
    last: usageCounters(info?.last_token_usage),
    cumulative: usageCounters(info?.total_token_usage),
    includesReasoning: typeof includesReasoning === "boolean" ? String(includesReasoning) : "",
  };
}

export function toolDetails(payload: Fields, match: (command?: string) => string = () => "",
    calls?: NestedCalls): ToolDetails {
  if (payload.type === "function_call_output" || payload.type === "custom_tool_call_output") {
    return { ...noToolDetails, ...waitOutput(payload.output) };
  }
  if (payload.type === "web_search_call") return { ...noToolDetails, name: "web_search" };
  if (payload.type !== "function_call" && payload.type !== "custom_tool_call") return noToolDetails;
  return codexToolInput(payload, match, calls);
}

function argumentsOf(value: unknown): Fields | undefined {
  if (typeof value !== "string") return object(value);
  if (value.length > maxInputLength) return undefined;
  try {
    return object(JSON.parse(value));
  } catch {
    return undefined;
  }
}

function nestedCall(input: unknown) {
  if (typeof input !== "string" || input.length > maxInputLength) return undefined;
  const code = input.replace(/^\/\/ @exec:[^\r\n]*\r?\n/, "").trim();
  const call = /^text\(\s*await\s+tools\.(exec_command|write_stdin)\s*\(\s*\{([\s\S]*)\}\s*\)\s*\)\s*;?$/.exec(code);
  if (!call) return undefined;
  const [, name, body] = call;
  const fields = body.trim();
  const values: Fields = Object.create(null);
  const property = /\s*(?:([a-zA-Z_]\w*)|"([a-zA-Z_]\w*)")\s*:\s*("(?:[^"\\\u0000-\u001f]|\\["\\/bfnrt]|\\u[0-9a-fA-F]{4})*"|'[^'\\\r\n]*'|`(?:[^`\\$]|\$(?!\{))*`|-?(?:0|[1-9]\d*)(?:\.\d+)?|true|false|null)\s*(?:,|$)/gy;
  for (const item of fields.matchAll(property)) {
    const key = item[1] ?? item[2];
    if (Object.hasOwn(values, key)) return undefined;
    const literal = item[3];
    values[key] = literal.startsWith("'") || literal.startsWith("`") ? literal.slice(1, -1) : JSON.parse(literal);
    if (item.index + item[0].length === fields.length) return { name, values };
  }
  return undefined;
}

function shellWords(value: unknown) {
  if (typeof value !== "string" || value.length > maxInputLength || /[\r\n;|&<>]/.test(value)) return [];
  const literal = value.trim();
  if (literal.length <= 256 && /^[a-zA-Z0-9_./+\-]+(?:[ \t]+[a-zA-Z0-9_./+\-]+){0,15}$/.test(literal)) {
    return literal.split(/[ \t]+/);
  }
  const words = /^[ \t]*([a-z][a-z0-9-]{0,31})(?:[ \t]+([-+a-z0-9]{1,32}))?(?:[ \t]+([-a-z0-9]{1,32}))?(?=[ \t]|$)/.exec(value);
  return words ? words.slice(1).filter((word): word is string => word !== undefined) : [];
}

export function shellFacts(value: unknown) {
  const command = shellWords(value);
  const joined = command.join(" ");
  const exact = typeof value === "string" && value.length <= maxInputLength &&
    value.trim().replace(/[ \t]+/g, " ") === joined ? joined : "";
  return { command, exact };
}

export function inspectionFacts(input: unknown, script = bashCommand(input)) {
  if (typeof input !== "string" || input.length > 768) return undefined;
  if (!script || /[$\x60\r\n]/.test(script)) return undefined;
  const tokens = script.match(/'[^']*'|[|;]|[a-zA-Z0-9_.\/+*-]+|[ \t]+/g);
  if (!tokens || tokens.join("") !== script) return undefined;
  const segments: string[][] = [[]];
  for (const token of tokens) {
    if (/^[ \t]+$/.test(token)) continue;
    if (token.startsWith("'") && (!/^'[A-Za-z0-9_ .|()^?+*,\\-]+'$/.test(token) ||
        /[A-Za-z0-9]{21,}/.test(token))) return undefined;
    if (token === "|" || token === ";") segments.push([]);
    else segments[segments.length - 1].push(token);
  }
  if (segments.length > 12 || segments.some(part => !part.length || part.length > 12)) return undefined;
  return { exact: input, script, commands: wireList(segments.map(wireList)) };
}

function shellDetails(input: string): ShellDetails {
  const script = bashCommand(input);
  const { command, exact } = shellFacts(script);
  return { $: "ShellDetails", words: wireList(command), exact, input: input.includes("\0") ? "" : input };
}

function processId(value: unknown): string {
  return typeof value === "number" && Number.isSafeInteger(value) && value > 0 ? String(value) : "";
}

function literalCiObserver(command: string) {
  // These launchers invoke only the observer and optionally prepare its private log.
  const lines = command.trim().split("\n");
  const invocation = lines.pop() ?? "";
  const prelude = /^(?:job=\$\(mktemp -d \/tmp\/apparent-dev-[a-zA-Z0-9-]+\) \|\| exit|job=\/tmp\/apparent-dev-[a-zA-Z0-9-]+)(?:\nprintf '%s\\n' "\$job")?$/;
  if (lines.length > 0 && !prelude.test(lines.join("\n"))) return "";
  const launcher = /^python3 (?:[A-Za-z0-9_.\/-]+\/)?gh_owned_wait\.py ([1-9][0-9]{0,19}) --repo ([A-Za-z0-9][A-Za-z0-9-]{0,38}\/[A-Za-z0-9_.-]{1,100}) --head ([a-f0-9]{40}) --attempt ([1-9][0-9]{0,3}) --timeout [1-9][0-9]{0,5} --interval [1-9][0-9]{0,5}(?: >"\$job\/ci(?:-attempt-[1-9][0-9]{0,3})?\.log" 2>&1)?$/;
  const match = launcher.exec(invocation);
  if (!match) return "";
  const [, run, repo, head, attempt] = match;
  if (/\/\.{1,2}$/.test(repo)) return "";
  return ["ci-observer", repo.toLowerCase(), run, attempt, head].join("|");
}

// Decode the literal guarded shell argument without retaining its body or log path.
function dashboardProof(command: string) {
  const body = command.replace(/^python3 - <<'PY'\r?\n[\s\S]*?^PY\r?\n/m, "");
  const prelude = /^(?:[A-Za-z_][A-Za-z0-9_]*=(?:[^\s'"`;&|<>]+|\$\([^\r\n]*\))\r?\n)*$/;
  const guarded = /^(?:[A-Za-z_][A-Za-z0-9_]*=(?:"[^"\r\n]*"|[^\s'"`;&|<>]+)[ \t]+)*(?:[\w./-]*\/)?t3-build(?: --jobs [1-9][0-9]*)? -- bash -c '([^']+)'(?:[ \t]+>[ \t]*"\$[A-Za-z_][A-Za-z0-9_]*\/[\w.-]+\.log"[ \t]+2>&1)?$/m.exec(body.trimEnd());
  if (!guarded || !prelude.test(body.slice(0, guarded.index)) ||
      guarded.index + guarded[0].length !== body.trimEnd().length) return false;
  const script = guarded[1];
  return !script.includes("<<") && /&&[ \t]*\r?\n[ \t]*bash dashboard\/enablement\/thread-trace-proof\.sh[ \t]*$/.test(script.trimEnd());
}

function waitInput(name: string, values: Fields | undefined, nested: NestedCall | undefined, command: unknown) {
  if (/^(?:functions\.)?wait$/.test(name) && typeof values?.cell_id === "string" &&
      /^(?:g[0-9]{1,9}:)?[0-9]{1,15}$/.test(values.cell_id)) return "cell|" + values.cell_id;
  if (nested?.polls?.length) return "processes|" + nested.polls.join("|");
  if ((nested?.name === "write_stdin" || /^(?:(?:functions|unified_exec)\.)?write_stdin$/.test(name)) &&
      values?.chars === "" && processId(values.session_id)) return "process|" + processId(values.session_id);
  if (typeof command !== "string") return "";
  const head = /^landed=([a-f0-9]{40})$/m.exec(command)?.[1];
  const ci = /^python3 [^\s]+\/gh_owned_wait\.py "\$run" --repo ([A-Za-z0-9_.-]{1,100}\/[A-Za-z0-9_.-]{1,100}) --head "\$landed" --attempt "\$attempt" /m.exec(command)?.[1];
  if (head && ci && /^bash [^\s]+\/observe-rollout\.sh "\$landed" /m.test(command) &&
      / timeout [0-9]+ python3 "\$proof\/verify-delivered\.py" /m.test(command)) return ["post-merge", ci, head].join("|");
  if (/^(?:[\w./-]*\/)?t3-build(?: [^\r\n]*?)? -- bash platform\/enablement\/git\/transport\/push\.sh(?= |$)/m.test(command) ||
      /^(?:exec )?bash platform\/enablement\/git\/transport\/push\.sh(?:[ \t]+[A-Za-z0-9_./:-]+)*$/.test(command.trim())) {
    return "command|platform/enablement/git/transport/push.sh";
  }
  if (dashboardProof(command)) return "command|dashboard/enablement/thread-trace-proof.sh";
  if (/^(?:[\w./-]*\/)?t3-build(?: [^\r\n]*?)? -- bash "\$proof\/(?:dashboard-)?verify\.sh"(?= |$)/m.test(command)) {
    return "command|dashboard/enablement/verify.sh";
  }
  if (/^(?:exec )?gh run watch [1-9][0-9]{0,19}(?: [A-Za-z0-9_./-]+)*$/.test(command.trim())) return "command|github-actions-wait";
  return literalCiObserver(command) || (nested?.singleLaunch ? "command" : "");
}

function parallelInput(commands: string[]) {
  const slots = commands.map(command => waitInput("exec_command", undefined, undefined, command) || "command");
  const batch = "parallel|" + commands.length;
  return slots.some(slot => slot !== "command") ? [batch, ...slots].join(";") : batch;
}

function codexToolInput(payload: Fields, match: (command?: string) => string,
    calls?: NestedCalls): ToolDetails {
  const name = typeof payload.name === "string" && payload.name.length <= 128 ? payload.name : "";
  const wrapper = name === "exec" || name === "functions.exec";
  const nested = wrapper && payload.type === "custom_tool_call" ? (calls ?? nestedCall)(payload.input) : undefined;
  const values = nested?.values ?? argumentsOf(payload.arguments);
  const chars = values?.chars;
  const command = values?.cmd ?? values?.command;
  const shell = wrapper ? nested?.name === "exec_command" : /^(?:functions\.|unified_exec\.)?(?:exec_command|shell_command)$/.test(name);
  const commands = wrapper && nested?.commands ? nested.commands : shell && typeof command === "string" ? [command] : [];
  return {
    $: "ToolDetails",
    name,
    nested: nested?.name ?? "",
    operations: nested?.operations?.join(",") ?? "",
    shell: wireList(commands.map(shellDetails)),
    stdin: typeof chars !== "string" ? "" : chars.length === 0 ? "empty" : "nonempty",
    commandMatch: [...new Set(commands.map(match).filter(Boolean))].sort().join(","),
    waitRequest: nested?.parallel ? parallelInput(commands) : waitInput(name, values, nested, shell ? command : undefined),
    waitResult: "",
    waitPhase: "",
    prTargets: nested?.prTargets?.join(",") ?? "",
  };
}

export async function longCommandLabels(tool: ToolDetails): Promise<string> {
  const wrapped = tool.name === "exec" || tool.name === "functions.exec";
  if (wrapped && tool.nested !== "exec_command") return "";
  const shell = tool.shell;
  if ("head" in shell && !("head" in shell.tail) &&
      shell.head.input.length > 1024 && [...shell.head.input].length > 1024) {
    return boundedCommandLabels(shell.head.input);
  }
  return "";
}
