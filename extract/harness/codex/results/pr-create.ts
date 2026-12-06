import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { join } from "node:path";
import { buildPolicy, loadPolicy } from "../../../../platform/enablement/bend/compiler.ts";
import { publish, scopeArg } from "../../../readers/spool.ts";

type LinkPolicy = { receipt(...fields: string[]): string };
const slug = /^[A-Za-z0-9][A-Za-z0-9-]{0,38}\/[A-Za-z0-9_.-]{1,100}$/;
const identifier = /^[A-Za-z0-9_:-]{1,128}$/;

async function linkPolicy() {
  const configured = process.env.PLOW_CODEX_PR_LINK_MODULE;
  if (configured) return loadPolicy<LinkPolicy>(configured);
  const dir = mkdtempSync("/tmp/apparent-dev-plow-pr-create-");
  try {
    const module = await buildPolicy(dir, new URL("./pr-link.bend", import.meta.url), "codex-pr-link.mjs");
    return await loadPolicy<LinkPolicy>(module);
  } finally {
    rmSync(dir, { force: true, recursive: true });
  }
}

function createdPull(response: string) {
  const headerEnd = /\r?\n\r?\n/.exec(response);
  if (!headerEnd || !/^HTTP\/\S+ 201(?:[ \r\n]|$)/.test(response)) {
    throw Error("GitHub did not return HTTP 201 for PR creation");
  }
  const body = JSON.parse(response.slice(headerEnd.index + headerEnd[0].length));
  const number = body?.number;
  const canonical = body?.base?.repo?.full_name;
  if (!Number.isSafeInteger(number) || typeof canonical !== "string" || typeof body.html_url !== "string") {
    throw Error("GitHub returned an incomplete PR creation response");
  }
  return { number, canonical, url: body.html_url, createdMs: typeof body.created_at === "string" ? Date.parse(body.created_at) : NaN };
}

async function createPullRequest(repository: string, input: string) {
  if (!slug.test(repository) || /\/\.{1,2}$/.test(repository) || !input || input === "-") {
    throw Error("Usage: node pr-create.ts OWNER/REPO PULL_REQUEST_JSON_FILE");
  }
  const scope = scopeArg(process.env.PLOW_CAPTURE_SCOPE);
  const { CODEX_THREAD_ID: thread, CODEX_TOOL_CALL_ID: call, PLOW_CAPTURE_SPOOL: spool } = process.env;
  if (!thread || !identifier.test(thread) || !call || !identifier.test(call) || !spool) {
    throw Error("Run from a Codex tool call with a native thread ID and Plow capture scope and spool configured");
  }
  const directory = join(spool, "codex");
  mkdirSync(directory, { recursive: true, mode: 0o700 });
  const policy = await linkPolicy();
  const response = spawnSync("gh", ["api", "--hostname", "github.com", "--include", "--method", "POST",
    `repos/${repository}/pulls`, "--input=" + input], { encoding: "utf8", maxBuffer: 8 << 20 });
  if (response.error || response.status !== 0) throw Error("GitHub PR creation failed or its response could not be read");
  const pr = createdPull(response.stdout);
  const row = policy.receipt(scope, thread, call, repository, pr.canonical, pr.url,
    String(pr.number), String(pr.createdMs), String(Date.now()));
  if (!row) throw Error("GitHub creation response failed receipt validation");
  console.log(pr.url);
  try {
    publish(directory, scope + "-pr-create", [row], 1024);
  } catch (error) {
    throw Error("PR created but creation receipt could not be written. Use the printed PR URL to recover it.", { cause: error });
  }
}

if (import.meta.main) {
  await createPullRequest(process.argv[2] ?? "", process.argv[3] ?? "");
}
