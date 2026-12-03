import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

test("pre-push routes the outgoing commit and blocks failed verification", () => {
  const job = process.env.PLOW_TEST_DIRECTORY;
  assert.ok(job, "Set PLOW_TEST_DIRECTORY to a private job directory");
  const root = mkdtempSync(join(job, "push-test-"));
  const cwd = join(root, "repo");
  const remote = join(root, "remote.git");
  mkdirSync(cwd);
  const env = { ...process.env };
  delete env.PLOW_BEND_BUNDLE;
  const git = (...args: string[]) => spawnSync("git", args, { cwd, env, encoding: "utf8" });
  const pass = (...args: string[]) => {
    const result = git(...args);
    assert.equal(result.status, 0, result.stderr);
    return result;
  };
  const write = (path: string, text: string) => writeFileSync(join(cwd, path), text);
  const commit = (path: string) => {
    pass("add", path);
    pass("commit", "--quiet", "-m", "synthetic change");
  };

  try {
    pass("init", "--quiet", "--initial-branch=main");
    pass("init", "--quiet", "--bare", remote);
    pass("config", "user.name", "Synthetic Test");
    pass("config", "user.email", "synthetic@example.invalid");
    pass("config", "commit.gpgsign", "false");
    pass("remote", "add", "origin", remote);
    mkdirSync(join(cwd, ".githooks"));
    mkdirSync(join(cwd, "node_modules"), { recursive: true });
    symlinkSync(fileURLToPath(new URL("../../../node_modules/js-tiktoken", import.meta.url)), join(cwd, "node_modules/js-tiktoken"));
    mkdirSync(join(cwd, "extract/readers/source"), { recursive: true });
    mkdirSync(join(cwd, "extract/enablement"), { recursive: true });
    mkdirSync(join(cwd, "load/postgres/migrations"), { recursive: true });
    mkdirSync(join(cwd, "platform/enablement"), { recursive: true });
    mkdirSync(join(cwd, "transform/runtime"), { recursive: true });
    mkdirSync(join(cwd, "verify"));
    write("verify/README.md", "Synthetic verification owner\n");
    mkdirSync(join(cwd, "platform/enablement/bend"));
    const compiler = "platform/enablement/bend/compiler.ts";
    copyFileSync(new URL("../../../" + compiler, import.meta.url), join(cwd, compiler));
    const tooling = "platform/enablement/git";
    for (const directory of ["bend", "policy", "verification"]) mkdirSync(join(cwd, tooling, directory), { recursive: true });
    for (const file of ["bend/install.ts", "bend/policy.ts", "check-directory-width.ts", "check.sh",
      "verification/verify.ts", "verification/check-boundaries.ts", "verification/verification.bend",
      "snapshot.ts", "plan.ts", "tree.ts", "check-bend-paths.ts", "policy/paths.bend", "policy/rules.bend", "policy/width.bend"]) {
      copyFileSync(new URL(file, import.meta.url), join(cwd, tooling, file));
    }
    copyFileSync(new URL("../../../.githooks/pre-push", import.meta.url), join(cwd, ".githooks/pre-push"));
    write("transform/run.test.ts", 'console.log("synthetic transform suite")\n');
    write("extract/enablement/verify.sh", 'set -e\n[ "$1" = --push ]\nnpm run verify -- extract\n');
    write("load/postgres/migrations/001.sql", "SELECT 1;\n");
    write("platform/enablement/verify.sh", "exit 0\n");
    write("transform/legacy.bend", 'def synthetic_legacy() -> Nat: 0n\n');
    write("transform/runtime/rank.bend", 'def synthetic_rank() -> Nat: 0n\n');
    mkdirSync(join(cwd, "public/assets"), { recursive: true });
    write("public/assets/synthetic.svg", "<svg/>\n");
    for (const stream of ["extract", "transform", "load", "dashboard", "platform", "public"]) {
      const path = `${stream}/enablement/verification.json`;
      const { inputs } = JSON.parse(readFileSync(new URL("../../../" + path, import.meta.url), "utf8"));
      if (stream === "dashboard") inputs.push("public/assets/synthetic.svg");
      mkdirSync(join(cwd, dirname(path)), { recursive: true });
      write(path, JSON.stringify({ inputs }));
    }
    write("dashboard/enablement/verify.sh", 'set -e\n[ "$1" = --push ]\n');
    write(".gitattributes", "extract/readers/source/attempt.test.ts export-ignore\n");
    write("README.md", "Baseline\n");
    for (const file of ["package-lock.json"]) {
      copyFileSync(new URL("../../../" + file, import.meta.url), join(cwd, file));
    }
    const packageJson = JSON.parse(readFileSync(new URL("../../../package.json", import.meta.url), "utf8"));
    write("package.json", JSON.stringify(packageJson));
    write("extract/readers/source/attempt.test.ts", 'console.log("committed collector test")\n');
    writeFileSync(join(cwd, "extract/readers/fixture.bin"), Buffer.from([255, 0, 10, 128, 10]), { mode: 0o755 });
    write("extract/readers/fixture.test.ts", `
import assert from "node:assert/strict";
import { readFileSync, statSync } from "node:fs";
const fixture = new URL("./fixture.bin", import.meta.url);
assert.deepEqual(readFileSync(fixture), Buffer.from([255, 0, 10, 128, 10]));
assert.ok(statSync(fixture).mode & 0o111);
`);
    pass("add", "README.md", "package.json", "package-lock.json", "extract", "load", "platform", "transform", "dashboard", "public", "verify", ".githooks", ".gitattributes");
    pass("commit", "--quiet", "-m", "baseline");
    pass("push", "--quiet", "origin", "main");
    const install = spawnSync(process.execPath, [`${tooling}/bend/install.ts`], { cwd, encoding: "utf8" });
    assert.equal(install.status, 0, install.stderr);
    pass("switch", "--quiet", "-c", "feature");
    const plan = (base: string, head: string) => {
      const result = spawnSync(process.execPath, [`${tooling}/snapshot.ts`, "--plan", base, head], { cwd, env, encoding: "utf8" });
      assert.equal(result.status, 0, result.stderr);
      return JSON.parse(result.stdout);
    };

    write("README.md", "Documentation change\n");
    commit("README.md");
    const docs = pass("rev-parse", "HEAD").stdout.trim();
    const main = pass("rev-parse", "origin/main").stdout.trim();
    assert.deepEqual(plan(main, docs), []);
    assert.doesNotMatch(pass("push", "origin", "feature").stderr, /pre-push: verifying/);

    write("public/assets/synthetic.svg", "<svg></svg>\n");
    pass("add", "public/assets/synthetic.svg");
    const asset = pass("write-tree").stdout.trim();
    write("dashboard/enablement/verification.json", '{"inputs":[]}');
    assert.deepEqual(plan(docs, asset), ["dashboard", "public"]);
    pass("add", "dashboard/enablement/verification.json");
    assert.deepEqual(plan(docs, pass("write-tree").stdout.trim()), ["dashboard", "public"]);
    pass("restore", "--staged", "--worktree", "public/assets/synthetic.svg", "dashboard/enablement/verification.json");
    write("transform/legacy.bend", 'def synthetic_legacy() -> Nat: 1n\n');
    pass("add", "transform/legacy.bend");
    assert.deepEqual(plan(docs, pass("write-tree").stdout.trim()), ["transform", "dashboard", "platform"]);
    pass("restore", "--staged", "--worktree", "transform/legacy.bend");


    pass("rm", "load/postgres/migrations/001.sql");
    const deletion = pass("write-tree").stdout.trim();
    assert.deepEqual(plan(docs, deletion), ["load", "dashboard", "platform"]);
    pass("restore", "--staged", "--worktree", "load/postgres/migrations/001.sql");

    write("transform/runtime/rank.bend", 'def synthetic_rank() -> Nat: 1n\n');
    pass("add", "transform/runtime/rank.bend");
    assert.deepEqual(plan(docs, pass("write-tree").stdout.trim()), ["transform", "dashboard", "platform"]);
    pass("restore", "--staged", "--worktree", "transform/runtime/rank.bend");

    write(compiler, readFileSync(join(cwd, compiler), "utf8") + "\n");
    pass("add", compiler);
    assert.deepEqual(plan(docs, pass("write-tree").stdout.trim()), ["hooks", "extract", "transform", "dashboard", "platform"]);
    pass("restore", "--staged", "--worktree", compiler);

    for (const [path, expected] of [
      ["extract/alloy/config.txt", ["extract", "dashboard", "platform"]],
      ["load/enablement/deploy/postgres.compose.yaml", ["load", "platform"]],
      ["platform/legacy/loki.yaml", ["extract", "dashboard", "platform"]],
      ["platform/legacy/tempo.yaml", ["platform"]],
      ["dashboard/dashboards/plow-health.json", ["dashboard", "platform"]],
      ["dashboard/enablement/overview-proof.sh", ["dashboard"]],
      ["transform/thread-trace.bend", ["transform", "dashboard", "platform"]],
      ["public/assets/plow-cream.png", ["dashboard", "platform", "public"]],
    ] as const) {
      mkdirSync(dirname(join(cwd, path)), { recursive: true });
      write(path, "");
      pass("add", path);
      assert.deepEqual(plan(docs, pass("write-tree").stdout.trim()), expected, path);
      pass("rm", "--force", path);
    }

    write("extract/readers/source/attempt.test.ts", '// Comment in the outgoing commit\nconsole.log("pushed snapshot test")\n');
    commit("extract/readers/source/attempt.test.ts");
    write("extract/readers/source/attempt.test.ts", 'import "../../../transform/run.test.ts";\nprocess.exit(1)\n');
    const success = pass("push", "origin", "feature");
    assert.match(success.stderr, /Bend2 warning: "extract\/readers\/source\/attempt.test.ts"/);
    assert.match(success.stderr, /pre-push: verifying extract at /);
    assert.match(success.stderr, /pre-push: verifying dashboard at /);
    assert.match(success.stdout, /pushed snapshot test/);
    assert.doesNotMatch(success.stdout, /synthetic transform suite/);
    assert.doesNotMatch(success.stderr, /pre-push: verifying (hooks|transform|platform) at /);

    commit("extract/readers/source/attempt.test.ts");
    const boundary = git("push", "origin", "feature");
    assert.equal(boundary.status, 1);
    assert.match(boundary.stderr, /extract\/readers\/source\/attempt\.test\.ts:1 cannot import/);

    write("extract/readers/source/attempt.test.ts", "process.exit(1)\n");
    commit("extract/readers/source/attempt.test.ts");
    const failure = git("push", "origin", "feature");
    assert.equal(failure.status, 1);
    assert.match(failure.stderr, /pre-push: verifying extract at /);
    assert.match(failure.stdout, /not ok/);
    write("oversized.bend", `def example() -> String:\n  "${" a".repeat(4100)}"\n`);
    commit("oversized.bend");
    write("oversized.bend", "def example() -> String: \"small\"\n");
    const budget = git("push", "origin", "feature");
    assert.equal(budget.status, 1);
    assert.match(budget.stderr, /source token check: "oversized\.bend" has 4109 source tokens \(allowance 4000\)/);
    assert.doesNotMatch(budget.stderr, /pre-push: verifying/);
    pass("rm", "-f", "oversized.bend");
    pass("commit", "-qm", "remove oversized source");
    mkdirSync(join(cwd, "overwide"));
    for (let index = 0; index < 11; index++) write(`overwide/file-${index}.md`, "Synthetic\n");
    commit("overwide");
    const width = git("push", "origin", "feature");
    assert.equal(width.status, 1);
    assert.match(width.stderr, /directory-width check: "overwide" has 11 files/);
    assert.doesNotMatch(width.stderr, /pre-push: verifying/);
    pass("push", "origin", "--delete", "feature");
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});
