/** Decode bounded GitHub runner and BuildKit clock records. Labels are assigned by Bend2. */
export type CommandClock = { key: string; start: number; end: number; status: number };

const phases = new Map([
  ["--compile-native-source", "native-source"],
  ["--compile-native", "native-build"],
  ["--link-native", "native-link"],
  ["--compile-thread-trace", "thread-trace"],
  ["--compile-ci-verifier", "ci-verifier"],
  ["--compile-thread-metadata", "thread-metadata"],
]);
const actions = new Map([
  ["Stage the previous worker cache inputs", "cache-stage"],
  ["Identify the previous worker cache", "cache-identify"],
  ["Remove the previous cache input snapshot", "cache-cleanup"],
  ["Upload compiled worker policies", "artifact-upload"],
]);
const startAction = /^##\[start-action display=([^;]{1,120});id=([A-Za-z0-9._-]{1,150})\]$/;
const endAction = /^##\[end-action id=([A-Za-z0-9._-]{1,150});outcome=(success|failure|skipped|cancelled);conclusion=[a-z]+;duration_ms=(\d{1,8})\]$/;
const stage = /^#(\d{1,5}) \[[^\]]+\] RUN .*\bnode transform\/cli\/main\.ts (--[a-z-]+) policy$/;
const cache = /^#(\d{1,5}) (importing cache manifest from|exporting to|exporting cache to) (?:gha|GitHub Actions Cache)(?::|\s|$)/;
const done = /^#(\d{1,5}) DONE (\d{1,4}(?:\.\d{1,3})?)s$/;

export function workerPolicyClocks(raw: Buffer): CommandClock[] {
  const commands: CommandClock[] = [];
  const active = new Map<string, {key: string; start: number}>();
  const stages = new Map<string, string>();
  let builds = 0;
  let compiling = "";
  for (const rawLine of raw.toString("utf8").split(/\r?\n/)) {
    const row = /^(\d{4}-\d\d-\d\dT\S+) (.*)$/.exec(rawLine);
    if (!row) continue;
    const at = Date.parse(row[1]);
    if (!Number.isFinite(at)) continue;
    const value = row[2].replace(/\x1b\[[0-9;]*m/g, "");
    const begin = startAction.exec(value);
    if (begin) {
      if (begin[1] === "Compile worker policies with layer cache") compiling = begin[2];
      const key = actions.get(begin[1]);
      if (key) {
        if (active.has(begin[2])) return [];
        active.set(begin[2], {key,start:at});
      }
      continue;
    }
    const finish = endAction.exec(value);
    if (finish) {
      const row = active.get(finish[1]);
      active.delete(finish[1]);
      if (row && (finish[2] === "success" || finish[2] === "failure") && at > row.start) {
        commands.push({...row,end:at,status:finish[2] === "success" ? 0 : 1});
      }
      if (compiling === finish[1]) compiling = "";
      continue;
    }
    if (!compiling) continue;
    if (value.startsWith("#0 building with ") && ++builds > 1) return [];
    const vertex = stage.exec(value);
    const cached = cache.exec(value);
    const id = vertex?.[1] ?? cached?.[1];
    const key = vertex ? phases.get(vertex[2]) : cached && "cache-transfer-" + cached[1];
    if (id && key) stages.set(id,key);
    const completed = done.exec(value);
    if (!completed) continue;
    const label = stages.get(completed[1]);
    if (!label) continue;
    const duration = Math.round(Number(completed[2]) * 1000);
    if (duration > 0) commands.push({key:label,start:at-duration,end:at,status:0});
    stages.delete(completed[1]);
  }
  return commands.length <= 24 ? commands : [];
}
