import { execFile } from "node:child_process";
import { readFileSync } from "node:fs";
import { gzipSync, gunzipSync } from "node:zlib";

const threadTraceOutputLimit = 32 * 1024 * 1024;

function stage(args: string[], payload: unknown, env = process.env, maxBuffer = 16 * 1024 * 1024): Promise<unknown> {
  return new Promise((resolve, reject) => {
    const child = execFile(process.execPath, args, {
      env, encoding: "utf8", maxBuffer, timeout: 120_000,
    }, (error, output) => {
      if (error) {
        reject(Error(`Stage process failed (${error.signal ?? error.code ?? "unknown"})`));
        return;
      }
      try { resolve(JSON.parse(output)); }
      catch { reject(Error("Stage returned an invalid JSON receipt")); }
    });
    child.stdin?.on("error", reject);
    child.stdin?.end(JSON.stringify(payload));
  });
}

export function transform(cutoffMs: number, result: { evidence: unknown[]; partial: boolean },
    mode: "transform-v1" | "transform-overview-v1" = "transform-v1") {
  return stage(["transform/cli/main.ts"], {
    mode,
    cutoffMs,
    evidence: result.evidence,
    partial: result.partial,
  });
}

export async function transformThreadTraces(cutoffMs: number, windowStartMs: number, observedMs: number,
    result: { evidence: unknown[]; partial: boolean; t3Partial: boolean; ciPartial: boolean }) {
  const prepared = await stage(["transform/cli/main.ts"], {
    mode: "transform-thread-traces", cutoffMs, windowStartMs, observedMs, ...result,
  }, process.env, threadTraceOutputLimit);
  return gzipSync(JSON.stringify(prepared)).toString("base64");
}

export function publishThreadTraces(compressed: string) {
  const prepared = gunzipSync(Buffer.from(compressed, "base64"), { maxOutputLength: threadTraceOutputLimit });
  return publish("publish-thread-traces", JSON.parse(prepared.toString("utf8")));
}

export function publish(operation: "upsert" | "publish" | "publish-overview" | "publish-thread-traces", prepared: unknown) {
  const passwordFile = process.env.PLOW_ETL_WRITER_PASSWORD_FILE;
  const env = passwordFile
    ? { ...process.env, PGPASSWORD: readFileSync(passwordFile, "utf8").trimEnd() }
    : process.env;
  return stage(["load/postgres/publish.ts", operation], prepared, env);
}
