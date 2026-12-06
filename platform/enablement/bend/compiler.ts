import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, statSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const revision = "9c586f094f4fc88bef440dc8b4d77a2f92c257cc";
const sources = {
  "main.ts": "a9caec19d6d42a3c6314766170db05fd47bbbc5fcc71207c9aadbbaad51d83ec",
  "bend.ts": "24e424ae6a540bd8930a26b8e87a270d2be7c16835a3dbf85adc43348b0ce6e6",
  "comp.ts": "d5e46919252986ff1469c2c8e462bb1c8bb6daa339f0d76e38b9d7efa105ed00",
  "safe.ts": "8f5d72dd6fe5adb612e5276d15d7648a98d113d8df343b675721399d23a2b36c",
  "effs/print.c": "58657b7351daee89121e1df2856f102743c9db7640257e50c6009a0f1080b00e",
  "base.bend": "9a457145eacff52a36340cf86400b64b94b6eccc124c8ef3cf48bba4eab29af0",
};

const packages = {
  "0x597f8af3f77d8983aacfa076df42d235/LICENSE": "309f5aae946e4db157750e002fb179a74ed0fe27fce09a7be68a6977b14f205f",
  "0x597f8af3f77d8983aacfa076df42d235/main.bend": "0ea32ddbd3b69a13f672855f2632bc4286586ba2dcf9abfe5669be0deb37f54f",
  "0x597f8af3f77d8983aacfa076df42d235/src/fixed.bend": "39ebdf10aad8572eab5a6d8a14e6973dfc13000620fc2081e1d9b027e6003948",
  "0x597f8af3f77d8983aacfa076df42d235/src/lazy.bend": "5e0ec859ceea76521a7a04c78edfe47dafe9b036166602af7f085079f6f7d7e5",
  "0x597f8af3f77d8983aacfa076df42d235/src/lex.bend": "6f1a48b79d03bcbc15d6e124a65289bfeaf0a5f26fcbda263d8ecfb2dc4a57d9",
  "0x597f8af3f77d8983aacfa076df42d235/src/parse.bend": "03be50cae0939f1695c3219ef007774e62f4b23066dd0bf3b450b95b5a358985",
  "0x597f8af3f77d8983aacfa076df42d235/src/print.bend": "6d9ad9d8cefc38ebea810a302237a4d0e0dfc9f45445463ce4d84b63206db872",
  "0x597f8af3f77d8983aacfa076df42d235/src/pull.bend": "2d94029387e5e1faa4bc3ac31bb1c725af50cf17d0815d23e77ed0c2cef82f77",
  "0x597f8af3f77d8983aacfa076df42d235/src/value.bend": "3e79221afa179cc29343ef60a1b2915c6f4d088674533870e6c52ee81b140789",
  "0x419ec39802735c4664960ab4b9d962e5/json.bend": "27d3cb8d4c6c2350ae8670a3fc262af20272319fd7f24f247a1f61631768a1ab",
  "0xec25e4adfb02e59e4b817801115988ee/bytes.bend": "ce62e5f2003c66bec5ae54419db2b21a54acf494dd2bc7cc2e34ab56bab83061",
  "0x5eb40ff91b54d04ca8d44189421891b9/f64.bend": "837cf882098ade1738112fb67ffff58b2e47ed0afc2b7e0178773195e5d29d41",
  "0x5eb40ff91b54d04ca8d44189421891b9/powers.bend": "8ba0e5d43f827fa75bc5404ab30c94624c7b43a18c7d14e12e54b3bf26fd5150",
  "0x4eed9d7ac6ece61523d747a9d804e4f0/int.bend": "5588aa776b7883a661b30489bccc7f2bf54ee0e333d363eaa33804cb1b130fcf",
  "0x419ec39802735c4664960ab4b9d962e5/LICENSE": "038e579fddcfc27fd7781bc7e9a951dff18e484b19e5f971906f83bcf2d9cbf1",
  "0xec25e4adfb02e59e4b817801115988ee/LICENSE": "038e579fddcfc27fd7781bc7e9a951dff18e484b19e5f971906f83bcf2d9cbf1",
  "0x5eb40ff91b54d04ca8d44189421891b9/LICENSE": "038e579fddcfc27fd7781bc7e9a951dff18e484b19e5f971906f83bcf2d9cbf1",
  "0x29d6f1ff259add9ea6c8f213fda12377/sha256.bend": "1d51d0190deb48387a2d8db4b194b168d2dd6ad00010f7ee7cecdc9e822ecbe3",
  "0x29d6f1ff259add9ea6c8f213fda12377/LICENSE": "bc0963cd8a60774899a442414e13820735505e44fa571df529356d5e27e17f8d",
};
const packageNames = {
  "bend-kit-bytes@0.3.3.1": "0xec25e4adfb02e59e4b817801115988ee",
  "bend-kit-f64@0.1.4.0": "0x5eb40ff91b54d04ca8d44189421891b9",
};
const inputs = [
  ...Object.entries(sources).map(([file, digest]) => ({
    file, digest, url: `https://raw.githubusercontent.com/bendlang/bend/${revision}/bend2/${file}`,
  })),
  ...Object.entries(packages).map(([entry, digest]) => ({
    file: `bend-lib/${entry}`, digest, url: `https://hub.bend-lang.org/${entry}`,
  })),
];
const bundleKey = createHash("sha256").update(JSON.stringify({ inputs, packageNames })).digest("hex");

