import { wireList, type WireList } from "../../readers/spool.ts";

type Fields = Record<string, unknown>;

type CodexToolInput = {
  name: string;
  nested: string;
  command: string[];
  exact: string;
  stdin: string;
};

export type ToolDetails = Omit<CodexToolInput, "command"> & { $: "ToolDetails"; command: WireList<string> };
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

export const noToolDetails: ToolDetails = { $: "ToolDetails", name: "", nested: "", command: { $: "Nil" }, exact: "", stdin: "" };

export function toolDetails(payload: Fields): ToolDetails {
  if (payload.type !== "function_call" && payload.type !== "custom_tool_call") return noToolDetails;
  const { command, ...details } = codexToolInput(payload);
  return { $: "ToolDetails", ...details, command: wireList(command) };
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

function codexToolInput(payload: Fields): CodexToolInput {
  const name = typeof payload.name === "string" && payload.name.length <= 128 ? payload.name : "";
  const nested = payload.type === "custom_tool_call" ? nestedCall(payload.input) : undefined;
  const values = nested?.values ?? argumentsOf(payload.arguments);
  const shell = values?.cmd ?? values?.command;
  const command = shellWords(shell);
  const joined = command.join(" ");
  const chars = values?.chars;
  return {
    name,
    nested: nested?.name ?? "",
    command,
    exact: typeof shell === "string" && shell.length <= maxInputLength && shell.trim().replace(/[ \t]+/g, " ") === joined ? joined : "",
    stdin: typeof chars !== "string" ? "" : chars.length === 0 ? "empty" : "nonempty",
  };
}
