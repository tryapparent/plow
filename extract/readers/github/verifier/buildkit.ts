const stageHeader = /^#(\d{1,5}) \[(native-source|native-transform) \d+\/\d+\] RUN (.+)$/;
const compileSource = /^mkdir policy && NODE_OPTIONS=--max-old-space-size=\d{1,6} node transform\/cli\/main\.ts --compile-native-source policy$/;
const compileLegacy = /^(?:mkdir policy && )?NODE_OPTIONS=--max-old-space-size=\d{1,6} node transform\/cli\/main\.ts --compile-native policy$/;
const linkNative = "node transform/cli/main.ts --link-native policy";
const terminal = /^#(\d{1,5}) (CACHED|DONE (\d{1,4})\.(\d{1,3})s)$/;
const logLine = /^(\d{4}-\d\d-\d\dT\S+) (.*)$/;

export type NativeCompile = { outcome: "cached" | "compiled"; elapsedMs: number };
type Phase = "source" | "link" | "legacy";
type Stage = { id: string; build: number; result?: NativeCompile };

function nativePhase(stage: string, command: string): Phase | undefined {
  if (stage === "native-source") return compileSource.test(command) ? "source" : undefined;
  if (command === linkNative) return "link";
  if (compileLegacy.test(command)) return "legacy";
}

export function decodeNativeCompile(raw: Buffer, start: number, end: number): NativeCompile | undefined {
  if (start <= 0 || end < start || raw.length > 1024 * 1024) return;
  let build = 0;
  const stages = new Map<Phase, Stage>();
  for (const line of raw.toString("utf8").split(/\r?\n/)) {
    const source = logLine.exec(line);
    if (!source) continue;
    const at = Date.parse(source[1]);
    if (!(at >= start && at <= end)) continue;
    const message = source[2];
    if (message.startsWith("#0 building with ")) build++;
    const header = stageHeader.exec(message);
    if (header) {
      const phase = nativePhase(header[2], header[3]);
      if (!phase) continue;
      const stage = stages.get(phase);
      if (stage && (stage.id !== header[1] || stage.build !== build)) return;
      if (!stage) stages.set(phase, { id: header[1], build });
      continue;
    }
    const finish = terminal.exec(message);
    if (!finish) continue;
    const stage = [...stages.values()].find(candidate => candidate.id === finish[1] && candidate.build === build);
    if (!stage) continue;
    const outcome = finish[2] === "CACHED" ? "cached" : "compiled";
    const elapsedMs = outcome === "cached" ? 0 : Number(finish[3]) * 1000 + Number(finish[4].padEnd(3, "0"));
    const { result } = stage;
    if ((outcome === "compiled" && elapsedMs === 0) || (result && (result.outcome !== outcome || result.elapsedMs !== elapsedMs))) return;
    stage.result = { outcome, elapsedMs };
  }
  if (stages.size === 1) return stages.get("legacy")?.result;
  const source = stages.get("source");
  const link = stages.get("link");
  if (stages.size !== 2 || !source?.result || !link?.result || source.build !== link.build || source.id === link.id) return;
  const elapsedMs = source.result.elapsedMs + link.result.elapsedMs;
  return { outcome: elapsedMs ? "compiled" : "cached", elapsedMs };
}
