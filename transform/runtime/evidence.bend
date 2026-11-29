import Base
import ./json.bend as W
import ./classify.bend as C

type Reference is Data:
  Reference{version: Nat, plowSource: String, plowHour: String, timestampNs: String, lineSha256: String}

type Receipt is Data:
  Receipt{eventId: String, kind: String, reference: Maybe<&2, Reference>}

type ToolDetail is Data:
  ToolDetail{name: String, input: String}

type InvocationEvent is Data:
  InvocationEvent{source: String, session: String, invocation: String, thread: String,
    receipt: Receipt, anchor: Maybe<&2, Nat>, start: Maybe<&2, Nat>, end: Maybe<&2, Nat>,
    reported: Maybe<&2, Nat>, clockKind: String, category: String, syntax: C.Syntax, tool: ToolDetail}

type Row is Data:
  EventRow{event: InvocationEvent}
  Activity{session: String, thread: String, first: Maybe<&2, Nat>, last: Maybe<&2, Nat>}
  Ignore{}
  Invalid{}

def make(+source: String, +session: String, +invocation: String, +thread: String, +id: String, +kind: String,
    +ref: Maybe<&2, Reference>, +anchor: Maybe<&2, Nat>, +start: Maybe<&2, Nat>, +end: Maybe<&2, Nat>,
    +reported: Maybe<&2, Nat>, +clockKind: String, +category: String, +syntax: C.Syntax, +tool: ToolDetail) -> Row:
  +identity = Bool.and(W.named(source), Bool.and(W.named(session), Bool.and(W.named(invocation), W.named(id))))
  Bool.pick(Row, identity, EventRow{InvocationEvent{source, session, invocation, thread, Receipt{id, kind, ref},
    anchor, start, end, reported, clockKind, category, syntax, tool}}, Invalid{})

def activity(+session: String, +thread: String, +first: Maybe<&2, Nat>, +last: Maybe<&2, Nat>) -> Row:
  Bool.pick(Row, W.named(thread), Activity{session, thread, W.fallback(first, last), W.fallback(last, first)}, Invalid{})

def clock_kind(tool: String) -> String:
  match tool:
    case "functions.exec": "tool_envelope"
    case "": ""
    case _: "invocation"

def normalized_event(+row: W.Value, +kind: String, session: String, thread: String, anchor: Maybe<&2, Nat>,
    start: Maybe<&2, Nat>, end: Maybe<&2, Nat>) -> Row:
  +tool = W.field(row, "tool")
  +category = C.receipt_category(tool, W.rows(W.at(row, "commandActions")))
  +reported = Bool.pick(Maybe<&2, Nat>, String.eq(kind, "end"), W.clock(row, "durationMs"), None{})
  make(W.field(row, "source"), session, W.field(row, "invocationId"), thread, W.field(row, "eventId"), kind,
    None{}, anchor, start, end, reported, clock_kind(tool), category, C.syntax(W.at(row, "syntax")), ToolDetail{"", ""})

def normalized_claim(+row: W.Value, kind: String, +ending: Bool, +clock: Maybe<&2, Nat>) -> Row:
  normalized_event(row, kind, W.field(row, "sessionId"), W.field(row, "threadId"),
    W.fallback(clock, W.clock(row, "observedMs")), Bool.pick(Maybe<&2, Nat>, ending, None{}, clock),
    Bool.pick(Maybe<&2, Nat>, ending, clock, None{}))

def normalized_kind(kind: String, +row: W.Value) -> Row:
  match kind:
    case "activity":
      +clock = W.clock(row, "atMs")
      activity(W.field(row, "sessionId"), W.field(row, "threadId"), clock, clock)
    case "start": normalized_claim(row, "start", False{}, W.clock(row, "atMs"))
    case "end": normalized_claim(row, "end", True{}, W.clock(row, "atMs"))
    case _: Invalid{}

def normalized(+row: W.Value) -> Row:
  normalized_kind(W.field(row, "kind"), row)

def bounded(+value: String, maximum: Nat) -> String:
  Bool.pick(String, Nat.is_le(String.length(value), maximum), value, "")

def codex_tool(request: Bool, +row: W.Value) -> ToolDetail:
  match request:
    case False{}: ToolDetail{"", ""}
    case True{}:
      +name = bounded(W.field(row, "toolName"), 128n)
      +input = Bool.pick(String, W.named(name), bounded(W.field(row, "toolInput"), 1024n), "")
      ToolDetail{name, input}

def codex_event(+row: W.Value, +kind: String, ref: Reference, +clock: Maybe<&2, Nat>) -> Row:
  +is_end = String.eq(kind, "end")
  make("codex_history", W.field(row, "sessionId"), W.field(row, "callId"), "", W.field(row, "eventId"), kind,
    Some{ref}, clock, Bool.pick(Maybe<&2, Nat>, is_end, None{}, clock), Bool.pick(Maybe<&2, Nat>, is_end, clock, None{}),
    None{}, "tool_envelope", "", C.Syntax{"", []}, codex_tool(Bool.not(is_end), row))

