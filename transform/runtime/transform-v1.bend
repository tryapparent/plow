import Base
import ./json.bend as W
import ./event.bend as E
import ./evidence.bend as Evidence
import ./pair.bend as P
import ./rank.bend as R

type Coverage is Data:
  Coverage{activeThreadCount: Nat, executionCount: Nat, measuredExecutionCount: Nat, unknownTimingCount: Nat,
    unclassifiedExecutionCount: Nat, unattributedExecutionCount: Nat, invalidEvidenceCount: Nat,
    unplacedEvidenceCount: Nat, partial: Bool}

type Report is Data:
  Rejected{}
  Report{version: Nat, windowStartMs: Nat, cutoffMs: Nat, executions: List<&2, R.Execution>,
    rankings: List<&2, R.Ranking>, estimatedRankings: List<&2, R.Ranking>, coverage: Coverage}

type Input is Data:
  Input{events: List<&2, E.InvocationEvent>, index: Map<&2, P.TextClaim>, bindings: Map<&2, P.TextClaim>,
    active: Map<&2, Bool>, invalid: Set(), unplaced: Set()}

type Output is Data:
  Output{executions: List<&2, R.Execution>, measured: R.Totals, estimated: R.Totals, active: Map<&2, Bool>,
    count: Nat, known: Nat, unknown: Nat, unclassified: Nat, unattributed: Nat}

def mark_thread(+active: Map<&2, Bool>, thread: String, yes: Bool) -> Map<&2, Bool>:
  match yes:
    case True{}: Map.set(&2, Bool, active, thread, True{})
    case False{}: active

def named_thread(+active: Map<&2, Bool>, +thread: String, seen: Bool) -> Map<&2, Bool>:
  mark_thread(active, thread, Bool.and(W.named(thread), seen))

def update_binding(found: Map<&2, P.TextClaim> & P.TextClaim, session: String, thread: String) -> Map<&2, P.TextClaim>:
  match found:
    case (table, prior): Map.set(&2, P.TextClaim, table, session, P.text_claim(prior, thread))

def bind_session(+bindings: Map<&2, P.TextClaim>, +session: String, thread: String, yes: Bool) -> Map<&2, P.TextClaim>:
  match yes:
    case False{}: bindings
    case True{}:
      update_binding(Map.get(P.TextClaim, P.Absent{}, bindings, session), session, thread)

def bind(+bindings: Map<&2, P.TextClaim>, +session: String, +thread: String, +observed: Bool) -> Map<&2, P.TextClaim>:
  bind_session(bindings, session, thread, Bool.and(W.named(session), observed))

def add_gap(+gaps: Set(), key: String, yes: Bool) -> Set():
  match yes:
    case True{}: Set.add(gaps, key)
    case False{}: gaps

def add_activity(+inputs: Input, session: String, +thread: String, first: Maybe<&2, Nat>, last: Maybe<&2, Nat>,
    +from: Nat, +to: Nat, +key: String) -> Input:
  match inputs first last:
    case Input{events, index, bindings, active, invalid, unplaced} Some{+a} Some{+b}:
      +valid = Nat.is_le(a, b)
      +observed = Bool.and(valid, Nat.is_le(a, to))
      +in_range = Bool.and(observed, Nat.is_lt(from, b))
      Input{events, index, bind(bindings, session, thread, observed), named_thread(active, thread, in_range),
        invalid, add_gap(unplaced, key, Bool.not(valid))}
    case Input{events, index, bindings, active, invalid, unplaced} _ _:
      Input{events, index, bindings, active, invalid, Set.add(unplaced, key)}

def is_missing(at: Maybe<&2, Nat>) -> Bool:
  match at:
    case None{}: True{}
    case Some{_}: False{}

def include(+input: Input, result: E.Row, from: Nat, to: Nat, +key: String) -> Input:
  match input result:
    case _ E.Ignore{}: input
    case _ E.Activity{session, thread, first, last}: add_activity(input, session, thread, first, last, from, to, key)
    case Input{events, index, bindings, active, invalid, unplaced} E.Invalid{}:
      Input{events, index, bindings, active, Set.add(invalid, key), unplaced}
    case Input{events, index, bindings, active, invalid, unplaced}
         E.EventRow{+event}:
      match event:
        case E.InvocationEvent{_, _, _, _, _, +anchor, _, _, _, _, _, _}:
          Bool.pick(Input, P.as_of(anchor, to),
            Input{event <> events, P.index_event(event, index), bindings, active, invalid, add_gap(unplaced, P.event_key(event), is_missing(anchor))}, input)

def index_rows(rows: List<&2, W.InputRow>, +from: Nat, +to: Nat, +input: Input) -> Input:
  match rows:
    case []: input
    case W.InputRow{encoded, row} <> rest: index_rows(rest, from, to, include(input, Evidence.decode(row), from, to, encoded))

def pair_rows(events: List<&2, E.InvocationEvent>, +index: Map<&2, P.TextClaim>, +from: Nat, +to: Nat, +calls: Map<&2, P.Call>) -> Map<&2, P.Call>:
  match events:
    case []: calls
    case +row <> rest: pair_rows(rest, index, from, to, P.pair(calls, row, P.conflict(index, row), from, to))

