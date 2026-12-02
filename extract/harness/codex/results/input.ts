import { wireList } from "../../../readers/spool.ts";

type ResultLine = {
  $: "ResultLine";
  block: number;
  line: number;
  scope: string;
  head: string;
  diagnostic: string;
};

const header = /^Chunk ID: [a-f0-9]{1,32}\r?\nWall time: \d+(?:\.\d+)? seconds\r?\nProcess exited with code (\d{1,3})\r?\n(?:Original token count: \d+\r?\n)?(?:Final output|Output):\r?\n/;
const scriptHeader = /^Script (?:completed|running)\r?\nWall time \d+(?:\.\d+)? seconds\r?\nOutput:\r?\n$/;
const scopeLine = /^pre-push: verifying ([a-z]{1,16}) at ([a-f0-9]{40})$/;
const sshLine = /^Connection to github\.com(?: port \d{1,5})? closed by remote host\.$/;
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
  const waitResult = cell ? "cell|" + cell : process || legacyProcess ? "process|" + (process || legacyProcess) : "";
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
    let position = 0;
    for (const [index, raw] of value.split("\n").entries()) {
      const inBody = position >= headerLength;
      position += raw.length + 1;
      if (!inBody) continue;
      const line = raw.endsWith("\r") ? raw.slice(0, -1) : raw;
      const scope = scopeLine.exec(line);
      const diagnostic = sshLine.test(line) ? "closed_by_remote_host" : "";
      if (!scope && !diagnostic) continue;
      if (lines.length === maxMarkers) return;
      lines.push({ $: "ResultLine", block, line: index + 1, scope: scope?.[1] ?? "", head: scope?.[2] ?? "", diagnostic });
    }
  }
  if (lines.length) return { exit, lines: wireList(lines) };
}
