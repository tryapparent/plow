import { createHmac, randomBytes } from "node:crypto";
import { closeSync, constants, fstatSync, linkSync, mkdirSync, openSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const size = 32;
export type CommandMatch = (command?: string) => string;

function readKey(path: string) {
  const fd = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  try {
    const stat = fstatSync(fd);
    if (!stat.isFile() || stat.size !== size || (stat.mode & 0o077) !== 0 || stat.uid !== process.getuid?.()) {
      return;
    }
    return readFileSync(fd);
  } finally {
    closeSync(fd);
  }
}

function loadKey(directory: string) {
  const path = join(directory, "command-match-v1.key");
  try {
    return readKey(path);
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") return;
  }
  const temporary = join(directory, "command-match-" + randomBytes(16).toString("hex") + ".tmp");
  try {
    mkdirSync(directory, { recursive: true, mode: 0o700 });
    writeFileSync(temporary, randomBytes(size), { flag: "wx", mode: 0o600, flush: true });
    try {
      linkSync(temporary, path);
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error;
    }
    return readKey(path);
  } catch {
    return;
  } finally {
    try { rmSync(temporary, { force: true }); } catch {}
  }
}

export function commandMatcher(state: string): CommandMatch {
  const directory = process.env.PLOW_COMMAND_MATCH_STATE ?? state;
  const key = loadKey(directory);
  return command => key && command && command.length <= 16_384 && !command.includes("\0")
    ? createHmac("sha256", key).update("plow-command-match-v1\0").update(command).digest("hex")
    : "";
}
