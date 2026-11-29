import { wireList, type WireList } from "../../readers/spool.ts";
import { bashCommand } from "../../shell.ts";

type Fields = Record<string, unknown>;
type NestedCall = { name: string; values: Fields; commands?: string[] };
type NestedCalls = (input: unknown) => NestedCall | undefined;

type ShellDetails = {
  $: "ShellDetails";
  words: WireList<string>;
  exact: string;
  inspected: WireList<WireList<string>>;
  inspectionInput: string;
};

export type ToolDetails = {
  $: "ToolDetails";
  name: string;
  nested: string;
  shell: WireList<ShellDetails>;
  stdin: string;
  commandMatch: string;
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

export const noToolDetails: ToolDetails = { $: "ToolDetails", name: "", nested: "", shell: wireList([]), stdin: "", commandMatch: "" };

export function toolDetails(payload: Fields, match: (command?: string) => string = () => "",
    calls?: NestedCalls): ToolDetails {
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
  const inspection = inspectionFacts(input, script);
  return { $: "ShellDetails", words: wireList(command), exact,
    inspected: inspection?.commands ?? wireList([]), inspectionInput: inspection?.exact ?? "" };
}

function codexToolInput(payload: Fields, match: (command?: string) => string,
    calls?: NestedCalls): ToolDetails {
  const name = typeof payload.name === "string" && payload.name.length <= 128 ? payload.name : "";
  const wrapper = name === "exec" || name === "functions.exec";
  const nested = payload.type === "custom_tool_call" ? (calls ?? nestedCall)(payload.input) : undefined;
  const values = nested?.values ?? argumentsOf(payload.arguments);
  const chars = values?.chars;
  const command = values?.cmd ?? values?.command;
  const shell = wrapper ? nested?.name === "exec_command" : /^(?:functions\.|unified_exec\.)?(?:exec_command|shell_command)$/.test(name);
  const commands = wrapper && nested?.commands ? nested.commands : shell && typeof command === "string" ? [command] : [];
  return {
    $: "ToolDetails",
    name,
    nested: nested?.name ?? "",
    shell: wireList(commands.map(shellDetails)),
    stdin: typeof chars !== "string" ? "" : chars.length === 0 ? "empty" : "nonempty",
    commandMatch: [...new Set(commands.map(match).filter(Boolean))].sort().join(","),
  };
}
