import { array } from "../spool.ts";
import { ms, object, text } from "./history.ts";

type WatchPolicy = { pr_watch(...fields: string[]): string };

export function watchResults(policy: WatchPolicy, scope: string, thread: string, projection: Record<string, unknown>, observed: number) {
  if (object(projection.thread).id !== thread) throw Error("incomplete_projection");
  const runs = new Map(array(projection.runs, 4096).map(run => [text(run.id), run]));
  return array(projection.messages ?? [], 4096).flatMap(message => {
    const notification = object(message.notification ?? {});
    const source = object(notification.source ?? {});
    const pr = object(source.pullRequest ?? {});
    const run = runs.get(text(message.runId));
    const line = policy.pr_watch(scope, thread, text(message.id), text(message.threadId), text(message.runId),
      text(run?.threadId), text(run?.userMessageId), ms(run?.requestedAt), ms(message.createdAt), ms(pr.watchStartedAt),
      text(source.kind), text(pr.host), text(pr.repository), String(pr.number ?? ""), text(pr.headSha),
      text(notification.outcome), text(notification.summary), String(observed));
    return line ? [line] : [];
  });
}
