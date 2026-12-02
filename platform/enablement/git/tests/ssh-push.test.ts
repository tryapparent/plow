import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

test("guarded push passes default SSH keepalives and preserves hooks, leases and custom transport", () => {
  const job = process.env.PLOW_TEST_DIRECTORY;
  assert.ok(job, "Set PLOW_TEST_DIRECTORY to a private job directory");
  const root = mkdtempSync(join(job, "ssh-push-"));
  const repo = join(root, "repo");
  const remote = join(root, "remote");
  const bin = join(root, "bin");
  const sshLog = join(root, "ssh");
  const hookLog = join(root, "hook");
  const pushScript = fileURLToPath(new URL("../transport/push.sh", import.meta.url));
  const env = {
    ...process.env, PATH: `${bin}:${process.env.PATH}`, GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: "/dev/null",
    PLOW_TEST_BARE_REMOTE: remote, PLOW_TEST_SSH_LOG: sshLog, PLOW_TEST_HOOK_LOG: hookLog, PLOW_TEST_REJECT_PUSH: "0",
  };
  for (const key of ["GIT_SSH", "GIT_SSH_COMMAND", "GIT_SSH_VARIANT"] as const) delete env[key];
  const run = (command: string, args: string[], extra = {}) =>
    spawnSync(command, args, { cwd: repo, env: { ...env, ...extra }, encoding: "utf8", timeout: 10000 });
  const pass = (args: string[]) => {
    const result = run("git", args);
    assert.equal(result.status, 0, result.stderr);
    return result.stdout.trim();
  };
  const head = () => pass(["rev-parse", "HEAD"]);
  const remoteHead = () => pass(["--git-dir", remote, "rev-parse", "refs/heads/main"]);
  const push = (args: string[], extra = {}) => run("bash", [pushScript, ...args], extra);
  const transport = () => readFileSync(sshLog, "utf8");

  try {
    mkdirSync(repo);
    mkdirSync(bin);
    mkdirSync(join(repo, ".githooks"));
    writeFileSync(join(bin, "ssh"), [
      "#!/bin/sh", 'printf "%s\n" "$*" >> "$PLOW_TEST_SSH_LOG"',
      'for arg do [ "$arg" != -G ] || exit 0; done', 'exec git receive-pack "$PLOW_TEST_BARE_REMOTE"',
    ].join("\n") + "\n", { mode: 0o700 });
    writeFileSync(join(repo, ".githooks", "pre-push"), [
      "#!/bin/sh", 'cat >> "$PLOW_TEST_HOOK_LOG"', 'test "$PLOW_TEST_REJECT_PUSH" = 0',
    ].join("\n") + "\n", { mode: 0o700 });

    pass(["init", "--quiet", "--initial-branch=main"]);
    pass(["init", "--quiet", "--bare", remote]);
    pass(["config", "user.name", "Synthetic Test"]);
    pass(["config", "user.email", "synthetic@example.invalid"]);
    pass(["config", "commit.gpgsign", "false"]);
    pass(["config", "core.hooksPath", ".githooks"]);
    pass(["remote", "add", "origin", `ssh://fixture.invalid${remote}`]);
    pass(["commit", "--quiet", "--allow-empty", "-m", "baseline"]);
    const original = head();
    const initial = push(["origin", "HEAD:refs/heads/main"]);
    assert.equal(initial.status, 0, initial.stderr);
    assert.match(transport(), /-o ServerAliveInterval=30 -o ServerAliveCountMax=6/);
    assert.equal(remoteHead(), original);

    pass(["commit", "--quiet", "--allow-empty", "-m", "candidate"]);
    const refspec = "HEAD:refs/heads/main";
    const args = [`--force-with-lease=refs/heads/main:${original}`, "origin", refspec];
    const rejected = push(args, { PLOW_TEST_REJECT_PUSH: "1" });
    assert.notEqual(rejected.status, 0);
    assert.match(readFileSync(hookLog, "utf8"), new RegExp(`HEAD ${head()} refs/heads/main ${original}`));
    assert.equal(remoteHead(), original);
    assert.notEqual(push(["--force-with-lease=refs/heads/main:" + "f".repeat(40), "origin", refspec]).status, 0);
    assert.equal(remoteHead(), original);

    writeFileSync(sshLog, "");
    pass(["config", "core.sshCommand", "ssh --fixture-config"]);
    assert.equal(push(args).status, 0);
    assert.match(transport(), /--fixture-config/);
    assert.doesNotMatch(transport(), /ServerAlive/);
    assert.equal(remoteHead(), head());

    writeFileSync(sshLog, "");
    pass(["commit", "--quiet", "--allow-empty", "-m", "custom environment"]);
    assert.equal(push(["origin", refspec], { GIT_SSH_COMMAND: "ssh --fixture-environment" }).status, 0);
    assert.match(transport(), /--fixture-environment/);
    assert.doesNotMatch(transport(), /--fixture-config|ServerAlive/);
    assert.equal(remoteHead(), head());
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});
