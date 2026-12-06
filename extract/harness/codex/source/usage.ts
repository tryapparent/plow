import { wireList, type WireList } from "../../../readers/spool.ts";
import { count, object } from "../../wire.ts";
import { usageCounters, usageFacts, usageIdentifier, type UsageContext } from "../input.ts";

type UsageCounters = ReturnType<typeof usageCounters>;
type LegacyOwner = { session: string; usage: UsageContext };

type UsageObservation = {
  $: "Observation";
  kind: "native" | "legacy" | "checkpoint";
  session: string;
  response: string;
  clock: string;
  ledger: string;
  model: string;
  provider: string;
  turn: string;
  counters: UsageCounters;
  wire: string;
  reasoning: string;
};

export type CompactionWindow = UsageObservation[];
export type UsagePolicy = {
  codex_usage(session: string, clock: string, provider: string, model: string, turn: string, forkedFrom: string,
    last: UsageCounters, cumulative: UsageCounters, includesReasoning: string): string;
  codex_usage_retraction(legacy: string, parent: string, child: string, clock: string): string;
  codex_compaction(session: string, receipts: WireList<UsageObservation>): string;
  codex_provider_usage(session: string, receipts: WireList<UsageObservation>): string;
};

function total(value: unknown) {
  const tokens = count(object(value)?.total_tokens);
  return tokens === undefined ? "" : String(tokens);
}

function observe(window: CompactionWindow, row: UsageObservation) {
  window.push(row);
  if (window.length > 7 || !window.some(row => row.kind === "native")) window.shift();
}

function native(kind: "native" | "checkpoint", payload: Record<string, unknown>, clock: string, usage: UsageContext,
    checkpoint?: Record<string, unknown>): UsageObservation {
  const included = payload.last_usage_includes_reasoning;
  const response = usageIdentifier(payload.response_id);
  return {
    $: "Observation", kind, session: usageIdentifier(payload.session_id),
    response: checkpoint && usageIdentifier(checkpoint.compaction_response_id) !== response ? "" : response,
    clock, ledger: total(payload.thread_token_usage), model: usage.model, provider: usage.provider,
    turn: usage.turn, counters: usageCounters(payload.usage), wire: "",
    reasoning: typeof included === "boolean" ? String(included) : "",
  };
}

export function captureUsage(policy: UsagePolicy, window: CompactionWindow, envelope: unknown,
    payload: Record<string, unknown>, session: string, clock: string, usage: UsageContext,
    emitLegacy: boolean, emitNative: boolean, inherited?: LegacyOwner): string[] {
  if (envelope === "token_usage_record") {
    observe(window,native("native",payload,clock,usage));
    return [];
  }
  if (envelope === "compacted") {
    observe(window,native("checkpoint",object(payload.latest_token_usage_record) ?? {},clock,usage,payload));
    return [];
  }
  if (envelope !== "event_msg" || payload.type !== "token_count") return [];
  const { last, cumulative, includesReasoning } = usageFacts(payload);
  const wire = policy.codex_usage(session,clock,usage.provider,usage.model,usage.turn,usage.forkedFrom,last,cumulative,includesReasoning);
  const lines = wire && emitLegacy ? [wire] : [];
  if (inherited && usage.turn && inherited.session === usage.forkedFrom && emitLegacy) {
    const former = inherited.usage;
    const receipt = policy.codex_usage(inherited.session,clock,former.provider,former.model,former.turn,former.forkedFrom,
      last,cumulative,includesReasoning);
    const retraction = policy.codex_usage_retraction(receipt,inherited.session,session,clock);
    if (retraction) lines.push(retraction);
  }
  const ledger = total(object(payload.info)?.total_token_usage);
  // Token-count envelopes without usage are status observations, with no ledger row.
  if (wire && ledger) {
    observe(window,{$:"Observation",kind:"legacy",session,response:"",clock,ledger,
      model:usage.model,provider:usage.provider,turn:usage.turn,counters:last,wire,reasoning:includesReasoning});
  }
  if (wire && ledger && emitNative && window.at(-2)?.kind === "native") {
    const charge = policy.codex_provider_usage(session,wireList(window.toReversed()));
    if (charge) lines.push(charge);
  }
  if (wire && ledger && emitNative && window.length === 7 && window[3].kind === "checkpoint") {
    const compaction = policy.codex_compaction(session,wireList(window));
    if (compaction) lines.push(compaction);
  }
  return lines;
}
