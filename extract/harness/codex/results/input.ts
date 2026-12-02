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
