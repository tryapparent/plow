import { inflateRawSync } from "node:zlib";
import type { List } from "../attempts.ts";

const entryLimit = 1024 * 1024;
const totalLimit = 32 * entryLimit;
const decoder = new TextDecoder("utf-8", { fatal: true });

function invalid(): never {
  throw new SyntaxError("Unsupported GitHub log archive");
}

export function archiveSteps(bytes: Buffer) {
  const end = bytes.length - 22;
  if (end < 0 || bytes.readUInt32LE(end) !== 0x06054b50 || bytes.readUInt32LE(end + 4) !== 0) invalid();
  const count = bytes.readUInt16LE(end + 10);
  const size = bytes.readUInt32LE(end + 12);
  const start = bytes.readUInt32LE(end + 16);
  if (count > 4096 || count !== bytes.readUInt16LE(end + 8) || start + size !== end) invalid();
  const steps = new Map<string, { name: string; raw: Buffer } | null>();
  let expanded = 0;
  let offset = start;
  for (let index = 0; index < count; index++) {
    if (offset + 46 > end || bytes.readUInt32LE(offset) !== 0x02014b50) invalid();
    const method = bytes.readUInt16LE(offset + 10);
    const packed = bytes.readUInt32LE(offset + 20);
    const unpacked = bytes.readUInt32LE(offset + 24);
    const nameSize = bytes.readUInt16LE(offset + 28);
    const local = bytes.readUInt32LE(offset + 42);
    const nameStart = offset + 46;
    offset = nameStart + nameSize + bytes.readUInt16LE(offset + 30) + bytes.readUInt16LE(offset + 32);
    if (offset > end) invalid();
    const name = decoder.decode(bytes.subarray(nameStart, nameStart + nameSize));
    const step = /^([^/]+)\/([1-9][0-9]*)_([^/]+)\.txt$/.exec(name);
    const job = /^(?:0|[1-9][0-9]*)_([^/]+)\.txt$/.exec(name);
    if (!step && !job) continue;
    const key = step ? step[1] + "/" + step[2] : job![1];
    if (steps.has(key) || unpacked > entryLimit || expanded + unpacked > totalLimit || (method !== 0 && method !== 8)) {
      steps.set(key, null);
      continue;
    }
    if (local + 30 > start || bytes.readUInt32LE(local) !== 0x04034b50) invalid();
    const body = local + 30 + bytes.readUInt16LE(local + 26) + bytes.readUInt16LE(local + 28);
    if (body + packed > start || (method === 0 && packed !== unpacked)) invalid();
    const payload = bytes.subarray(body, body + packed);
    const raw = method === 0 ? payload : inflateRawSync(payload, { maxOutputLength: Math.max(1, unpacked) });
    if (raw.length !== unpacked) invalid();
    expanded += raw.length;
    steps.set(key, { name: step ? step[3] : job![1], raw });
  }
  if (offset !== end) invalid();
  return steps;
}

type ShellBlock = { name: string; timestamp: number; script: string; bash: boolean; shellLine: number };

