import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { once } from "node:events";
import { mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { join } from "node:path";
import { test } from "node:test";
import { promisify } from "node:util";
import { archive, assertVerificationClocks, checkout, timedVerificationLog, workflow, wrapper, dispatch, wrappedLog, workerPolicyLog, assertWorkerClocks } from "./fixture-archive.ts";

test("collector joins one archive download to step clocks without spooling raw output", { timeout: 360_000 }, async t => {
  const root = mkdtempSync(join(process.env.PLOW_TEST_DIRECTORY ?? "/tmp", "apparent-dev-plow-workflow-logs-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const token = join(root, "token");
  writeFileSync(token, "fixture-token", { mode: 0o600 });
  const cutoff = Date.parse("2026-07-10T18:00:00Z");
  const created = cutoff - 600_000;
  const at = (offset: number) => new Date(created + offset).toISOString();
  const sha = "a".repeat(40);
  const secret = "ghp_private_fixture";
  const grafana = "bash platform/enablement/grafana.sh";
  const platform = "bash platform/enablement/verify.sh";
  const telemetry = "bash platform/enablement/verification/telemetry.sh";
  const shell = (offset: number, script: string) => [
    at(offset) + " ##[group]Run " + script.split("\n")[0],
    ...script.split("\n").map(line => at(offset) + " " + line),
    at(offset) + " shell: /bin/bash -e {0}",
    at(offset) + " ##[endgroup]",
  ];
  const wrapped = (offset: number, suite: string, commands?: string[]) => wrappedLog(at,offset,suite,commands);
  const payload = archive([["build/2_Run cargo build.txt", [
    at(4000) + " ##[group]Run cargo build",
    at(4000) + " \x1b[36;1mcargo build\x1b[0m",
    at(4000) + " shell: /bin/bash -e {0}",
    at(4000) + " env:",
    at(4000) + "  TOKEN: " + secret,
    at(4000) + " ##[endgroup]",
  ].join("\n")], ["build/5_Verify platform.txt", shell(11_000, wrapper).join("\n")],
  ["build/6_Verify dashboard.txt", shell(13_000, wrapper).join("\n")],
  ["build/7_Verify dynamic.txt", shell(15_000, wrapper).join("\n")],
  ["0_build.txt", [
    at(7000) + " earlier step output",
    at(8000) + " ##[group]Run cargo build",
    at(8000) + " cargo build",
    at(8000) + " cargo test --token \"" + secret + "\" | cat",
    at(8000) + " shell: /bin/bash -e {0}",
    at(8000) + " ##[endgroup]",
  ].join("\n")], ["1_platform _ grafana-integration.txt", [
    ...shell(12_000, grafana),
    ...shell(439_000, grafana + " " + secret),
    ...shell(443_000, grafana + "\necho " + secret),
    ...shell(445_000, "bash platform/enablement/legacy.sh"),
    ...shell(447_000, grafana),
    ...shell(447_000, grafana),
  ].join("\n")], ["2_platform _ platform.txt", shell(12_000, platform + " --etl").join("\n")],
  ["platform _ grafana-integration/10_Run bash platform_enablement_grafana.sh.txt", wrapped(450_000, "grafana")],
  ["platform _ grafana-integration/11_Run bash platform_enablement_grafana.sh.txt", wrapped(460_000, "grafana", dispatch("etl"))],
  ["platform _ grafana-integration/12_Run bash platform_enablement_grafana.sh.txt", wrapped(470_000, "grafana", [...dispatch("grafana"), ...dispatch("grafana")])],
  ["platform _ grafana-integration/13_Run bash platform_enablement_grafana.sh.txt", wrapped(480_000, "grafana", [])],
  ["platform _ grafana-integration/14_Run bash platform_enablement_grafana.sh.txt", wrapped(490_000, "grafana", dispatch("grafana").map(line => line === "esac" ? "esac; echo " + secret : line))],
  ["platform _ grafana-integration/15_Run bash platform_enablement_grafana.sh.txt", wrapped(500_000, "etl")],
  ["platform _ worker-policies/3_Prepare Platform worker policies.txt",workerPolicyLog(at)],
  ["platform _ platform/5_Run bash platform_enablement_verify.sh.txt",
    timedVerificationLog(created, at, wrapped(20_000, "etl"))],
  ["platform _ telemetry/5_Run bash platform_enablement_verification_telemetry.sh.txt", "\uFEFF" + shell(14_000, telemetry).join("\n")]]);
  const run = { id: 7, run_attempt: 1, head_sha: sha, created_at: at(0), run_started_at: at(1000),
    updated_at: at(520_000), workflow_id: 434142952, path: ".github/workflows/repository-policy.yml",
    event: "push", head_branch: "main", repository: {id:123}, status: "completed", conclusion: "success" };
  const job = { id: 733, run_id: 7, run_attempt: 1, head_sha: sha, runner_id: 2, name: "build",
    status: "completed", conclusion: "success", created_at: at(1000), started_at: at(2000), completed_at: at(17_000),
    steps: [
      { number: 1, name: checkout, status: "completed", conclusion: "success",
        started_at: at(2000), completed_at: at(3000) },
      ...["Verify platform", "Verify dashboard", "Verify dynamic"].map((name, index) => ({
        number: index + 5, name, status: "completed", conclusion: "success",
        started_at: at(11_000 + 2_000 * index), completed_at: at(12_000 + 2_000 * index),
      })),
      { number: 2, name: "Run cargo build", status: "completed", conclusion: "success",
        started_at: at(4000), completed_at: at(8000) },
      { number: 4, name: "Build and test", status: "completed", conclusion: "success",
        started_at: at(8000), completed_at: at(10_000) },
      { number: 3, name: secret, status: "completed", conclusion: "skipped", started_at: at(8000), completed_at: at(8000) },
    ],
  };
  const metadata = (number: number, name: string, start: number, finish: number) => ({
    number, name: "Run " + name, status: "completed", conclusion: "success",
    started_at: at(start), completed_at: at(finish),
  });
  const verifierJobs = [
    { ...job, id: 734, name: "platform / grafana-integration", completed_at: at(510_000), steps: [
      metadata(4, grafana, 12_000, 438_000),
      metadata(5, grafana, 439_000, 440_000),
      metadata(6, grafana, 441_000, 442_000),
      metadata(7, grafana, 443_000, 444_000),
      metadata(8, "bash platform/enablement/legacy.sh", 445_000, 446_000),
      metadata(9, grafana, 447_000, 448_000),
      ...[10, 11, 12, 13, 14, 15].map((number, index) => metadata(number, grafana, 450_000 + index * 10_000, 458_000 + index * 10_000)),
    ] },
    { ...job, id: 735, name: "platform / platform", completed_at: at(50_000),
      steps: [metadata(4, platform, 12_000, 14_000), metadata(5, platform, 20_000, 48_000)] },
    { ...job, id: 737, name: "platform / worker-policies", completed_at: at(38_000),
      steps: [{...metadata(3,"Prepare Platform worker policies",21_000,37_000),name:"Prepare Platform worker policies"}] },
    { ...job, id: 736, name: "platform / telemetry", completed_at: at(30_000),
      steps: [metadata(5, telemetry, 14_000, 28_000)] },
  ];
  const paths = new Set<string>();
  let requests = 0;
  let downloads = 0;
  const server = createServer({ keepAliveTimeout: 100 }, (req, res) => {
    const url = new URL(req.url!, "http://" + req.headers.host);
    if (url.pathname === "/fixture.zip") {
      assert.equal(req.headers.authorization, undefined);
      downloads++;
      res.end(payload);
      return;
    }
    assert.equal(req.headers.authorization, "Bearer fixture-token");
    const path = url.pathname.replace("/repos/tryapparent/plow/", "");
    paths.add(path);
    if (path === "actions/runs/7/attempts/1/logs") {
      requests++;
      res.writeHead(302, { location: "/fixture.zip" }).end();
      return;
    }
    if (path === "commits/" + sha + "/pulls") {
      res.end(JSON.stringify([{number:42,merge_commit_sha:sha,merged_at:at(0),base:{repo:{id:123}}},
        {number:43,merge_commit_sha:"b".repeat(40),merged_at:at(0),base:{repo:{id:123}}}]));
      return;
    }
    if (path === "contents/" + run.path) {
      assert.equal(url.searchParams.get("ref"), sha);
      res.end(JSON.stringify({ type: "file", path: run.path, encoding: "base64",
        content: Buffer.from(workflow).toString("base64") }));
      return;
    }
    const from = url.searchParams.get("created")?.split("..").map(Date.parse);
    const available = from && from[0] <= created && created <= from[1];
    const response = path === "pulls" ? [] : path === "actions/runs" ?
      { total_count: available ? 1 : 0, workflow_runs: available ? [run] : [] } :
      path.endsWith("/jobs") ? { total_count: 1 + verifierJobs.length, jobs: [job, ...verifierJobs] } : run;
    res.end(JSON.stringify(response));
  }).listen(0, "127.0.0.1");
  t.after(() => server.close());
  await once(server, "listening");
  const address = server.address();
  assert(address && typeof address === "object");
  const cli = join(import.meta.dirname, "../main.ts");
  const execute = promisify(execFile);
  const env = { ...process.env, PLOW_GITHUB_ORIGIN: "http://127.0.0.1:" + address.port,
    PLOW_GITHUB_STATE: join(root,"state"), PLOW_SPOOL: join(root,"spool"), PLOW_GITHUB_REPOSITORIES: 'fixture=tryapparent/plow',
    PLOW_GITHUB_CREDENTIAL_LAYOUT: "legacy", PLOW_GITHUB_READ_TOKEN_FILE: token,
    PLOW_GITHUB_WORKFLOW_LOGS: "1", PLOW_GITHUB_ACTIONS_SINCE: at(-3600_000) };
  const spool = join(root,"spool","github");
  for (const clock of [cutoff, cutoff + 300_000]) {
    await execute(process.execPath, ["--import", "data:text/javascript," + encodeURIComponent("Date.now = () => " + clock),
      cli, "--once"], { env, signal: t.signal });
  }
  const lines = readdirSync(spool).filter(file => file.endsWith(".jsonl")).map(file => readFileSync(join(spool,file),"utf8")).join("");
  const steps = lines.trim().split("\n").map(line => JSON.parse(line)).filter(row => row.kind === "github_actions_step");
  assert.equal(requests, 1, JSON.stringify({ paths: [...paths], checkpoint: JSON.parse(readFileSync(join(root,"state","checkpoint.json"),"utf8")) }));
  assert.equal(downloads, 1);
  assert.equal(steps.length, 23);
  assertWorkerClocks(steps.find(row => row.jobId === "737"),created);
  assert.equal(lines.trim().split("\n").map(line=>JSON.parse(line)).find(row=>row.kind==="github_actions_attempt").prNumber,"42");
  for (const [number, action] of [[5, "platform/enablement/verify.sh"], [6, "dashboard/enablement/verify.sh"]]) {
    const step = steps.find(row => row.jobId === "733" && row.stepNumber === number);
    assert.equal(step.action, action);
    assert.equal(step.toolInput, "bash " + action + " --etl");
    assert.equal(step.scriptOperation, "tryapparent/plow · " + action + " --etl");
  }
  assert.equal(steps.find(row => row.jobId === "733" && row.stepNumber === 7).scriptOperation, undefined);
  assertVerificationClocks(steps.find(row => row.jobId === "735" && row.stepNumber === 5).scriptCommands, created);
  assert.equal(steps.find(row => row.stepNumber === 2).stepName, "Run cargo build");
  const compound = steps.find(row => row.jobId === "733" && row.stepNumber === 4);
  assert.equal(compound.stepName, "Build and test");
  assert.equal(compound.toolInput, "cargo build; cargo test | cat");
  assert.equal(compound.logCoverage, "available");
  assert.deepEqual(steps.find(row => row.stepNumber === 2) && steps.filter(row => row.stepNumber === 2)
    .map(({ program, action, startedMs, completedMs, logCoverage }) => [program, action, startedMs, completedMs, logCoverage]),
    [["cargo","build",created + 4000,created + 8000,"available"]]);
  const skipped = steps.find(row => row.stepNumber === 3);
  assert.equal(skipped.startedMs, null);
  assert.equal(skipped.completedMs, null);
  assert.equal(skipped.logCoverage, "unmatched");
  assert.equal(skipped.stepName, null);
  const grafanaSteps = steps.filter(row => row.jobId === "734" && row.stepNumber < 10);
  const [verified, ...excluded] = grafanaSteps;
  assert.deepEqual([verified.program, verified.action, verified.stepName, verified.toolInput,
    verified.startedMs, verified.completedMs], ["bash", "platform/enablement/grafana.sh",
    "Grafana integration", grafana, created + 12_000, created + 438_000]);
  assert.deepEqual(excluded.map(row => [row.stepNumber, row.action, row.stepName, row.toolInput, row.logCoverage]), [
    [5, null, "Run bash", "bash", "available"],
    [6, null, null, null, "unmatched"],
    [7, null, "Run bash; echo", "bash; echo", "available"],
    [8, null, "Run bash", "bash", "available"],
    [9, null, null, null, "ambiguous_or_bounded"],
  ]);
  const verifier = steps.find(row => row.jobId === "735" && row.stepNumber === 4);
  assert.deepEqual([verifier.program, verifier.action, verifier.stepName, verifier.toolInput],
    ["bash", "platform/enablement/verify.sh", "Platform verification", platform + " --etl"]);
  const telemetryStep = steps.find(row => row.jobId === "736" && row.stepNumber === 5);
  assert.deepEqual([telemetryStep.program, telemetryStep.action, telemetryStep.stepName, telemetryStep.toolInput,
    telemetryStep.startedMs, telemetryStep.completedMs], ["bash", telemetry.slice(5), "Run " + telemetry,
    telemetry, created + 14_000, created + 28_000]);
  const actionSteps = steps.filter(row => row.stepName?.endsWith(" (action)"));
  assert.deepEqual(actionSteps.map(row => [row.jobId, row.stepNumber, row.stepName, row.toolInput, row.startedMs, row.completedMs, row.logCoverage]), [
    ["734", 10, "Grafana integration (action)", grafana, created + 450_000, created + 458_000, "available"],
    ["735", 5, "Platform verification (action)", platform + " --etl", created + 20_000, created + 48_000, "available"],
  ]);
  assert(steps.filter(row => row.jobId === "734" && row.stepNumber > 10).every(row =>
    row.stepName === null && row.action === null && row.toolInput === null && row.logCoverage === "unmatched"));
  assert(!lines.includes("platform/enablement/legacy.sh"));
  assert(!lines.includes(secret));
});
