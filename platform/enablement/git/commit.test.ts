import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

test("real Git commits check the staged tree with the installed compiler", () => {
  const job = process.env.PLOW_TEST_DIRECTORY;
  assert.ok(job, "Set PLOW_TEST_DIRECTORY to a private job directory");
  const cwd = mkdtempSync(join(job, "hook-test-"));
  const env = { ...process.env };
  delete env.PLOW_BEND_BUNDLE;
  const git = (...args: string[]) => spawnSync("git", args, { cwd, env, encoding: "utf8" });
  const pass = (...args: string[]) => {
    const result = git(...args);
    assert.equal(result.status, 0, result.stderr);
    return result;
  };
  const reject = (message: RegExp) => {
    const result = git("commit", "-qm", "should reject");
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, message);
  };
  const write = (name: string, content: string) => writeFileSync(join(cwd, name), content);
  const install = () => {
    const result = spawnSync(process.execPath, ["platform/enablement/git/bend/install.ts"], { cwd, encoding: "utf8" });
    assert.equal(result.status, 0, result.stderr);
  };
  try {
    pass("init", "-q");
    pass("config", "user.name", "Synthetic Test");
    pass("config", "user.email", "synthetic@example.invalid");
    pass("config", "commit.gpgsign", "false");
    for (const entry of ["node_modules", ".githooks", "platform"]) {
      symlinkSync(fileURLToPath(new URL("../../../" + entry, import.meta.url)), join(cwd, entry));
    }
    pass("config", "core.hooksPath", ".githooks");
    write("a.ts", "// Comment on an unborn branch\nconst value = 1;\n");
    pass("add", "a.ts");
    reject(/Cannot read pinned Bend2 compiler file/);
    install();
    const store = join(cwd, ".git", "plow-bend");
    const [bundle] = readdirSync(store, { withFileTypes: true }).filter((entry) => entry.isDirectory());
    writeFileSync(join(store, bundle.name, "main.ts"), "damaged compiler fixture");
    reject(/Bend2 integrity check failed for main.ts/);
    install();
    assert.match(pass("commit", "-qm", "commented source").stderr, /Bend2 warning: "a.ts"/);
    mkdirSync(join(cwd, "first"));
    mkdirSync(join(cwd, "second"));
    write("first/one.bend", "def one() -> U32: 1\n");
    write("second/two.bend", "def two() -> U32: 2\n");
    pass("add", "first", "second");
    reject(/one top-level directory.*"first", "second"/);
    pass("restore", "--staged", "second");
    pass("commit", "-qm", "one top-level directory");
    pass("mv", "first/one.bend", "second/one.bend");
    reject(/one top-level directory.*"first", "second"/);
    pass("restore", "--staged", "first", "second");
    pass("restore", "first/one.bend");
    write("policy.ts", "const value = 1;\n");
    pass("add", "policy.ts");
    assert.match(pass("commit", "-qm", "Host file warns and commits").stderr, /Bend2 warning: "policy.ts"/);
    write("grün.ts", "const value = 1;\n");
    pass("add", "grün.ts");
    assert.match(pass("commit", "-qm", "Unicode path warns and commits").stderr, /Bend2 warning: "grün.ts"/);
    write("policy.bend", "def value() -> U32: 1\n");
    pass("add", "policy.bend");
    pass("commit", "-qm", "Bend2 feature");

    const source = (words: number) => `def example() -> String:\n  "${" a".repeat(words)}"\n`;
    write("limit.bend", source(3992));
    pass("add", "limit.bend");
    write("limit.bend", source(3991));
    reject(/source token check: "limit\.bend" has 4001 source tokens \(allowance 4000\)/);
    pass("add", "limit.bend");
    pass("commit", "-qm", "exactly 4000 tokens in the index");

    write("legacy.bend", source(4100));
    pass("add", "legacy.bend");
    pass("-c", "core.hooksPath=/dev/null", "commit", "-qm", "synthetic oversized baseline");
    write("legacy.bend", source(4101));
    pass("add", "legacy.bend");
    reject(/source token check: "legacy\.bend" has 4110 source tokens \(allowance 4109\)/);
    write("legacy.bend", source(4099));
    pass("add", "legacy.bend");
    pass("commit", "-qm", "shrink an oversized file");
    pass("mv", "legacy.bend", "moved.bend");
    pass("commit", "-qm", "exact rename carries the allowance");
    write("copy.bend", source(4099));
    pass("add", "copy.bend");
    reject(/source token check: "copy\.bend".*allowance 4000/);
  } finally {
    rmSync(cwd, { recursive: true, force: true });
  }
});