const git = (...args: string[]) => execFileSync("git", args, { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] }).trim();

export function installedCompiler() {
  return join(git("rev-parse", "--path-format=absolute", "--git-common-dir"), "plow-bend", bundleKey);
}

function verifiedSource(file: string, digest: string, bytes: Buffer) {
  if (createHash("sha256").update(bytes).digest("hex") !== digest) {
    throw Error(`Bend2 integrity check failed for ${file}`);
  }
  return { file, bytes };
}

function readCompiler(directory: string) {
  return inputs.map(({ file, digest }) => {
    let bytes: Buffer;
    try {
      bytes = readFileSync(join(directory, file));
    } catch (error) {
      throw Error(`Cannot read pinned Bend2 compiler file ${file}. Run npm run hooks:install to provision the compiler.`, { cause: error });
    }
    return verifiedSource(file, digest, bytes);
  });
}

async function downloadCompiler() {
  return Promise.all(inputs.map(async ({ file, digest, url }) => {
    const signal = AbortSignal.timeout(30_000);
    const fetchSource = () => fetch(url, { signal, redirect: "error" });
    const response = await fetchSource().catch((error: unknown) => {
      const { cause } = error as { cause?: { code?: string } };
      if (signal.aborted || cause?.code !== "UND_ERR_CONNECT_TIMEOUT") throw error;
      return fetchSource();
    });
    if (!response.ok) throw Error(`Bend2 download failed for ${file} (HTTP ${response.status})`);
    return verifiedSource(file, digest, Buffer.from(await response.arrayBuffer()));
  }));
}

function writeCompiler(directory: string, bundle: ReturnType<typeof readCompiler>) {
  for (const { file, bytes } of bundle) {
    const path = join(directory, file);
    mkdirSync(dirname(path), { recursive: true, mode: 0o700 });
    writeFileSync(path, bytes, { flag: "wx", mode: 0o600 });
  }
}

function configuredCompiler() {
  const configured = process.env.PLOW_BEND_BUNDLE;
  if (configured) return resolve(configured);
  try {
    const directory = installedCompiler();
    if (existsSync(directory)) return directory;
  } catch {}
}

export async function prepareCompiler(scratch: string): Promise<string> {
  const configured = configuredCompiler();
  if (configured) {
    readCompiler(configured);
    return configured;
  }
  const directory = join(scratch, "compiler");
  const bundle = await downloadCompiler();
  mkdirSync(directory, { mode: 0o700 });
  writeCompiler(directory, bundle);
  return directory;
}

export async function installCompiler() {
  const directory = installedCompiler();
  let installed = false;
  try {
    readCompiler(directory);
    installed = true;
  } catch {}
  if (!installed) {
    const configured = process.env.PLOW_BEND_BUNDLE;
    const bundle = configured ? readCompiler(resolve(configured)) : await downloadCompiler();
    mkdirSync(dirname(directory), { recursive: true, mode: 0o700 });
    const staging = mkdtempSync(join(dirname(directory), "install-"));
    try {
      writeCompiler(staging, bundle);
      try {
        renameSync(staging, directory);
      } catch (error) {
        const { code } = error as { code?: string };
        if (code !== "EEXIST" && code !== "ENOTEMPTY") throw error;
        for (const { file } of bundle) {
          const path = join(directory, file);
          mkdirSync(dirname(path), { recursive: true, mode: 0o700 });
          renameSync(join(staging, file), path);
        }
      }
      readCompiler(directory);
    } finally {
      rmSync(staging, { recursive: true, force: true });
    }
  }
}

