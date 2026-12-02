import { readTraceSource, type LokiEndpoint, type Window } from "../../../loki.ts";

const attempts = '{plow_source="github_history"} | json ci_kind="kind", ci_conclusion="conclusion", ci_attempt="attempt" | (ci_kind="github_actions_attempt" and (ci_conclusion="failure" or (ci_conclusion="success" and ci_attempt!="1"))) or __error__!=""';

export function readCiRetryAttempts(input: Window, endpoint: LokiEndpoint) {
  return readTraceSource(input, endpoint, attempts, false, 2);
}
