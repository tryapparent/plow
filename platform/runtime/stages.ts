import { execFile } from "node:child_process";
import { readFileSync } from "node:fs";

function stage(args: string[], payload: unknown, env = process.env): Promise<unknown> {
  return new Promise((resolve, reject) => {
    const child = execFile(process.execPath, args, {
      env, encoding: "utf8", maxBuffer: 16 * 1024 * 1024, timeout: 120_000,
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

export function transformThreadTraces(cutoffMs: number, windowStartMs: number, observedMs: number,
    result: { evidence: unknown[]; partial: boolean; t3Partial: boolean; ciPartial: boolean }) {
  return stage(["transform/cli/main.ts"], { mode: "transform-thread-traces", cutoffMs, windowStartMs, observedMs, ...result });
}

export function publish(operation: "upsert" | "publish" | "publish-overview" | "publish-thread-traces", prepared: unknown) {
  const passwordFile = process.env.PLOW_ETL_WRITER_PASSWORD_FILE;
  const env = passwordFile
    ? { ...process.env, PGPASSWORD: readFileSync(passwordFile, "utf8").trimEnd() }
    : process.env;
  return stage(["load/postgres/publish.ts", operation], prepared, env);
}
