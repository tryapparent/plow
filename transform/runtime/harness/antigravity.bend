import Base
import 0x5eb40ff91b54d04ca8d44189421891b9/f64.bend as F
import ../json.bend as W
import ../classify.bend as C
import ../event.bend as E

def integer_ms(+text: String) -> Maybe<&2, Nat>:
  +digits = Bool.pick(String, String.ends_with(text, ".0"), String.take(text, Nat.sub(String.length(text), 2n)), text)
  Nat.read(digits)

def rounded_ms(value: F.F64, scale: Maybe<&2, F.F64>, half: Maybe<&2, F.F64>) -> Maybe<&2, Nat>:
  match scale half:
    case Some{factor} Some{rounding}:
      integer_ms(F.F64.show(F.F64.floor(F.F64.add(F.F64.mul(value, factor), rounding))))
    case _ _: None{}

def seconds_to_ms(value: Maybe<&2, F.F64>) -> Maybe<&2, Nat>:
  match value:
    case Some{+seconds}:
      Bool.pick(Maybe<&2, Nat>, F.F64.is_ge(seconds, F.F64.zero()),
        rounded_ms(seconds, F.F64.read("1000"), F.F64.read("0.5")), None{})
    case None{}: None{}

def duration(value: W.Value) -> Maybe<&2, Nat>:
  match value:
    case W.NumericValue{text}: seconds_to_ms(F.F64.read(text))
    case _: None{}

def step(+row: W.Value, +ref: E.Reference, kind: String, +elapsed: Maybe<&2, Nat>, index: Maybe<&2, Nat>) -> E.Row:
  match index:
    case Some{value}:
      E.make("antigravity_history", E.scoped_session(row), Nat.show(value), "", W.field(row, "eventId"),
        kind, Some{ref}, E.observed(ref), None{}, None{}, elapsed, "reported_step", "", C.Syntax{"", []}, E.ToolDetail{W.field(row, "toolName"), "", "", 0n, "", "", "", "", E.no_stages()})
    case None{}: E.Invalid{}

def decode_step(kind: String, step_type: String, state: String, +row: W.Value, ref: E.Reference) -> E.Row:
  match kind step_type state:
    case "antigravity_step" "tool" "ACTIVE": step(row, ref, "start", None{}, W.clock(row, "stepIndex"))
    case "antigravity_step" "tool" "DONE":
      step(row, ref, "end", duration(W.at(row, "durationSeconds")), W.clock(row, "stepIndex"))
    case _ _ _: E.Ignore{}

def decode(kind: String, +row: W.Value, ref: E.Reference) -> E.Row:
  decode_step(kind, W.field(row, "stepType"), W.field(row, "state"), row, ref)