def visible(call: P.Call, from: Nat, to: Nat) -> Bool:
  match call:
    case P.Call{_, _, _, _, _, start, end, _, _, observed, _}:
      Bool.or(observed, P.observation_window(P.clock_value(start), P.clock_value(end), from, to))

def string_value(value: Maybe<&2, String>) -> String:
  match value:
    case Some{text}: text
    case None{}: ""

def increment(count: Nat, yes: Bool) -> Nat:
  Nat.add(count, Bool.pick(Nat, yes, 1n, 0n))

def record(+out: Output, +item: R.Execution) -> Output:
  match out item:
    case Output{executions, measured, estimated, active, count, known, unknown, unclassified, unattributed}
         R.Execution{_, _, _, +thread, _, _, +full, window, +clock, _, +category, _, _, _, estimates}:
      +is_known = Bool.not(is_missing(full))
      +next_active = named_thread(active, string_value(thread), True{})
      +invocation = String.eq(string_value(clock), "invocation")
      +ranked = Bool.pick(Maybe<&2, Nat>, invocation, window, None{})
      Output{item <> executions, R.record(measured, category, ranked, thread), R.record_estimates(estimates, estimated, thread),
        next_active, Nat.add(count, 1n), increment(known, is_known), increment(unknown, Bool.not(is_known)),
        increment(unclassified, Bool.not(W.named(string_value(category)))),
        increment(unattributed, Bool.not(W.named(string_value(thread))))}

def found_binding(found: Map<&2, P.TextClaim> & P.TextClaim) -> P.TextClaim:
  match found:
    case (_, claim): claim

def provider_thread(+raw: P.TextClaim, bindings: Map<&2, P.TextClaim>) -> P.TextClaim:
  match raw:
    case P.AssertedText{session}:
      P.binding(found_binding(Map.get(P.TextClaim, P.Absent{}, bindings, session)), raw)
    case _: raw

def binding_for(source: String, session: String, +raw: P.TextClaim, bindings: Map<&2, P.TextClaim>) -> P.TextClaim:
  match source:
    case "codex_history": P.binding(raw, found_binding(Map.get(P.TextClaim, P.Absent{}, bindings, session)))
    case "t3_file_actions": provider_thread(raw, bindings)
    case _: raw

def record_visible(+call: P.Call, bindings: Map<&2, P.TextClaim>, from: Nat, to: Nat, +out: Output, yes: Bool) -> Output:
  match call yes:
    case _ False{}: out
    case P.Call{P.Identity{source, session, _}, thread, _, _, _, _, _, _, _, _, _} True{}:
      +binding = binding_for(source, session, thread, bindings)
      record(out, R.execution(call, binding, from, to))

def record_call(+call: P.Call, +bindings: Map<&2, P.TextClaim>, +from: Nat, +to: Nat, +out: Output) -> Output:
  record_visible(call, bindings, from, to, out, visible(call, from, to))

def collect(calls: List<&2, P.Call>, +bindings: Map<&2, P.TextClaim>, +from: Nat, +to: Nat, +out: Output) -> Output:
  match calls:
    case []: out
    case row <> rest: collect(rest, bindings, from, to, record_call(row, bindings, from, to, out))

def result(output: Output, +from: Nat, +to: Nat, +partial: Bool, +invalid: Nat, +unplaced: Nat) -> Report:
  match output:
    case Output{executions, measured, estimated, active, count, known, unknown, unclassified, unattributed}:
      +incomplete = Bool.or(partial, Bool.or(Nat.is_gt(invalid, 0n), Nat.is_gt(unplaced, 0n)))
      +coverage : Coverage = Coverage{Map.size(&2, Bool, active), count, known, unknown, unclassified, unattributed, invalid, unplaced, incomplete}
      Report{1n, from, to, List.reverse(&2, R.Execution, executions), R.ranking(measured), R.ranking(estimated), coverage}

def summarize(input: Input, +from: Nat, +to: Nat, partial: Bool) -> Report:
  match input:
    case Input{rows, index, bindings, active, invalid, unplaced}:
      +calls = pair_rows(rows, index, from, to, Map.new(&2, P.Call))
      +output = collect(Map.values(&2, P.Call, calls), bindings, from, to,
        Output{[], R.totals(), R.totals(), active, 0n, 0n, 0n, 0n, 0n})
      result(output, from, to, partial, Set.size(invalid), Set.size(unplaced))

def transform_window(+cutoff: Nat, partial: Bool, rows: List<&2, W.InputRow>, valid: Bool) -> Report:
  match valid:
    case False{}: Rejected{}
    case True{}:
      +from = Nat.sub(cutoff, 86400000n)
      +input = index_rows(rows, from, cutoff,
        Input{[], Map.new(&2, P.TextClaim), Map.new(&2, P.TextClaim), Map.new(&2, Bool), Set.new(), Set.new()})
      summarize(input, from, cutoff, partial)

def transform_checked(cutoff: Maybe<&2, Nat>, partial: Bool, rows: List<&2, W.InputRow>) -> Report:
  match cutoff:
    case None{}: Rejected{}
    case Some{+at}: transform_window(at, partial, rows, Nat.is_ge(at, 86400000n))

def transform_v1(cutoff: String, partial: Bool, rows: List<&2, W.InputRow>) -> Report:
  transform_checked(Nat.read(cutoff), partial, rows)
