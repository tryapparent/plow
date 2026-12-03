import type { Evidence, LokiEndpoint, Window } from "./loki.ts";

export type ReadIssue = "loki_warning" | "invalid_loki_entry" | "timestamp_limit" | "scan_budget" | "invalid_record" | "syntax_budget";
export type TraceRead = { evidence: Evidence[]; partial: boolean; issues: Set<ReadIssue> };

const t3 = '{plow_source="t3_history"} | json trace_kind="kind" | ';
const lanes = {
  t3_activity: [`${t3}trace_kind=~"t3_activity_run|t3_human_input|t3_notification|t3_scheduled_trigger|t3_agent_handoff|t3_pr_watch_result" or __error__!=""`, false],
  t3_commands: [`${t3}trace_kind="operation" or __error__!=""`, true],
  t3_ci_links: [`${t3}trace_kind=~"t3_ci_link|t3_pr_link" or __error__!=""`, false],
  github_actions: ['{plow_source="github_history"} | json trace_kind="kind" | trace_kind=~"github_actions_attempt|github_actions_job|github_actions_step" or __error__!=""', true],
  codex_calls: ['{plow_source="codex_history"} | json trace_kind="kind" | trace_kind=~"function_call|function_call_output" or __error__!=""', false],
} as const;

export async function readThreadTraceSlice(input: Window, endpoint: LokiEndpoint,
    read: (input: Window, endpoint: LokiEndpoint, selector: string, commandSyntax: boolean) => Promise<TraceRead>,
    codexCommandSyntax: boolean) {
  const fromMs = Number(BigInt(input.startNs) / 1_000_000n);
  const toMs = Number((BigInt(input.endNs) + 999_999n) / 1_000_000n);
  const diagnostics = [];
  const evidence = [];
  let partial = false;
  let t3Partial = false;
  let ciPartial = false;
  for (const [source, [selector, commandSyntax]] of Object.entries(lanes)) {
    const result = await read(input, endpoint, selector, commandSyntax || (source === "codex_calls" && codexCommandSyntax));
    partial ||= result.partial;
    t3Partial ||= result.partial && source === "t3_activity";
    ciPartial ||= result.partial && (source === "t3_ci_links" || source === "github_actions");
    for (const { reference, record, syntax } of result.evidence) evidence.push({ reference, record, syntax });
    for (const reason of [...result.issues].sort()) diagnostics.push({ source, reason, fromMs, toMs });
  }
  return { evidence, partial, t3Partial, ciPartial, diagnostics };
}
