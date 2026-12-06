import Base
import ../../runtime/json.bend as W

def key(session: String, at: Nat, digest: String) -> String:
  W.key(session,W.key(Nat.show(at),digest))

def remember(parent: String, digest: String, clock: Maybe<&2,Nat>, valid: Bool, table: Map<&2,Bool>) -> Map<&2,Bool>:
  match clock valid:
    case Some{1n+at} True{}: Map.set(&2,Bool,table,key(parent,Nat.add(at,1n),digest),True{})
    case _ _: table

def add(+row: W.Value, table: Map<&2,Bool>) -> Map<&2,Bool>:
  +parent = W.field(row,"sessionId")
  +child = W.field(row,"correctedSessionId")
  +digest = W.field(row,"retractedSha256")
  +correct = Bool.and(W.named(parent),Bool.and(W.named(child),Bool.not(String.eq(parent,child))))
  +valid = Bool.and(correct,Bool.and(Nat.is_eq(String.length(digest),64n),
    String.eq(W.field(row,"eventId"),String.append("codex-fork-retraction:",digest))))
  remember(parent,digest,W.clock(row,"timestampMs"),valid,table)

def remove_reset(clock: Maybe<&2,Nat>, reset: Maybe<&2,Nat>, session: String, +digest: String, event: String,
    table: Map<&2,Bool>) -> Map<&2,Bool>:
  match clock reset:
    case Some{1n+at} Some{+marker}:
      +valid = Bool.and(String.starts_with(event,"codex-compaction:"),
        Bool.and(Nat.is_eq(String.length(digest),64n),Nat.is_lt(Nat.add(at,1n),marker)))
      remember(session,digest,Some{marker},valid,table)
    case _ _: table

def include(source: String, version: Maybe<&2,Nat>, kind: String, +row: W.Value,
    table: Map<&2,Bool>) -> Map<&2,Bool>:
  match source version kind:
    case "codex_history" Some{1n} "token_count_retraction": add(row,table)
    case "codex_history" Some{1n} "token_count_compaction":
      remove_reset(W.clock(row,"timestampMs"),W.clock(row,"compactionResetMs"),W.field(row,"sessionId"),
        W.field(row,"retractedSha256"),W.field(row,"eventId"),table)
    case _ _ _: table

def index(rows: List<&2,W.InputRow>, table: Map<&2,Bool>) -> Map<&2,Bool>:
  match rows:
    case []: table
    case W.InputRow{_,+envelope} <> rest:
      +ref = W.at(envelope,"reference")
      +row = W.at(envelope,"record")
      index(rest,include(W.field(W.at(ref,"labels"),"plow_source"),W.clock(ref,"version"),
        W.field(row,"kind"),row,table))
