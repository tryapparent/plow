import * as restate from "@restatedev/restate-sdk";
import { read, readCiRecoveryChildren, readCiRetryAttempts, readCiVerifier, readCodexActions, readCodexUsage, readOverview, readPullRequestLinks, readPullRequestMerges, readPullRequestThreadEvidence, readPullRequestUsage, readThreadObservations, readThreadTraceHours, validReference } from "../../extract/loki.ts";
import { prepareAndPublishThreadTraces, transformCiVerifier, publish, publishOperationSpend, publishSpend, publishThreadTraces, transform, transformPullRequestCycleTime, transformSpend, transformThreadMetadata, transformThreadTraces, type PlantScore } from "./stages.ts";
import { criticalPathInactivityMinutes, criticalPathService } from "./critical-path-limits.ts";
import { mergeBatch, mergeTrigger, mergeTriggerTargets } from "./merge-trigger.ts";

const intervalMs = 5 * 60 * 1000;
const hourMs = 60 * 60 * 1000;
const dayMs = 24 * 60 * 60 * 1000;
const threadWindowMs = 2 * dayMs;
const threadLookbackMs = 3 * 60 * 60 * 1000;
const overviewLookbackMs = 60 * 60 * 1000;
const spendReadSliceMs = 6 * hourMs;
const nanosPerMilli = 1_000_000n;
const retry = { initialRetryInterval: 1_000, maxRetryInterval: 30_000, maxRetryDuration: 5 * 60 * 1000 };
const endpoint = {
  origin: process.env.PLOW_ETL_LOKI_ORIGIN ?? "http://loki:3100",
  tenant: process.env.PLOW_ETL_LOKI_TENANT ?? "plow-fixture",
};

function milliseconds(value: unknown): number {
  if (typeof value !== "number" || !Number.isSafeInteger(value) || value < 0 || value > 9_223_372_036_853) {
    throw new restate.TerminalError("Expected Unix time in whole milliseconds", { errorCode: 400 });
  }
  return value;
}

function ns(ms: number) {
  return BigInt(ms) * nanosPerMilli;
}

function range(start: bigint, end: bigint) {
  return { startNs: String(start), endNs: String(end) };
}

const etl = restate.service({
  name: "PlowEtl",
  handlers: {
    async source(ctx: restate.Context, reference: unknown) {
      if (!validReference(reference)) throw new restate.TerminalError("Expected a Loki reference", { errorCode: 400 });
      const at = BigInt(reference.timestampNs);
      const cutoffMs = await ctx.date.now();
      const start = at > ns(dayMs) ? at - ns(dayMs) : 0n;
      const end = ns(Math.min(cutoffMs, Number(at / nanosPerMilli) + dayMs));
      const prepared = await ctx.run("prepare-source", async () => {
        const evidence = await read({ ...range(start, end > at ? end : at + 1n), reference }, endpoint);
        if (!evidence.referenceFound) throw Error("Acknowledged Loki record unavailable");
        return transform(cutoffMs, evidence);
      }, retry);
      return ctx.run("upsert-executions", () => publish("upsert", prepared), retry);
    },
    async reconcile(ctx: restate.Context, input: { startMs: number; cutoffMs: number }) {
      const start = milliseconds(input?.startMs);
      const cutoff = milliseconds(input?.cutoffMs);
      if (start >= cutoff || cutoff - start > 8 * dayMs) {
        throw new restate.TerminalError("Expected a nonempty Loki range of at most eight days", { errorCode: 400 });
      }
      const prepared = await ctx.run("prepare-reconciliation", async () =>
        transform(cutoff, await read(range(ns(start), ns(cutoff)), endpoint)), retry);
      return ctx.run("upsert-executions", () => publish("upsert", prepared), retry);
    },
    async roll(ctx: restate.Context, input: { cutoffMs: number }) {
      const cutoff = milliseconds(input?.cutoffMs);
      if (cutoff < dayMs) throw new restate.TerminalError("Cutoff precedes the ranking window", { errorCode: 400 });
      const prepared = await ctx.run("prepare-ranking", async () =>
        transform(cutoff, await read(range(ns(cutoff - dayMs), ns(cutoff + 1)), endpoint)), retry);
      return ctx.run("publish-snapshot", () => publish("publish", prepared), retry);
    },
  },
});

