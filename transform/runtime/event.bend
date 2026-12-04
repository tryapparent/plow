import Base
import ./json.bend as W
import ./classify.bend as C

type Reference is Data:
  Reference{version: Nat, plowSource: String, plowHour: String, timestampNs: String, lineSha256: String}

type Receipt is Data:
  Receipt{eventId: String, kind: String, reference: Maybe<&2, Reference>}

def receipt_key(receipt: Receipt) -> String:
  match receipt:
    case Receipt{id, kind, Some{Reference{_, source, hour, timestamp, digest}}}:
      String.concat([W.key_part(id), W.key_part(kind), W.key_part(source), W.key_part(hour), W.key_part(timestamp), digest])
    case Receipt{id, kind, None{}}: W.key(id, kind)

type CommandStages is Data:
  CommandStages{outline: String, operation: String}

def no_stages() -> CommandStages:
  CommandStages{"",""}

type ToolDetail is Data:
  ToolDetail{name: String, input: String, commandMatch: String, previewRevision: Nat, waitRequest: String, waitResult: String, waitPhase: String, operations: String,
    commandStages: CommandStages}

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

def scoped_session(+row: W.Value) -> String:
  +scope = W.field(row, "sourceScope")
  +session = W.field(row, "sessionId")
  Bool.pick(String, Bool.and(W.named(scope), W.named(session)), W.key(scope, session), "")

def observed(ref: Reference) -> Maybe<&2, Nat>:
  match ref:
    case Reference{_, _, _, +timestamp, _}:
      Nat.read(String.take(timestamp, Nat.sub(String.length(timestamp), 6n)))

def tool_receipt(source: String, session: String, +row: W.Value, +ref: Reference, +kind: String) -> Row:
  +clock = W.clock(row, "timestampMs")
  +ending = String.eq(kind, "end")
  make(source, session, W.field(row, "callId"), "", W.field(row, "eventId"), kind, Some{ref},
    W.fallback(clock, observed(ref)), Bool.pick(Maybe<&2, Nat>, ending, None{}, clock),
    Bool.pick(Maybe<&2, Nat>, ending, clock, None{}), None{}, "tool_envelope", "", C.Syntax{"", []}, ToolDetail{W.field(row, "toolName"), "", "", 0n, "", "", "", "", no_stages()})