export async function buildPolicy(directory: string, source: URL, filename: string): Promise<string> {
  const [output] = await buildPolicies(directory, [[source, filename]]);
  return output;
}

export function linkNativePolicy(directory: string, source: string, filename: string) {
  const output = resolve(directory, filename);
  try {
    execFileSync("clang", ["-std=c11", "-O3", resolve(directory, source), "-pthread", "-lm", "-o", output], {
      timeout: 300_000, killSignal: "SIGKILL", stdio: "inherit",
    });
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ETIMEDOUT") {
      throw Error(`Clang timed out after 300s building ${filename} from generated Bend2 C`, { cause: error });
    }
    throw error;
  }
}

export class PolicyCompileTimeout extends Error {
  readonly filename: string;
  readonly timeoutMs: number;

  constructor(filename: string, timeoutMs: number, input: string, cause: unknown) {
    super(`Bend2 compiler timed out after ${timeoutMs / 1_000}s building ${filename} from ${input}`, { cause });
    this.filename = filename;
    this.timeoutMs = timeoutMs;
  }
}

export async function buildPolicies(directory: string, policies: ReadonlyArray<readonly [URL, string, number?]>,
  bundle = configuredCompiler(), native: boolean | "source" = false) {
  const scratch = mkdtempSync(join(resolve(directory), "bend-"));
  try {
    writeCompiler(scratch, bundle ? readCompiler(bundle) : await downloadCompiler());
    const names = join(scratch, "bend-lib", "names");
    mkdirSync(names, { recursive: true, mode: 0o700 });
    for (const [name, hash] of Object.entries(packageNames)) writeFileSync(join(names, name), hash, { flag: "wx", mode: 0o600 });
    const compile = native ? `
      import * as Bend from "./bend.ts";
      import { compile_book } from "./comp.ts";
      import { writeFileSync } from "node:fs";
      const [input, output] = process.argv.slice(1);
      const book = Bend.book_nil();
      try {
        await Bend.book_load(book, input, "", new Map());
        Bend.book_valid(book, 0);
        if (book.hols) throw Error("Incomplete Bend2 policy");
        writeFileSync(output, compile_book(book));
      } catch (error) {
        console.error(error?.$ === "Err" ? Bend.err_show(error) : String(error));
        process.exitCode = 1;
      }
    ` : `
      import { load } from "./main.ts";
      import { pathToFileURL } from "node:url";
      import { writeFileSync } from "node:fs";
      const [input, output] = process.argv.slice(1);
      const { source } = await load(pathToFileURL(input).href, null, () => {
        throw new Error("Expected local Bend source");
      });
      writeFileSync(output, source);
    `;
    return policies.map(([source, filename, deadline]) => {
      const output = resolve(directory, filename);
      const threadTrace = !native && filename === "thread-trace.mjs";
      // Cold worker builds compile the trace policy alongside native linking.
      const timeout = deadline ?? (native ? 480_000 : threadTrace ? 300_000 : 60_000);
      const artifact = native ? join(scratch, "policy.c") : threadTrace ? join(scratch, filename) : output;
      const input = fileURLToPath(source);
      try {
        execFileSync(process.execPath, [
          "--stack-size=4096", "--experimental-transform-types", "--input-type=module", "-e", compile, input, artifact,
        ], {
          cwd: scratch,
          timeout,
          killSignal: threadTrace ? "SIGKILL" : "SIGTERM",
          stdio: "inherit",
          env: {
            ...process.env,
            TMPDIR: scratch,
            BEND_NO_TELEMETRY: "1",
            BEND_LIB: join(scratch, "bend-lib"),
            BEND_HUB: "http://127.0.0.1:1",
            BENDTT: "",
          },
        });
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code === "ETIMEDOUT") {
          throw new PolicyCompileTimeout(filename, timeout, input, error);
        }
        throw error;
      }
      if (native === "source") {
        renameSync(artifact, output);
      } else if (native) {
        linkNativePolicy(directory, artifact, filename);
      } else if (threadTrace) {
        if (!statSync(artifact, { throwIfNoEntry: false })?.size) {
          throw Error(`Bend2 compiler produced no output for ${filename}`);
        }
        renameSync(artifact, output);
      }
      return output;
    });
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

export async function loadPolicy<T>(path: string): Promise<T> {
  return (await import(pathToFileURL(path).href)).default;
}