const overview = restate.service({
  name: "PlowOverview",
  handlers: {
    async roll(ctx: restate.Context, input: { cutoffMs: number }) {
      const cutoff = milliseconds(input?.cutoffMs);
      if (cutoff < dayMs) throw new restate.TerminalError("Cutoff precedes the overview window", { errorCode: 400 });
      const window = range(ns(Math.max(0, cutoff - dayMs - overviewLookbackMs)), ns(cutoff + 1));
      const prepared = await ctx.run("prepare-overview", async () => {
        const evidence = await readOverview({ ...window, threadObservationStartNs: String(ns(cutoff - intervalMs)) }, endpoint);
        return transform(cutoff, evidence, "transform-overview-v1");
      }, retry);
      return ctx.run("publish-overview", () => publish("publish-overview", prepared), retry);
    },
  },
});

const cycleTime = restate.service({
  name: "PlowCycleTime",
  handlers: {
    async cycleTime(ctx: restate.Context, input: { cutoffMs: number; scheduled?: boolean }) {
      const cutoff = milliseconds(input?.cutoffMs);
      const start = Math.floor(cutoff / dayMs) * dayMs - 27 * dayMs;
      if (start < 0) throw new restate.TerminalError("Cutoff precedes the PR cycle time window", { errorCode: 400 });
      const prepared = await ctx.run("prepare-pr-cycle-time", async () => {
        const windows = [0, 7, 14, 21].map(days => {
          const from = start + days * dayMs;
          return range(ns(from), ns(Math.min(from + 7 * dayMs, cutoff)));
        });
        const merges = await Promise.all(windows.map(window => readPullRequestMerges(window, endpoint)));
        const mergeKeys = merges.toReversed().flatMap(slice => slice.evidence.map(({ record }) => record));
        const links = await Promise.all(windows.map(window => readPullRequestLinks(window, endpoint, mergeKeys)
          .catch(() => ({ evidence: [], partial: true }))));
        const threadKeys = [...new Set(links.toReversed().flatMap(slice => slice.evidence.flatMap(({ record }) =>
          typeof record.threadId === "string" ? [record.threadId] : [])))];
        const threads = await Promise.all(windows.map(window => readPullRequestThreadEvidence(window, endpoint, threadKeys)
          .catch(() => ({ evidence: [], partial: true }))));
        type CyclePreparation = {
          partial?: boolean;
          deliveryCycle?: { usageSessions?: string[]; missingStartThreads?: string[]; threadPartial?: boolean;
            usagePartial?: boolean; plant?: PlantScore[];
            samples?: { repository: string; prNumber: string; mergedMs: number }[] } | null;
        };
        let time = await transformPullRequestCycleTime(start, cutoff, merges, links, threads) as CyclePreparation;
        const missing = [...new Set(time.deliveryCycle?.missingStartThreads)].slice(0, 64);
        const [recovery, completions] = time.deliveryCycle?.threadPartial ? await Promise.all([
          Promise.all(missing.length ? windows.map(window => readPullRequestThreadEvidence(window, endpoint, missing, true)
            .catch(() => ({ evidence: [], partial: true }))) : []),
            Promise.all(windows.map(window => readPullRequestThreadEvidence(window, endpoint, threadKeys, "completions")
            .catch(() => ({ evidence: [], partial: true })))),
        ]) : [[], []];
        if (recovery.length || completions.length) {
          time = await transformPullRequestCycleTime(start, cutoff, merges, links, threads, undefined, recovery, completions) as CyclePreparation;
        }
        const sessions = time.deliveryCycle?.usageSessions ?? [];
        if (!sessions.length) return time;
        const usage = await Promise.all(windows.map(window => readPullRequestUsage(window, endpoint, sessions)
          .catch(() => ({ evidence: [], partial: true }))));
        return await transformPullRequestCycleTime(start, cutoff, merges, links, threads, usage, recovery, completions) as CyclePreparation;
      }, retry);
      const publication = await ctx.run("publish-pr-cycle-time", () => publish("publish-pr-cycle-time", prepared), retry);
      if (input.scheduled && prepared.partial === false && prepared.deliveryCycle?.samples) {
        type Scope = { repository: string; enabledAtMs: number };
        const target = await ctx.run<Scope | Scope[] | null>("read-merge-trigger-scope", () =>
          mergeTriggerTargets().map(({ repository, enabledAtMs }) => ({ repository, enabledAtMs })), retry);
        // Earlier journal entries contain a single scope or null.
        const scopes = Array.isArray(target) ? target : target ? [target] : [];
        const samples = prepared.deliveryCycle.samples.map(({ repository, prNumber, mergedMs }) =>
          ({ repository, prNumber, mergedMs }));
        for (const { repository, enabledAtMs } of scopes) {
          ctx.objectSendClient(mergeTrigger, `${repository}:${enabledAtMs}`).observe({
            repository, enabledAtMs, start, cutoff, samples,
            scores: prepared.deliveryCycle.plant ?? [],
            scoreCovered: prepared.deliveryCycle.threadPartial === false && prepared.deliveryCycle.usagePartial === false,
          });
        }
      }
      const verifierStart = Math.floor(cutoff / dayMs) * dayMs - 6 * dayMs;
      const verifier = await ctx.run("prepare-ci-verifier", async () =>
        transformCiVerifier(verifierStart, cutoff, await readCiVerifier(range(ns(verifierStart), ns(cutoff)), endpoint)
          .catch(() => ({ evidence: [], partial: true }))), retry);
      await ctx.run("publish-ci-verifier", () => publish("publish-ci-verifier", verifier), retry);
      return publication;
    },
  },
});

