import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const writer = fileURLToPath(new URL("./publish.ts", import.meta.url));
const env = (PGUSER: string, passwordFile: string) => ({
  ...process.env, PGUSER, PGPASSWORD: readFileSync(passwordFile, "utf8").trimEnd(),
});
export const reader = env("plow_dashboard", process.env.PLOW_PG_READER_FILE!);
const ingest = env("plow_ingest", process.env.PLOW_PG_WRITER_FILE!);
export const read = (sql: string) => execFileSync("psql", ["-X", "-qAtw", "-v", "ON_ERROR_STOP=1", "-c", sql], {
  env: reader, encoding: "utf8",
}).trim();
export const publish = (batch: unknown, identity = ingest, command = "publish-spend") => spawnSync(process.execPath, [writer, command], {
  input: JSON.stringify(batch), encoding: "utf8", env: identity,
});
export const receipt = (batch: unknown, command?: string) => {
  const result = publish(batch, ingest, command);
  assert.equal(result.status, 0, result.stderr);
  return JSON.parse(result.stdout);
};
