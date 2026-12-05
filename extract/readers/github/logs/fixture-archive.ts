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

export const dispatch = (suite: string) => [
  '##[group]Run case "$PLOW_VERIFY_SUITE" in',
  'case "$PLOW_VERIFY_SUITE" in',
  "  etl) bash platform/enablement/verify.sh --etl ;;",
  "  grafana) bash platform/enablement/grafana.sh ;;",
  "  *) exit 2 ;;",
  "esac",
  "shell: /usr/bin/bash --noprofile --norc -e -o pipefail {0}",
  "env:",
  "  PLOW_VERIFY_PREPARED_IMAGES: 1",
  "  PLOW_VERIFY_SUITE: " + suite,
  "##[endgroup]",
];
export const wrappedLog = (at: (offset: number) => string, offset: number, suite: string, commands = dispatch(suite)) => [
  ...["runner prelude", "##[group]Run ./platform/enablement/verification/images", "with:", "  suite: " + suite, "##[endgroup]"]
    .map(line => at(offset + 1400) + " " + line),
  at(offset + 1450) + " cache setup",
  ...commands.map(line => at(offset + 3000) + " " + line),
].join("\n");

export function workerPolicyLog(at: (offset: number) => string) {
  return [
    [21_100, "##[start-action display=Identify the previous worker cache;id=__self.previous-cache]"],
    [21_200, "##[end-action id=__self.previous-cache;outcome=success;conclusion=success;duration_ms=100]"],
    [22_000, "##[start-action display=Compile worker policies with layer cache;id=__self.build]"],
    [22_100, "#0 building with default instance"],
    [22_200, "#3 importing cache manifest from gha:private-fixture"],
    [22_600, "#3 DONE 0.4s"],
    [23_000, "#4 [native-source 7/7] RUN mkdir policy && NODE_OPTIONS=foo node transform/cli/main.ts --compile-native-source policy"],
    [30_000, "#4 DONE 7.0s"],
    [31_000, "#5 [native-transform 1/1] RUN node transform/cli/main.ts --link-native policy"],
    [33_000, "#5 DONE 2.0s"],
    [34_000, "##[end-action id=__self.build;outcome=success;conclusion=success;duration_ms=12000]"],
    [35_000, "##[start-action display=Upload compiled worker policies;id=__self.upload]"],
    [36_000, "##[end-action id=__self.upload;outcome=success;conclusion=success;duration_ms=1000]"],
  ].map(([offset,line])=>at(Number(offset))+" "+line).join("\n");
}

export function assertWorkerClocks(row: {scriptCommands: Record<string,{name:string;start:number;end:number}>}, created: number) {
  const commands = Object.values(row.scriptCommands).map(c=>[c.name,c.start-created,c.end-created]).sort();
  assert.deepEqual(commands,[
    ["Generate native worker policy source",23000,30000],
    ["Identify worker policy cache",21100,21200],
    ["Link native worker policy",31000,33000],
    ["Transfer worker policy cache",22200,22600],
    ["Upload compiled worker policies",35000,36000],
  ]);
}