function logValue(line = "") {
  return line.replace(/^\d{4}-\S+ /, "").replace(/\x1b\[[0-9;]*m/g, "").replace(/\r$/, "");
}

function shellBlockAt(lines: string[], offset: number): ShellBlock | undefined {
  const header = /^(\d{4}-\S+) (##\[group\]Run (.*))$/.exec(lines[offset]?.replace(/\r$/, "") ?? "");
  if (!header) return undefined;
  const commands: string[] = [];
  for (let i = offset + 1; i < Math.min(lines.length, offset + 128); i += 1) {
    const value = logValue(lines[i]);
    if (value.startsWith("shell: ")) {
      if (header[3] !== commands[0]) return undefined;
      return { name: header[2].slice(9), timestamp: Date.parse(header[1]) || 0,
        script: commands.join("\n"), bash: /^shell: (?:\S+\/)?(?:bash|sh) /.test(value), shellLine: i };
    }
    if (value.startsWith("##[") || value.startsWith("env:")) break;
    commands.push(value);
  }
  return undefined;
}

export function shellBlock(raw: Buffer) {
  return shellBlockAt(decoder.decode(raw).split("\n", 128), 0);
}

type Dispatch = { $: "Dispatch"; at: number; script: string; shell: string; prepared: string; suite: string };
export type ActionLog = { $: "ActionLog"; at: number; action: string; inputs: string; dispatches: List<Dispatch> };

export function numberedEntry(entries: ReturnType<typeof archiveSteps> | undefined, job: string, number: number, detailed: boolean) {
  const original = entries?.get(job + "/" + number);
  const name = job.replaceAll("/", "_");
  if (!detailed || name === job) return original;
  const normalized = entries?.get(name + "/" + number);
  return original === undefined ? normalized : normalized === undefined ? original : null;
}

export function numberedAction(entries: ReturnType<typeof archiveSteps> | undefined, job: string, number: number, label: string) {
  const name = job.replaceAll("/", "_");
  if (name !== job && entries?.has(job + "/" + number)) return;
  const entry = entries?.get(name + "/" + number);
  if (entry?.name !== label.replaceAll("/", "_")) return;
  try {
    return stepAction(entry.raw);
  } catch {
    return undefined;
  }
}

export function stepAction(raw: Buffer): ActionLog | undefined {
  const lines = decoder.decode(raw).split("\n");
  const opening = lines.slice(0, 8).findIndex(line => logValue(line).startsWith("##[group]"));
  const header = /^(\d{4}-\S+) ##\[group\]Run (\S+)\r?$/.exec(lines[opening] ?? "");
  if (!header || header[2].length > 256 || logValue(lines[opening + 1]) !== "with:" || logValue(lines[opening + 3]) !== "##[endgroup]") return;
  const inputs = logValue(lines[opening + 2]);
  if (inputs.length > 128) return;
  let dispatches: ActionLog["dispatches"] = { $: "Nil" };
  let count = 0;
  for (let i = opening + 4; i < lines.length; i++) {
    if (!lines[i].includes(" ##[group]Run ")) continue;
    if (logValue(lines[i]) === logValue(lines[opening])) return;
    const block = shellBlockAt(lines, i);
    const script = block?.script ?? logValue(lines[i]).slice("##[group]Run ".length);
    if (++count > 32 || script.length > 4096) return;
    const start = block ? block.shellLine + 1 : -1;
    const env = logValue(lines[start]) === "env:" ? environment(lines.slice(start + 1, start + 33)) : undefined;
    dispatches = { $: "Con", tail: dispatches, head: { $: "Dispatch", at: block?.timestamp ?? 0,
      script, shell: logValue(lines[start - 1]),
      prepared: env?.get("PLOW_VERIFY_PREPARED_IMAGES") ?? "", suite: env?.get("PLOW_VERIFY_SUITE") ?? "" } };
  }
  return { $: "ActionLog", at: Date.parse(header[1]) || 0, action: header[2], inputs, dispatches };
}

function environment(lines: string[]) {
  const bindings = new Map<string, string>();
  for (const line of lines) {
    const value = logValue(line);
    if (value === "##[endgroup]") return bindings;
    const entry = /^  ([A-Za-z_][A-Za-z0-9_]*): (.*)$/.exec(value);
    if (!entry || bindings.has(entry[1])) return;
    bindings.set(entry[1], entry[2]);
  }
}

export function jobShellBlocks(raw: Buffer) {
  const lines = decoder.decode(raw).split("\n");
  const blocks: ShellBlock[] = [];
  for (const [i, line] of lines.entries()) {
    if (!line.includes(" ##[group]Run ")) continue;
    const block = shellBlockAt(lines, i);
    if (block) blocks.push(block);
    if (blocks.length > 256) return [];
  }
  return blocks;
}

export function verificationCommands(raw: Buffer) {
  const commands = [];
  for (const line of decoder.decode(raw).split("\n")) {
    const match = /^PLOW_CI_COMMAND_V1 ([a-z-]{1,32}) ([0-9]{10})\.([0-9]{6}) ([0-9]{10})\.([0-9]{6}) ([0-9]{1,3})$/.exec(logValue(line));
    if (!match) continue;
    if (commands.length >= 16) return [];
    const [, key, start, startFraction, end, endFraction, status] = match;
    commands.push({ key, start: Number(start + startFraction.slice(0, 3)),
      end: Number(end + endFraction.slice(0, 3)), status: Number(status) });
  }
  return commands;
}
