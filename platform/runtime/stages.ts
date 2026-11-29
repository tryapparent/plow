import { execFile } from "node:child_process";
import { readFileSync } from "node:fs";
import { gzipSync, gunzipSync } from "node:zlib";

const threadTraceOutputLimit = 32 * 1024 * 1024;

function stage(program: string, args: string[], payload: unknown, env = process.env, maxBuffer = 16 * 1024 * 1024): Promise<unknown> {
  return new Promise((resolve, reject) => {
    let inputError: Error | undefined;
    const child = execFile(program, args, {
      env, encoding: "utf8", maxBuffer, timeout: 120_000,
    }, (error, output) => {
      if (error) {
        reject(Error(`Stage process failed (${error.signal ?? error.code ?? "unknown"})`));
        return;
      }
      if (inputError) {
        reject(inputError);
        return;
      }
      try { resolve(JSON.parse(output)); }
      catch { reject(Error("Stage returned an invalid JSON receipt")); }
    });
    child.stdin?.on("error", error => { inputError = error; });
    child.stdin?.end(JSON.stringify(payload));
  });
}

function runTransform(payload: unknown) {
  const binary = process.env.PLOW_TRANSFORM_BINARY;
  return binary
    ? stage(binary, [], payload)
    : stage(process.execPath, ["transform/cli/main.ts"], payload);
}

export function transform(cutoffMs: number, result: { evidence: unknown[]; partial: boolean },
    mode: "transform-v1" | "transform-overview-v1" = "transform-v1") {
  return runTransform({
    mode,
    cutoffMs,
    evidence: result.evidence,
    partial: result.partial,
  });
}

export async function transformThreadTraces(cutoffMs: number, windowStartMs: number, observedMs: number,
    result: { evidence: unknown[]; partial: boolean; t3Partial: boolean; ciPartial: boolean }) {
  const prepared = await stage(process.execPath, ["transform/cli/main.ts"], {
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
  return stage(process.execPath, ["load/postgres/publish.ts", operation], prepared, env);
}
