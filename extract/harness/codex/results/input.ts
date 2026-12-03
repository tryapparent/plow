import { wireList } from "../../../readers/spool.ts";

type ResultLine = {
  $: "ResultLine";
  block: number;
  line: number;
  scope: string;
  head: string;
  diagnostic: string;
  project: string;
};

const header = /^Chunk ID: [a-f0-9]{1,32}\r?\nWall time: \d+(?:\.\d+)? seconds\r?\nProcess exited with code (\d{1,3})\r?\n(?:Original token count: \d+\r?\n)?(?:Final output|Output):\r?\n/;
const scriptHeader = /^Script (?:completed|running)\r?\nWall time \d+(?:\.\d+)? seconds\r?\nOutput:\r?\n$/;
const scopeLine = /^pre-push: verifying ([a-z]{1,16}) at ([a-f0-9]{40})$/;
const sshLine = /^Connection to github\.com(?: port \d{1,5})? closed by remote host\.$/;
const poolLine = /^ *Network (plow-runtime-[a-z0-9]{6})_default Error Error response from daemon: all predefined address pools have been fully subnetted$/;
const cleanupLine = /^Dashboard fixture cleanup failed for (plow-runtime-[a-z0-9]{6})[.] See \/tmp\/apparent-dev-plow-runtime-([a-zA-Z0-9]{6})\/cleanup[.]log$/;
const maxText = 256 << 10;
const maxMarkers = 64;

function jsonObject(text: string): Record<string, unknown> {
  try {
    const value = JSON.parse(text);
    return value !== null && typeof value === "object" && !Array.isArray(value) ? value : {};
  } catch {
    return {};
  }
}

function processId(value: unknown): string {
  return typeof value === "number" && Number.isSafeInteger(value) && value > 0 ? String(value) : "";
}

function parallelResult(text: unknown): string {
  if (typeof text !== "string" || text.length > maxText) return "";
  try {
    const batch = JSON.parse(text);
    if (!Array.isArray(batch) || batch.length < 2 || batch.length > 8) return "";
    const handles = batch.map(item => {
      if (item?.status === "rejected") return "-";
      const chunk = item?.status === "fulfilled" ? item.value : item;
      if (typeof chunk?.chunk_id !== "string" || !/^[a-f0-9]{1,32}$/.test(chunk.chunk_id)) return "";
      return processId(chunk.session_id) || (Number.isInteger(chunk.exit_code) ? "-" : "");
    });
    return handles.every(Boolean) && handles.some(handle => handle !== "-") ? "parallel|" + handles.join(",") : "";
  } catch {
    return "";
  }
}

export function waitOutput(output: unknown) {
  if (Array.isArray(output) && (output.length > maxMarkers || output[0]?.type !== "input_text")) return {};
  const blocks: unknown[] = Array.isArray(output)
    ? output.map(block => block?.type === "input_text" ? block.text : undefined)
    : [output];
  const header = typeof blocks[0] === "string" ? blocks[0] : "";
  const cell = /^Script running with cell ID ((?:g[0-9]{1,9}:)?[0-9]{1,15})\r?\n/.exec(header)?.[1];
  const receipts = blocks.length > 1 ? blocks.slice(1) : blocks;
  const parsed = receipts.map(value => typeof value === "string" && value.length <= maxText ? jsonObject(value) : {});
  const chunk = parsed.length === 1 && typeof parsed[0].chunk_id === "string" ? parsed[0] : undefined;
  const process = processId(chunk?.session_id);
  const legacyProcess = /^Chunk ID: [a-z0-9]+\r?\nWall time: [0-9.]+ seconds\r?\nProcess running with session ID ([0-9]{1,15})\r?\n/.exec(header)?.[1];
  const parallel = blocks.length === 2 && scriptHeader.test(header) ? parallelResult(blocks[1]) : "";
  const waitResult = cell ? "cell|" + cell : process || legacyProcess ? "process|" + (process || legacyProcess) : parallel;
  const phases = new Set<string>();
  for (const receipt of parsed) {
    if (typeof receipt.chunk_id !== "string" || typeof receipt.output !== "string") continue;
    for (const line of receipt.output.split("\n")) {
      if (line.length > 600 || !line.startsWith('{"version"')) continue;
      const event = jsonObject(line);
      const { repo, run, attempt, head, reason } = event;
      if (event.version !== "1.1.0" || event.code !== 0 || reason !== "success") continue;
      if (typeof repo === "string" && /^[A-Za-z0-9_.-]{1,100}\/[A-Za-z0-9_.-]{1,100}$/.test(repo) &&
          typeof head === "string" && /^[0-9a-f]{40}$/.test(head) && processId(run) && processId(attempt)) {
        phases.add(["ci-success", repo, String(run), String(attempt), head].join("|"));
      }
    }
  }
  return { waitResult, waitPhase: phases.size === 1 ? [...phases][0] : "" };
}

