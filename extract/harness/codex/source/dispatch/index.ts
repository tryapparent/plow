import { readTraceSource, type LokiEndpoint, type Window } from "../../../../loki.ts";
export { AppServer, object } from "../lifecycle/app-server.ts";

export type NativeMergeIdentity = { scope: string; sessionId: string; batchId: string };

export function readNativeMergeDispatch(input: Window & NativeMergeIdentity, endpoint: LokiEndpoint) {
  const { scope, sessionId, batchId } = input;
  if (!/^[a-zA-Z0-9_-]{1,48}$/.test(scope) || !/^[a-zA-Z0-9_:-]{1,128}$/.test(sessionId) || !/^[a-f0-9]{64}$/.test(batchId)) {
    throw Error("Expected a scoped Codex merge batch identity");
  }
  const filter = '{plow_source="codex_history"} | json merge_kind="kind", merge_scope="scope", ' +
    'merge_session="sessionId", merge_batch="batchId" | (' +
    `merge_scope=${JSON.stringify(scope)} and merge_session=${JSON.stringify(sessionId)} and ` +
    `(merge_kind="codex_turn" or (merge_kind="codex_merge_submission" and merge_batch=${JSON.stringify(batchId)}))) or __error__!=""`;
  return readTraceSource(input, endpoint, filter);
}