const threadTraces = restate.service({
  name: "PlowThreadTraces",
  options: { inactivityTimeout: 4 * 60 * 1000 },
  handlers: {
    async roll(ctx: restate.Context, input: { cutoffMs: number }) {
      const cutoff = milliseconds(input?.cutoffMs);
      if (cutoff < threadWindowMs + threadLookbackMs) throw new restate.TerminalError("Cutoff precedes the thread trace window", { errorCode: 400 });
      const start = cutoff - threadWindowMs;
      const observed = await ctx.date.now();
      const prepared = await ctx.run("prepare-thread-traces", () => prepareAndPublishThreadTraces(cutoff, start, observed,
        () => readThreadTraceHours(range(ns(start - threadLookbackMs), ns(cutoff)), endpoint, { codexCommandSyntax: true })), retry);
      // Older invocations may have journaled the compressed payload before this deployment.
      const publication = await ctx.run("publish-thread-traces", () => typeof prepared === "string" ? publishThreadTraces(prepared) : prepared, retry);
      await ctx.run("publish-operation-spend", publishOperationSpend, retry);
      return publication;
    },
  },
});

const spend = restate.service({
  name: "PlowSpend",
  options: { inactivityTimeout: 4 * 60 * 1000 },
  handlers: {
    async roll(ctx: restate.Context, input: { cutoffMs: number }) {
      const cutoff = milliseconds(input?.cutoffMs);
      if (cutoff < dayMs + hourMs) throw new restate.TerminalError("Cutoff precedes the spend window", { errorCode: 400 });
      const start = cutoff - dayMs;
      const prepared = await ctx.run("prepare-spend", async () => {
        const slices = [];
        for (let from = start - hourMs; from < cutoff; from += spendReadSliceMs) {
          const window = range(ns(from), ns(Math.min(from + spendReadSliceMs, cutoff)));
          slices.push(...await Promise.all([readCodexUsage(window, endpoint), readCodexActions(window, endpoint, { githubRunLookups: true })]));
        }
        const ciRetries = await readCiRetryAttempts(range(ns(start), ns(cutoff)), endpoint)
          .catch(() => ({ evidence: [], partial: true }));
        return transformSpend(start, cutoff, slices, ciRetries,
          runIds => readCiRecoveryChildren(range(ns(Math.max(0, start - dayMs)), ns(cutoff)), endpoint, runIds));
      }, retry);
      const publication = await ctx.run("publish-spend", () => publishSpend(prepared), retry);
      await ctx.run("publish-operation-spend", publishOperationSpend, retry);
      return publication;
    },
  },
});

