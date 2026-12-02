import { readTraceSource, type LokiEndpoint, type Window } from "../../../loki.ts";

const receipts = '{plow_source="github_history"} | json receipt_kind="kind", receipt_repo="repository" | (receipt_kind="github_actions_platform_verifier" and receipt_repo="tryapparent/plow") or __error__!=""';

export function readCiVerifier(input: Window, endpoint: LokiEndpoint) {
  return readTraceSource(input, endpoint, receipts, false, 1);
}
