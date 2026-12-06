import Base
import ../../runtime/json.bend as W

def version(claim: Maybe<&2,Nat>) -> Nat:
  match claim:
    case Some{n}: n
    case None{}: 0n

def checked_identity(at: Maybe<&2,Nat>, schema: Maybe<&2,Nat>, +row: W.Value, +ref: W.Value) -> String:
  match at schema:
    case Some{1n+at} Some{1n}:
      +session = W.field(row,"sessionId")
      +event = W.field(row,"eventId")
      +call = W.field(row,"callId")
      +tool = W.field(row,"toolName")
      +clock = W.field(ref,"timestampNs")
      +preview = W.field(row,"toolInput")
      +valid = Bool.and(String.eq(W.field(row,"kind"),"function_call"),
        String.eq(W.field(W.at(ref,"labels"),"plow_source"),"codex_history"))
      +exact = Bool.and(W.named(W.field(ref,"lineSha256")),
        Bool.and(W.named(session),Bool.and(W.named(event),Bool.and(W.named(call),
          Bool.and(W.named(tool),Bool.and(W.named(clock),W.named(preview)))))))
      Bool.pick(String,Bool.and(valid,exact),String.concat([
        W.key_part(session),W.key_part(event),W.key_part(call),W.key_part(tool),
        W.key_part(Nat.show(Nat.add(at,1n))),W.key_part(clock),
        W.key(W.field(row,"turnId"),W.field(row,"nestedOperations"))]),"")
    case _ _: ""

def identity(+row: W.Value, +ref: W.Value) -> String:
  checked_identity(W.clock(row,"timestampMs"),W.clock(ref,"version"),row,ref)

def remember(found: Map<&2,Nat> & Nat, +key: String, revision: Nat) -> Map<&2,Nat>:
  match found:
    case (table,prior): Map.set(&2,Nat,table,key,Nat.max(prior,revision))

def index(rows: List<&2,W.InputRow>, +table: Map<&2,Nat>) -> Map<&2,Nat>:
  match rows:
    case []: table
    case W.InputRow{_,+envelope} <> rest:
      +row = W.at(envelope,"record")
      +revision = version(W.clock(row,"toolInputRevision"))
      +key = Bool.pick(String,Nat.is_gt(revision,0n),identity(row,W.at(envelope,"reference")),"")
      index(rest,Bool.pick(Map<&2,Nat>,W.named(key),
        remember(Map.get(Nat,0n,table,key),key,revision),table))

def older(found: Map<&2,Nat> & Nat, revision: Nat) -> Bool:
  match found:
    case (_,latest): Nat.is_lt(revision,latest)

def superseded(table: Map<&2,Nat>, +row: W.Value, ref: W.Value) -> Bool:
  older(Map.get(Nat,0n,table,identity(row,ref)),version(W.clock(row,"toolInputRevision")))