const time = restate.service({
  name: criticalPathService,
  options: { inactivityTimeout: criticalPathInactivityMinutes * 60_000 },
  handlers: {
    async roll(ctx: restate.Context, input: { cutoffMs: number }) {
      const cutoff = milliseconds(input?.cutoffMs);
      if (cutoff < dayMs + threadLookbackMs) throw new restate.TerminalError("Cutoff precedes the critical path window", { errorCode: 400 });
      const start = cutoff - dayMs;
      const observed = await ctx.date.now();
      const prepared = await ctx.run("prepare-critical-path-summary", async () => {
        const recent = range(ns(cutoff - threadLookbackMs), ns(cutoff));
        const [usage, actions] = await Promise.all([readCodexUsage(recent, endpoint), readCodexActions(recent, endpoint)]);
        return transformThreadTraces(cutoff, start, observed,
          readThreadTraceHours(range(ns(start - threadLookbackMs), ns(cutoff)), endpoint, { codexCommandSyntax: true }), {
            evidence: [...usage.evidence, ...actions.evidence], partial: usage.partial || actions.partial,
          });
      }, { ...retry, maxRetryAttempts: 2, maxRetryDuration: 30_000 });
      const publication = await ctx.run("publish-critical-path-summary", () => publishThreadTraces(prepared, true), retry);
      const metadata = await ctx.run("prepare-thread-metadata", async () =>
        transformThreadMetadata(cutoff, await readThreadObservations(range(ns(cutoff - intervalMs), ns(cutoff + 1)), endpoint)), retry);
      await ctx.run("publish-thread-metadata", () => publish("publish-thread-metadata", metadata), retry);
      return publication;
    },
  },
});

function rollingSchedule(name: string, send: (ctx: restate.ObjectContext, cutoffMs: number) => void, period = intervalMs) {
  return restate.object({
    name,
    handlers: {
      async start(ctx: restate.ObjectContext) {
        const running = await ctx.get<boolean>("running");
        if (!running) {
          ctx.genericSend({ service: name, method: "tick", key: ctx.key, parameter: {} });
          ctx.set("running", true);
        }
      },
      async tick(ctx: restate.ObjectContext) {
        const now = await ctx.date.now();
        const cutoffMs = Math.floor(now / period) * period;
        send(ctx, cutoffMs);
        ctx.genericSend({
          service: name, method: "tick", key: ctx.key, parameter: {},
          delay: cutoffMs + period - now, idempotencyKey: `tick-v1-${cutoffMs + period}`,
        });
      },
    },
  });
}

function retiredSchedule(name: string) {
  return restate.object({
    name,
    handlers: {
      async start(ctx: restate.ObjectContext) {
        await ctx.get<boolean>("running");
        ctx.clear("running");
      },
      async tick(ctx: restate.ObjectContext) {
        await ctx.date.now();
        ctx.clear("running");
      },
    },
  });
}

const schedule = retiredSchedule("PlowEtlSchedule");
const overviewSchedule = retiredSchedule("PlowOverviewSchedule");

const cycleTimeSchedule = rollingSchedule("PlowCycleTimeSchedule", (ctx, cutoffMs) => {
  ctx.serviceSendClient(cycleTime).cycleTime({ cutoffMs, scheduled: true }, restate.rpc.sendOpts({ idempotencyKey: `cycle-v1-${cutoffMs}` }));
}, hourMs);

const threadTraceSchedule = rollingSchedule("PlowThreadTraceSchedule", (ctx, cutoffMs) => {
  ctx.serviceSendClient(threadTraces).roll({ cutoffMs }, restate.rpc.sendOpts({ idempotencyKey: `roll-v1-${cutoffMs}` }));
}, 3 * intervalMs);

const spendSchedule = rollingSchedule("PlowSpendSchedule", (ctx, cutoffMs) => {
  ctx.serviceSendClient(spend).roll({ cutoffMs }, restate.rpc.sendOpts({ idempotencyKey: `spend-v1-${cutoffMs}` }));
}, 3 * intervalMs);

const timeSchedule = rollingSchedule("PlowCriticalPathSchedule", (ctx, cutoffMs) => {
  ctx.serviceSendClient(time).roll({ cutoffMs }, restate.rpc.sendOpts({ idempotencyKey: `time-v1-${cutoffMs}` }));
}, 2 * 60_000);

await Promise.all([
  restate.serve({ port: 9080, services: [etl, schedule] }),
  restate.serve({ port: 9081, services: [overview, overviewSchedule] }),
  restate.serve({ port: 9082, services: [threadTraces, threadTraceSchedule] }),
  restate.serve({ port: 9083, services: [cycleTime, cycleTimeSchedule] }),
  restate.serve({ port: 9084, services: [spend, spendSchedule] }),
  restate.serve({ port: 9085, services: [time, timeSchedule] }),
  restate.serve({ port: 9086, services: [mergeTrigger, mergeBatch] }),
]);
