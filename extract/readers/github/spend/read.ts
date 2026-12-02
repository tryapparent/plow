import { readTraceSource, type LokiEndpoint, type Window } from "../../../loki.ts";

const attempts = '{plow_source="github_history"} | json ci_kind="kind", ci_conclusion="conclusion", ci_attempt="attempt" | (ci_kind="github_actions_attempt" and (ci_conclusion="failure" or (ci_conclusion="success" and ci_attempt!="1"))) or __error__!=""';

export function readCiRetryAttempts(input: Window, endpoint: LokiEndpoint) {
  return readTraceSource(input, endpoint, attempts, false, 2);
}

export function readCiRecoveryChildren(input: Window, endpoint: LokiEndpoint, runIds: string[]) {
  const ids = [...new Set(runIds.filter(id => /^[1-9][0-9]{0,19}$/.test(id)))];
  if (!ids.length) return Promise.resolve({ evidence: [], partial: runIds.length > 0 });
  const selector = '{plow_source="github_history"} | json ci_kind="kind", ci_run="runId", ci_status="status"'
    + ' | ci_status="completed" | ci_kind=~"github_actions_(attempt|job|step)" | ci_run=~"' + ids.join("|") + '" | drop ci_kind, ci_run, ci_status';
  return readTraceSource(input, endpoint, selector, false, 0).then(({ evidence, partial }) => ({
    evidence: evidence.slice(0, 4096).map(({ reference, record }) => ({
      reference, record: Object.fromEntries(childFields.map(key => [key, record[key]])),
    })),
    partial: partial || evidence.length > 4096,
  }));
}

const childFields = ["kind", "host", "repository", "runId", "attempt", "headSha", "jobId", "stepNumber",
  "status", "conclusion", "jobName", "stepName", "startedMs", "completedMs", "observedMs", "eventId", "jobsComplete", "jobCount"];