def t3_run(+row: W.Value) -> Row:
  +run = W.at(row, "run")
  +thread = W.field(run, "threadId")
  +requested = W.clock(run, "requestedMs")
  +started = W.clock(run, "startedMs")
  +completed = W.clock(run, "completedMs")
  activity(W.field(run, "sessionId"), thread, W.fallback(requested, started), W.fallback(completed, started))

def provider_receipt(+row: W.Value, +syntax: W.Value, +ref: Reference, +kind: String) -> Row:
  match ref:
    case Reference{_, _, _, _, +digest}:
      +item = W.at(row, "item")
      +thread = W.field(row, "threadId")
      +turn = W.field(row, "turnId")
      +start = W.clock(item, "startedAtMs")
      +end = Bool.pick(Maybe<&2, Nat>, String.eq(kind, "end"), W.clock(item, "completedAtMs"), None{})
      +clock = Bool.pick(Maybe<&2, Nat>, String.eq(kind, "end"), end, start)
      +anchor = W.fallback(clock, W.fallback(W.clock(row, "observedMs"), W.clock(row, "timestampMs")))
      +valid = Bool.and(String.eq(W.field(item, "type"), "commandExecution"), Bool.and(W.named(thread), W.named(turn)))
      Bool.pick(Row, valid, make("t3_file_actions", W.key(thread, turn), W.field(item, "id"), thread, digest, kind,
        Some{ref}, anchor, start, end, None{}, "invocation",
        C.receipt_category("", W.rows(W.at(item, "commandActions"))), C.syntax(syntax), ToolDetail{"", ""}), Invalid{})

def step_number(number: Maybe<&2,Nat>) -> String:
  match number:
    case Some{value}: Nat.show(value)
    case None{}: ""

def github_step(+row: W.Value, ref: Reference) -> Row:
  +repo = W.field(row,"repository")
  +run = W.field(row,"runId")
  +attempt = W.field(row,"attempt")
  +sha = W.field(row,"headSha")
  +job = W.field(row,"jobId")
  +number = W.clock(row,"stepNumber")
  +id = W.field(row,"eventId")
  +start = W.clock(row,"startedMs")
  +end = W.clock(row,"completedMs")
  +session = String.concat([W.key_part(repo),W.key_part(run),W.key_part(attempt),sha])
  make("github_history",session,W.key(job,step_number(number)),"",id,"step",Some{ref},
    W.fallback(W.clock(row,"timestampMs"),W.clock(row,"observedMs")),start,end,None{},"ci_step",
    C.category(W.field(row,"program"),W.field(row,"action")),C.Syntax{"",[]},ToolDetail{"",""})

def native_kind(source: String, kind: String, method: String, +row: W.Value, +syntax: W.Value, +ref: Reference) -> Row:
  match source kind method:
    case "codex_history" "function_call" _: codex_event(row, "start", ref, W.clock(row, "timestampMs"))
    case "codex_history" "function_call_output" _: codex_event(row, "end", ref, W.clock(row, "timestampMs"))
    case "t3" "t3_run" _: t3_run(row)
    case "t3_history" "t3_activity_run" _: t3_run(row)
    case "t3_file_actions" "t3_file_actions" "item/started": provider_receipt(row, syntax, ref, "start")
    case "t3_file_actions" "t3_file_actions" "item/completed": provider_receipt(row, syntax, ref, "end")
    case "codex_history" _ _: Ignore{}
    case "t3" _ _: Ignore{}
    case "t3_history" _ _: Ignore{}
    case "t3_file_actions" _ _: Ignore{}
    case "github_history" "github_actions_step" _: github_step(row,ref)
    case "github_history" _ _: Ignore{}
    case _ _ _: Invalid{}

def native(source: String, +row: W.Value, syntax: W.Value, ref: Reference) -> Row:
  native_kind(source, W.field(row, "kind"), W.field(row, "method"), row, syntax, ref)

def native_ref(version: Maybe<&2, Nat>, valid: Bool, +ref: Reference, +row: W.Value) -> Row:
  match version valid ref:
    case Some{1n} True{} Reference{_, +source, _, _, _}:
      native(source, W.at(row, "record"), W.at(row, "syntax"), ref)
    case _ _ _: Invalid{}

def decode_ref(ref: W.Value, +row: W.Value) -> Row:
  match ref:
    case W.NullValue{}: normalized(row)
    case +ref:
      +labels = W.at(ref, "labels")
      +source = W.field(labels, "plow_source")
      +hour = W.field(labels, "plow_hour")
      +timestamp = W.field(ref, "timestampNs")
      +digest = W.field(ref, "lineSha256")
      +ok = Bool.and(W.named(timestamp), W.named(digest))
      native_ref(W.clock(ref, "version"), ok, Reference{1n, source, hour, timestamp, digest}, row)

def decode(+row: W.Value) -> Row:
  decode_ref(W.at(row, "reference"), row)
