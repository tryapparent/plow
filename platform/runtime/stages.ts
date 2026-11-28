import { execFile } from "node:child_process";
import { readFileSync } from "node:fs";

type Prepared = {
  version: 1;
  cutoffMs: number;
  executions: unknown[];
  rankings: unknown[];
  coverage: unknown;
};

function stage<T>(args: string[], payload: unknown, env = process.env): Promise<T> {
  return new Promise((resolve, reject) => {
    const child = execFile(process.execPath, args, {
      env, encoding: "utf8", maxBuffer: 16 * 1024 * 1024, timeout: 120_000,
    }, (error, output) => {
      if (error) {
        reject(Error(`Stage process failed (${error.signal ?? error.code ?? "unknown"})`));
        return;
      }
      try { resolve(JSON.parse(output) as T); }
      catch { reject(Error("Stage returned an invalid JSON receipt")); }
    });
    child.stdin?.on("error", reject);
    child.stdin?.end(JSON.stringify(payload));
  });
}

export function transform(cutoffMs: number, result: { evidence: unknown[]; partial: boolean }) {
  return stage<Prepared>(["analyze/policy/main.ts"], {
    mode: "transform-v1",
    cutoffMs,
    evidence: result.evidence,
    partial: result.partial,
  });
}

export function publish(operation: "upsert" | "publish", prepared: Prepared) {
  const passwordFile = process.env.PLOW_ETL_WRITER_PASSWORD_FILE;
  const env = passwordFile
    ? { ...process.env, PGPASSWORD: readFileSync(passwordFile, "utf8").trimEnd() }
    : process.env;
  return stage(["load/postgres/publish.ts", operation], prepared, env);
}
