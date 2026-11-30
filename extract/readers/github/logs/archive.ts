import { inflateRawSync } from "node:zlib";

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
    if (!step) continue;
    const key = step[1] + "/" + step[2];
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
    steps.set(key, { name: step[3], raw });
  }
  if (offset !== end) invalid();
  return steps;
}

export function shellBlock(raw: Buffer) {
  const lines = decoder.decode(raw).split("\n", 128);
  const first = lines[0]?.replace(/^\d{4}-\S+ /, "").replace(/\r$/, "");
  if (!first?.startsWith("##[group]Run ")) return undefined;
  const commands: string[] = [];
  for (const line of lines.slice(1)) {
    const value = line.replace(/^\d{4}-\S+ /, "").replace(/\x1b\[[0-9;]*m/g, "").replace(/\r$/, "");
    if (value.startsWith("shell: ")) {
      if (first.slice(13) !== commands[0]) return undefined;
      return { script: commands.join("\n"), bash: /^shell: (?:\S+\/)?(?:bash|sh) /.test(value) };
    }
    if (value.startsWith("##[") || value.startsWith("env:")) break;
    commands.push(value);
  }
  return undefined;
}
