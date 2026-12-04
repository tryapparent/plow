import { readPullRequestLinks, readPullRequestMerges, readPullRequestThreadEvidence, readPullRequestUsage,
  type LokiEndpoint, type Window } from "../../../extract/loki.ts";
import { transformPullRequestCycleTime, type PlantScore } from "../stages.ts";

type CyclePreparation = {
  partial?: boolean;
  deliveryCycle?: {
    usageSessions?: string[];
    missingStartThreads?: string[];
    missingRunThreads?: string[];
    threadPartial?: boolean;
    usagePartial?: boolean;
    plant?: PlantScore[];
    samples?: { repository: string; prNumber: string; mergedMs: number }[];
  } | null;
};

const unavailable = () => ({ evidence: [], partial: true });

export async function preparePullRequestCycleTime(start: number, cutoff: number, windows: Window[], endpoint: LokiEndpoint) {
  const readThreads = (keys: string[], mode: boolean | "completions" = false) => Promise.all(windows.map(window =>
    readPullRequestThreadEvidence(window, endpoint, keys, mode).catch(unavailable)));
  const readRecovery = (threads: string[] | undefined) => {
    const keys = [...new Set(threads)].slice(0, 64);
    return keys.length ? readThreads(keys, true) : [];
  };
  const merges = await Promise.all(windows.map(window => readPullRequestMerges(window, endpoint)));
  const mergeKeys = merges.toReversed().flatMap(slice => slice.evidence.map(({ record }) => record));
  const links = await Promise.all(windows.map(window => readPullRequestLinks(window, endpoint, mergeKeys).catch(unavailable)));
  const threadKeys = [...new Set(links.toReversed().flatMap(slice => slice.evidence.flatMap(({ record }) =>
    typeof record.threadId === "string" ? [record.threadId] : [])))];
  const threads = await readThreads(threadKeys);
  let time = await transformPullRequestCycleTime(start, cutoff, merges, links, threads) as CyclePreparation;
  const [recovery, completions] = time.deliveryCycle?.threadPartial ? await Promise.all([
    readRecovery(time.deliveryCycle.missingStartThreads),
    readThreads(threadKeys, "completions"),
  ]) : [[], []];
  if (recovery.length || completions.length) {
    time = await transformPullRequestCycleTime(start, cutoff, merges, links, threads, undefined, recovery, completions) as CyclePreparation;
  }
  const runRecovery = await readRecovery(time.deliveryCycle?.missingRunThreads);
  if (runRecovery.length) {
    time = await transformPullRequestCycleTime(start, cutoff, merges, links, threads, undefined, recovery, completions, runRecovery) as CyclePreparation;
  }
  const sessions = time.deliveryCycle?.usageSessions ?? [];
  if (!sessions.length) return time;
  const usage = await Promise.all(windows.map(window => readPullRequestUsage(window, endpoint, sessions).catch(unavailable)));
  return await transformPullRequestCycleTime(start, cutoff, merges, links, threads, usage, recovery, completions, runRecovery) as CyclePreparation;
}
