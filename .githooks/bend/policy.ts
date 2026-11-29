import { mkdtempSync, rmSync } from "node:fs";
import { resolve } from "node:path";
import { buildPolicies, installedCompiler, loadPolicy } from "../../platform/enablement/bend/compiler.ts";

export function hookCompilerDirectory() {
  const configured = process.env.PLOW_BEND_BUNDLE;
  return configured ? resolve(configured) : installedCompiler();
}

export async function withHookPolicy<T>(source: URL, action: (policy: T) => void | Promise<void>) {
  const scratch = mkdtempSync("/tmp/apparent-dev-plow-hook-");
  try {
    const [output] = await buildPolicies(scratch, [[source, "hook.mjs"]], hookCompilerDirectory());
    await action(await loadPolicy<T>(output));
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}
