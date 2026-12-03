import assert from "node:assert/strict";
import { execFile, execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { once } from "node:events";
import { mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { join } from "node:path";
import { promisify } from "node:util";

const output = process.argv[2];
assert(output?.startsWith("/tmp/apparent-dev-"));
const hour = 3600000;
const day = 24 * hour;
const base = Math.floor(Date.now() / day) * day;
const now = base + 10 * hour;
const cutoffMs = now + hour;
const windowStartMs = base - 6 * day;
const sha = "a".repeat(40);
const time = ms => new Date(ms).toISOString();
const verifier = "Run bash platform/enablement/verify.sh";
const samples = [
  { id: 101, created: base - 2 * day + hour, seconds: 400 },
  { id: 102, created: base - 2 * day + 2 * hour, seconds: 500 },
  { id: 103, created: base - day + 3 * hour, seconds: 550, latest: 3 },
  { id: 104, created: base - day + 4 * hour, seconds: null },
  { id: 105, created: base - day + 5 * hour, seconds: 700, event: "schedule" },
  { id: 106, created: base - day + 6 * hour, seconds: 800, branch: "topic" },
  { id: 107, created: base - day + 7 * hour, seconds: 0 },
];

function run(item, attempt = item.latest ?? 1) {
  return {
    id: item.id, run_attempt: attempt, head_sha: sha, created_at: time(item.created),
    run_started_at: time(item.created + 2000), updated_at: time(item.created + hour),
    workflow_id: 434142952, path: ".github/workflows/repository-policy.yml",
    event: item.event ?? "push", head_branch: item.branch ?? "main",
    status: "completed", conclusion: "success",
  };
}

function job(item, attempt, rival = false) {
  const offset = attempt === 1 ? 0 : hour;
  const start = item.created + offset + 10000;
  const seconds = rival ? 30 : attempt === 1 ? item.seconds : 580;
  return { id: item.id * 100 + attempt + (rival ? 10 : 0), run_id: item.id, run_attempt: attempt,
    head_sha: sha, runner_id: 42, name: rival ? (item.id === 101 ? "platform / grafana-integration" : "custom private label") : "platform / platform",
    status: "completed", conclusion: "success", created_at: time(start - 5000), started_at: time(start),
    completed_at: time(start + 30000 + (seconds ?? 0) * 1000),
    steps: [{ number: 5, name: rival ? "Run bash platform/enablement/grafana.sh" : verifier, status: "completed", conclusion: "success", started_at: time(start + 7000),
      completed_at: seconds === null ? null : time(start + 7000 + seconds * 1000) },
      { number: 6, name: "Run private argument", status: "completed", conclusion: "success" }],
  };
}

function workerPolicies(item) {
  const start = item.created + 3000;
  return {
    ...job(item, 1),
    id: item.id * 100 + 21,
    name: "platform / worker-policies",
    created_at: time(item.created + 2000),
    started_at: time(start),
    completed_at: time(start + 5000),
    steps: [{
      number: 2, name: "Prepare Platform worker policies", status: "completed", conclusion: "success",
      started_at: time(start + 1000), completed_at: time(start + 5000),
    }],
  };
}

const compileStep = "RUN mkdir policy && NODE_OPTIONS=--max-old-space-size=8192 node transform/cli/main.ts --compile-native policy";
const compileLog = (timeMs, result) => [
  time(timeMs) + " #20 [native-transform 1/1] " + compileStep,
  time(timeMs + 300) + " #20 " + result,
].join("\n");
const splitCompileLog = (timeMs, source, link) => [
  time(timeMs) + " #21 [native-source 1/1] RUN mkdir policy && NODE_OPTIONS=--max-old-space-size=12288 node transform/cli/main.ts --compile-native-source policy",
  time(timeMs + 300) + " #21 " + source,
  time(timeMs + 400) + " #22 [native-transform 1/1] RUN node transform/cli/main.ts --link-native policy",
  ...(link ? [time(timeMs + 700) + " #22 " + link] : []),
].join("\n");
const stepClock = samples[0].created + 17000;
const compileArchive = execFileSync("python3", ["-c", [
  "import io, json, sys, zipfile",
  "target = io.BytesIO()",
  "with zipfile.ZipFile(target, 'w', compression=zipfile.ZIP_DEFLATED) as z:",
  "    for filename, contents in json.load(sys.stdin):",
  "        z.writestr(filename, contents)",
  "sys.stdout.buffer.write(target.getvalue())",
].join("\n")], {input:JSON.stringify([
  ["0_platform _ platform.txt", compileLog(stepClock, "DONE 2.5s") + "\n" +
    splitCompileLog(samples[1].created + 17000, "DONE 1.2s")],
  ["1_platform _ grafana-integration.txt", splitCompileLog(stepClock, "CACHED", "CACHED")],
  ["2_platform _ worker-policies.txt", splitCompileLog(samples[0].created + 4000, "DONE 1.2s", "DONE 2.0s")],
])});

const server = createServer((request, response) => {
  const url = new URL(request.url, "http://127.0.0.1");
  const path = url.pathname.replace("/repos/tryapparent/plow/", "");
  if (url.pathname === "/ci-verifier-fixture.zip") return response.end(compileArchive);
  if (/^actions\/runs\/10[12]\/attempts\/1\/logs$/.test(path)) {
    return response.writeHead(302, { location: "/ci-verifier-fixture.zip" }).end();
  }
  if (path === "pulls") return response.end("[]");
  if (path === "actions/runs") {
    const [from, to] = url.searchParams.get("created").split("..").map(Date.parse);
    const runs = samples.filter(row => row.created >= from && row.created <= to);
    return response.end(JSON.stringify({total_count: runs.length, workflow_runs: runs.map(row => run(row))}));
  }
  const route = /^actions\/runs\/(\d+)\/attempts\/(\d+)(\/jobs)?$/.exec(path);
  const item = route && samples.find(row => row.id === Number(route[1]));
  const attempt = Number(route?.[2]);
  if (!item || attempt === 2) {
    response.writeHead(404);
    return response.end("{}");
  }
  const jobs = [job(item, attempt), job(item, attempt, true)];
  if (item.id === 101 && attempt === 1) jobs.push(workerPolicies(item));
  response.end(JSON.stringify(route[3] ? {total_count: jobs.length, jobs} : run(item,attempt)));
}).listen(0, "127.0.0.1");

const execute = promisify(execFile);
const token = join(output,"fixture-github-token");
const spool = join(output,"github-spool");
const state = join(output,"github-state");
mkdirSync(output,{recursive:true,mode:0o700});
writeFileSync(token,"fixture-token",{mode:0o600});
const terminal = join(state,"terminal");
mkdirSync(terminal,{recursive:true,mode:0o700});
const legacy = createHash("sha256").update("tryapparent/plow:101:1:" + sha).digest("hex");
writeFileSync(join(terminal,legacy),"terminal\n",{mode:0o600});
try {
  await once(server,"listening");
  const env = { ...process.env, PLOW_GITHUB_ORIGIN: "http://127.0.0.1:" + server.address().port,
    PLOW_GITHUB_STATE: state, PLOW_SPOOL: spool, PLOW_GITHUB_REPOSITORIES: "plow=tryapparent/plow",
    PLOW_GITHUB_CREDENTIAL_LAYOUT: "legacy", PLOW_GITHUB_READ_TOKEN_FILE: token,
    PLOW_GITHUB_WORKFLOW_LOGS: "1", PLOW_GITHUB_MAX_STEPS: "128",
    PLOW_GITHUB_ACTIONS_SINCE: time(base - 3 * day) };
  for (const clock of [now, now + 5 * 60000]) {
    await execute(process.execPath, ["--import",
      "data:text/javascript," + encodeURIComponent("Date.now = () => " + clock),
      "extract/readers/github/main.ts","--once"], {env, timeout: 90000});
  }
} finally {
  server.close();
}

const directory = join(spool,"github");
const lines = readdirSync(directory).filter(name => name.endsWith(".jsonl"))
  .flatMap(name => readFileSync(join(directory,name),"utf8").trim().split("\n"));
assert(lines.map(line => JSON.parse(line)).some(row => row.kind === "github_actions_job" &&
  row.jobId === "10111" && row.jobName === "platform / grafana-integration"));
const receipts = lines.flatMap(line => {
  const record = JSON.parse(line);
  if (record.kind !== "github_actions_platform_verifier") return [];
  const labels = { plow_source:"github_history", plow_hour:String(Math.floor(record.runCreatedMs / hour)) };
  const timestampNs = String(BigInt(record.runCreatedMs) * 1000000n);
  const lineSha256 = createHash("sha256").update(line).digest("hex");
  return [{record, reference:{version:1,labels,timestampNs,lineSha256}, line}];
});
assert.deepEqual(receipts.map(({record}) => record.runId + "/" + record.attempt).sort(),
  ["101/1","102/1","103/1","103/3","104/1","107/1"]);
assert(receipts.every(({record}) => !Object.hasOwn(record,"stepName")));
const first = receipts.find(({record}) => record.runId === "101");
assert.equal(first.record.jobId,"10101");
assert.equal(first.record.stepNumber,5);
assert.equal(first.record.event,"push");
assert.equal(first.record.branch,"main");
assert.equal(first.record.jobs["10111"].name,"grafana-integration");
assert.equal(first.record.jobs["10121"].name,"worker-policies");
assert.equal(first.record.jobs["10121"].steps["2"].name,"Worker policy preparation");
assert.equal(first.record.jobs["10121"].steps["2"].nativeCompileOutcome,"compiled");
assert.equal(first.record.jobs["10121"].steps["2"].nativeCompileElapsedMs,3200);
assert.equal(first.record.jobs["10101"].steps["5"].nativeCompileElapsedMs,2500);
assert.equal(first.record.jobs["10111"].steps["5"].nativeCompileOutcome,"cached");
assert.deepEqual(Object.keys(first.record.jobs["10101"].steps),["5"]);
const second = receipts.find(({record}) => record.runId === "102");
assert.equal(second.record.jobs["10211"].name,"Other jobs");
assert.equal(second.record.jobs["10201"].steps["5"].nativeCompileOutcome,null);
assert.equal(second.record.jobs["10201"].steps["5"].nativeCompileElapsedMs,null);
assert(!receipts.some(({line}) => line.includes("custom private label") || line.includes("private argument")));
const older = { ...first.record, observedMs: first.record.observedMs - 1000, eventId: "older-fixture-revision",
  stepCompletedMs: first.record.stepStartedMs + 900000 };
delete older.jobs;
const request = {
  mode:"transform-ci-verifier-v1", windowStartMs, cutoffMs, partial:false,
  evidence:[...receipts,first,{...first,record:older}].map(({record,reference}) => ({record,reference})),
};
writeFileSync(join(output,"ci-verifier-request.json"),JSON.stringify(request));
writeFileSync(join(output,"ci-verifier-loki.json"),JSON.stringify({streams: receipts.map(({reference,line}) => ({
  stream:reference.labels,values:[[reference.timestampNs,line]],
}))}));
writeFileSync(join(output,"ci-verifier-pin.json"),JSON.stringify(first.reference));
