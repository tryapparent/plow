import assert from "node:assert/strict";
import { deflateRawSync } from "node:zlib";

export function archive(files: [string, string][]) {
  const bodies: Buffer[] = [];
  const entries: Buffer[] = [];
  let offset = 0;
  for (const [path, content] of files) {
    const name = Buffer.from(path);
    const text = Buffer.from(content);
    const compressed = deflateRawSync(text);
    const local = Buffer.alloc(30);
    const central = Buffer.alloc(46);
    local.writeUInt32LE(0x04034b50);
    local.writeUInt16LE(8, 8);
    local.writeUInt32LE(compressed.length, 18);
    local.writeUInt32LE(text.length, 22);
    local.writeUInt16LE(name.length, 26);
    central.writeUInt32LE(0x02014b50);
    central.writeUInt16LE(8, 10);
    central.writeUInt32LE(compressed.length, 20);
    central.writeUInt32LE(text.length, 24);
    central.writeUInt16LE(name.length, 28);
    central.writeUInt32LE(offset, 42);
    bodies.push(local, name, compressed);
    entries.push(central, name);
    offset += local.length + name.length + compressed.length;
  }
  const directory = Buffer.concat(entries);
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50);
  end.writeUInt16LE(files.length, 8);
  end.writeUInt16LE(files.length, 10);
  end.writeUInt32LE(directory.length, 12);
  end.writeUInt32LE(offset, 16);
  return Buffer.concat([...bodies, directory, end]);
}
export const wrapper = "bash ./verify.sh --etl";
export const checkout = "Run actions/checkout@v4";
export const workflow = [
  "defaults:", "  run:", "    working-directory: ./platform/enablement",
  "jobs:", "  build:", "    steps:", "      - uses: actions/checkout@v4",
  "      - name: Verify platform", "        run: " + wrapper,
  "      - name: Verify dashboard", "        working-directory: dashboard/enablement", "        run: " + wrapper,
  "      - name: Verify dynamic", '        working-directory: ${{ vars.DIRECTORY }}', "        run: " + wrapper,
].join("\n");

function commandTiming(key: string, start: number, end: number, status: number) {
  return `PLOW_CI_COMMAND_V1 ${key} ${(start / 1000).toFixed(6)} ${(end / 1000).toFixed(6)} ${status}`;
}

export function timedVerificationLog(created: number, at: (offset: number) => string, outer: string) {
  return [
    outer,
    at(42_000) + " " + commandTiming("platform-self-host", created + 24_000, created + 42_000, 0),
    at(45_000) + " " + commandTiming("platform-etl", created + 25_000, created + 45_000, 7),
    at(47_000) + " " + commandTiming("grafana-access", created + 25_000, created + 47_000, 0),
  ].join("\n");
}

export function assertVerificationClocks(timed: Record<string, { start: number; end: number; status: number }>, created: number) {
  assert.deepEqual(Object.keys(timed).sort(), ["platform-etl", "platform-self-host"]);
  assert.deepEqual([timed["platform-etl"].start, timed["platform-etl"].end, timed["platform-etl"].status],
    [created + 25_000, created + 45_000, 7]);
}
