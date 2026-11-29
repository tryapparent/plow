import { execFileSync, spawnSync } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { join } from "node:path";
import { after, before } from "node:test";
import { fileURLToPath } from "node:url";

const cli = fileURLToPath(new URL("./main.ts", import.meta.url));
const parent = process.env.PLOW_TEST_DIRECTORY;
const build = mkdtempSync(parent ? join(parent, "analysis-cli-") : "/tmp/apparent-dev-plow-analysis-cli-");

before(() => execFileSync(process.execPath, [cli, "--compile", build], { timeout: 120_000 }));
after(() => rmSync(build, { recursive: true, force: true }));

export function execute(input: unknown) {
  return spawnSync(process.execPath, [cli], {
    input: JSON.stringify(input),
    env: { ...process.env, PLOW_POLICY_MODULE: join(build, "run.mjs"), PLOW_ACTIVITY_MODULE: join(build, "activity.mjs") },
    encoding: "utf8",
    timeout: 30_000,
  });
}