export function decodeResult(kind: unknown, output: unknown) {
  let blocks: unknown[];
  let first = 0;
  let headerLength = 0;
  let exit = "";
  if (kind === "function_call_output" && typeof output === "string" && output.length <= maxText) {
    const direct = header.exec(output);
    if (!direct) return;
    blocks = [output];
    headerLength = direct[0].length;
    exit = direct[1];
  } else if (kind === "custom_tool_call_output" && Array.isArray(output) && output.length <= 64 &&
      output[0]?.type === "input_text" && typeof output[0].text === "string" && scriptHeader.test(output[0].text)) {
    blocks = output;
    first = 1;
  } else {
    return;
  }
  const lines: ResultLine[] = [];
  let budget = maxText;
  for (let block = first; block < blocks.length; block++) {
    const part = blocks[block] as { type?: unknown; text?: unknown } | string | null;
    const value = typeof part === "string" && first === 0 ? part : typeof part === "object" && part?.type === "input_text" ? part.text : undefined;
    if (typeof value !== "string") continue;
    budget -= value.length;
    if (budget < 0) return;
    const wrapped = first === 1 ? jsonObject(value) : {};
    const outputText = typeof wrapped.chunk_id === "string" && /^[a-f0-9]+$/.test(wrapped.chunk_id) && typeof wrapped.output === "string"
      ? wrapped.output : value;
    let position = 0;
    for (const [index, raw] of outputText.split("\n").entries()) {
      const inBody = position >= headerLength;
      position += raw.length + 1;
      if (!inBody) continue;
      const line = raw.endsWith("\r") ? raw.slice(0, -1) : raw;
      const scope = outputText === value ? scopeLine.exec(line) : null;
      const pool = poolLine.exec(line)?.[1];
      const cleanup = cleanupLine.exec(line);
      const project = pool ?? (cleanup && cleanup[1] === "plow-runtime-" + cleanup[2].toLowerCase() ? cleanup[1] : "");
      const diagnostic = outputText === value && sshLine.test(line) ? "closed_by_remote_host" :
        pool ? "docker_address_pool_exhausted" : project ? "dashboard_fixture_cleanup_failed" : "";
      if (!scope && !diagnostic) continue;
      if (lines.length === maxMarkers) return;
      lines.push({ $: "ResultLine", block, line: index + 1, scope: scope?.[1] ?? "", head: scope?.[2] ?? "", diagnostic, project });
    }
  }
  if (lines.length) return { exit, lines: wireList(lines) };
}


type ResultWriter = (session: string, call: string, clock: string, offset: string, exit: string,
  lines: NonNullable<ReturnType<typeof decodeResult>>["lines"]) => string;

export type ResultPolicy = {
  codex_push_result: ResultWriter;
  codex_fixture_result: ResultWriter;
};

export function projectResults(policy: ResultPolicy, kind: unknown, output: unknown,
    source: [session: string, call: string, clock: string, offset: string], replay: boolean) {
  const projection = decodeResult(kind, output);
  if (!projection) return [];
  const args = [...source, projection.exit, projection.lines] as const;
  const fixture = policy.codex_fixture_result(...args);
  const push = replay ? "" : policy.codex_push_result(...args);
  return [push, fixture].filter(Boolean);
}
