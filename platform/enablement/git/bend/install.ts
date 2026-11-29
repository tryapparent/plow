import { execFileSync } from "node:child_process";
import { installCompiler } from "../../bend/compiler.ts";

await installCompiler();
execFileSync("git", ["config", "--local", "extensions.worktreeConfig", "true"]);
execFileSync("git", ["config", "--worktree", "core.hooksPath", ".githooks"]);
