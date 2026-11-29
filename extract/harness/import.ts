import { createHash } from "node:crypto";
import { isAbsolute, join } from "node:path";
import { publish, scopeArg } from "../readers/spool.ts";
import { decodeAntigravity } from "./antigravity/decode.ts";
import { decodeClaude } from "./claude-code/decode.ts";
import { piSession } from "./pi/decode.ts";
import { object } from "./wire.ts";

const sources = {
  "claude-code": { directory: "claude-code", decoder: () => decodeClaude },
  pi: { directory: "pi", decoder: piSession },
  antigravity: { directory: "antigravity", decoder: () => decodeAntigravity },
};

const maxLineBytes = 2 * 1024 * 1024;

async function* lines(input: NodeJS.ReadableStream) {
  let fragments: Buffer[] = [];
  let length = 0;
  for await (const chunk of input as AsyncIterable<Buffer>) {
    let start = 0;
    while (start < chunk.length) {
      const newline = chunk.indexOf(10, start);
      const end = newline === -1 ? chunk.length : newline;
      length += end - start;
      if (length <= maxLineBytes) fragments.push(chunk.subarray(start, end));
      if (newline !== -1) {
        yield length <= maxLineBytes ? Buffer.concat(fragments).toString("utf8") : null;
        fragments = [];
        length = 0;
      }
      start = end + 1;
    }
  }
  if (length) yield null;
}

function parse(line: string | null) {
  if (line === null) return undefined;
  try { return object(JSON.parse(line)); }
  catch { return undefined; }
}

async function run() {
  const [name, spool, ...rest] = process.argv.slice(2);
  const source = Object.hasOwn(sources, name) ? sources[name as keyof typeof sources] : undefined;
  if (!source || !spool || !isAbsolute(spool) || rest.length) {
    throw Error("Usage: PLOW_CAPTURE_SCOPE=ALIAS node extract/harness/import.ts claude-code|antigravity|pi ABSOLUTE_SPOOL < events.jsonl");
  }
  const sourceScope = scopeArg(process.env.PLOW_CAPTURE_SCOPE);
  const decode = source.decoder();
  let rows = 0;
  let invalid = 0;
  for await (const line of lines(process.stdin)) {
    if (line?.trim() === "") continue;
    const input = parse(line);
    if (!input) {
      invalid++;
      continue;
    }
    const decoded = decode(input);
    if (!decoded) {
      invalid++;
      continue;
    }
    const records = decoded.map(record => {
      const scoped = { ...record, sourceScope };
      const eventId = createHash("sha256").update(JSON.stringify(scoped)).digest("hex");
      return JSON.stringify({ ...scoped, eventId });
    });
    publish(join(spool, source.directory), sourceScope, records, 128);
    rows += records.length;
  }
  process.stderr.write(JSON.stringify({ rows, invalid, partial: invalid > 0 }) + "\n");
  if (invalid) process.exitCode = 2;
}

if (import.meta.main) {
  try { await run(); }
  catch {
    process.stderr.write("Harness import failed. Check the source, scope alias, and private spool.\n");
    process.exitCode = 1;
  }
}
