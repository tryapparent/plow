const stageHeader = /^#(\d{1,5}) \[native-transform \d+\/\d+\] RUN mkdir policy && NODE_OPTIONS=--max-old-space-size=\d{1,6} node transform\/cli\/main\.ts --compile-native policy$/;
const terminal = /^#(\d{1,5}) (CACHED|DONE (\d{1,4})\.(\d{1,3})s)$/;
const logLine = /^(\d{4}-\d\d-\d\dT\S+) (.*)$/;

export type NativeCompile = { outcome: "cached" | "compiled"; elapsedMs: number };

export function decodeNativeCompile(raw: Buffer, start: number, end: number): NativeCompile | undefined {
  if (start <= 0 || end < start || raw.length > 1024 * 1024) return;
  let stage: string | undefined;
  let seen = false;
  let result: NativeCompile | undefined;
  for (const line of raw.toString("utf8").split(/\r?\n/)) {
    const source = logLine.exec(line);
    if (!source) continue;
    const at = Date.parse(source[1]);
    if (!(at >= start && at <= end)) continue;
    const message = source[2];
    if (message.startsWith("#0 building with ")) stage = undefined;
    const header = stageHeader.exec(message);
    if (header && header[1] !== stage) {
      if (seen) return;
      seen = true;
      stage = header[1];
    }
    const finish = terminal.exec(message);
    if (!finish || finish[1] !== stage) continue;
    const outcome = finish[2] === "CACHED" ? "cached" : "compiled";
    const elapsedMs = outcome === "cached" ? 0 : Number(finish[3]) * 1000 + Number(finish[4].padEnd(3, "0"));
    if ((outcome === "compiled" && elapsedMs === 0) || (result && (result.outcome !== outcome || result.elapsedMs !== elapsedMs))) return;
    result = { outcome, elapsedMs };
  }
  return result;
}
