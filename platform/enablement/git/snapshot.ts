import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { hookCompilerDirectory, withHookPolicy } from "./bend/policy.ts";
import { checkRepository, repositoryPolicyFile, rulesFile, type HookRules, type RepositoryPolicy } from "./check-bend-paths.ts";
import { git, gitFields, gitText } from "./tree.ts";

import { verificationPlan } from "./plan.ts";

const snapshotBatchBytes = 8 * 1024 * 1024;
type SnapshotFile = { file: string; blob: string; size: number; permissions: number };

function batchHeader(entry: SnapshotFile) {
  return `${entry.blob} blob ${entry.size}\n`;
}

function writeSnapshotBatch(entries: SnapshotFile[]) {
  if (!entries.length) return;
  const contents = execFileSync("git", ["cat-file", "--batch"], {
    input: entries.map(entry => `${entry.blob}\n`).join(""),
    maxBuffer: snapshotBatchBytes, stdio: ["pipe", "pipe", "pipe"],
  });
  let offset = 0;
  for (const entry of entries) {
    const header = batchHeader(entry);
    const start = offset + header.length;
    const end = start + entry.size;
    if (contents.toString("ascii", offset, start) !== header || contents[end] !== 10) {
      throw Error(`Invalid Git blob response for ${JSON.stringify(entry.file)}`);
    }
    writeFileSync(entry.file, contents.subarray(start, end), { flag: "wx", mode: entry.permissions });
    offset = end + 1;
  }
  if (offset !== contents.length) throw Error("Unexpected data after snapshot blob responses");
}

function snapshot(rules: HookRules, commit: string, destination: string) {
  if (!rules.valid_object_id(commit)) throw Error("Expected a Git commit ID and snapshot destination");
  let batch: SnapshotFile[] = [];
  let batchBytes = 0;
  for (const entry of gitFields("ls-tree", "-rlz", "--full-tree", commit)) {
    const separator = entry.indexOf("\t");
    const [mode, type, blob, rawSize] = entry.slice(0, separator).split(/ +/);
    const path = entry.slice(separator + 1);
    const permissions = rules.snapshot_mode(mode, type, path);
    const size = Number(rawSize);
    if (!permissions || !Number.isSafeInteger(size) || size < 0) {
      throw Error(`Cannot build a verification snapshot for ${JSON.stringify(path)}`);
    }
    const file = resolve(destination, path);
    mkdirSync(dirname(file), { recursive: true });
    const item = { file, blob, size, permissions };
    const bytes = batchHeader(item).length + size + 1;
    if (batchBytes + bytes > snapshotBatchBytes) {
      writeSnapshotBatch(batch);
      batch = [];
      batchBytes = 0;
    }
    if (bytes > snapshotBatchBytes) {
      writeFileSync(file, git("cat-file", "blob", blob), { flag: "wx", mode: permissions });
    } else {
      batch.push(item);
      batchBytes += bytes;
    }
  }
  writeSnapshotBatch(batch);
}

function optionalGit(...args: string[]) {
  try {
    return gitText(...args);
  } catch {
    return "";
  }
}

function verifySnapshot(rules: HookRules, head: string, scopes: string[], bundle: string) {
  const scratch = mkdtempSync("/tmp/apparent-dev-plow-push-");
  try {
    const source = join(scratch, "source");
    mkdirSync(source);
    snapshot(rules, head, source);
    const env = { ...process.env, PLOW_TEST_DIRECTORY: scratch, PLOW_BEND_BUNDLE: bundle };
    for (const name of gitText("rev-parse", "--local-env-vars").split("\n")) delete env[name];
    delete env.NODE_TEST_CONTEXT;
    const options = { cwd: source, env, stdio: "inherit" as const };
    if (scopes.some(scope => ["hooks", "extract", "transform", "platform"].includes(scope))) {
      execFileSync("npm", ["ci", "--offline", "--ignore-scripts", "--no-audit", "--no-fund"], options);
    }
    for (const scope of scopes) {
      console.error(`pre-push: verifying ${scope} at ${head}`);
      if (scope === "hooks") {
        execFileSync("npm", ["run", "test:hooks"], options);
      } else {
        const entry = `${scope}/enablement/verify.sh`;
        if (scope === "public") {
          const gitDir = gitText("rev-parse", "--absolute-git-dir");
          execFileSync("bash", [entry, "--push", head], { ...options, env: { ...env, GIT_DIR: gitDir } });
        } else {
          execFileSync("bash", [entry, "--push"], options);
        }
      }
    }
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

async function push(rules: RepositoryPolicy, remote: string) {
  const main = optionalGit("rev-parse", "--verify", "--quiet", `refs/remotes/${remote}/main^{commit}`);
  const bundle = hookCompilerDirectory();
  for (const line of readFileSync(0, "utf8").split("\n").filter(Boolean)) {
    const [, localOid, remoteRef, remoteOid] = line.split(" ");
    const route = rules.push_base(localOid, remoteRef, remoteOid);
    if (route === "skip") continue;
    const head = gitText("rev-parse", "--verify", `${localOid}^{commit}`);
    const target = route === "main" ? main : route === "remote" ? remoteOid : "";
    const base = target && optionalGit("merge-base", head, target);
    if (!base) throw Error("Cannot identify the integration base. Fetch the remote main branch and retry.");
    if (!await checkRepository(rules, [base, head])) {
      process.exitCode = 1;
      return;
    }
    const scopes = verificationPlan(rules, base, head);
    if (scopes.length) verifySnapshot(rules, head, scopes, bundle);
  }
}

const [mode, argument, head] = process.argv.slice(2);
try {
  if (mode === "--push" && argument) {
    await withHookPolicy<RepositoryPolicy>(repositoryPolicyFile, (rules) => push(rules, argument));
  } else {
    await withHookPolicy<HookRules>(rulesFile, (rules) => {
      if (mode === "--plan" && argument && head) console.log(JSON.stringify(verificationPlan(rules, argument, head)));
      else if (mode && argument) snapshot(rules, mode, argument);
      else throw Error("Expected a Git commit ID and snapshot destination");
    });
  }
} catch (error) {
  const { status, message } = error as Error & { status?: number };
  if (typeof status !== "number") console.error(`pre-push: ${message}`);
  process.exitCode = status ?? 1;
}
