import Base
import ../activity-spans.bend as S
import ../runtime/json.bend as W

def value(input: Maybe<&2,Nat>) -> Nat:
  match input:
    case Some{at}: at
    case None{}: 0n

def clock(row: W.Value, label: String) -> Nat:
  value(W.clock(row,label))

def activity_run(+row: W.Value) -> S.Evidence:
  +run = W.at(row,"run")
  S.Evidence{"t3_history","run",W.field(row,"eventId"),W.field(row,"threadKey"),
    W.field(run,"id"),W.field(run,"sessionId"),"",W.field(run,"status"),clock(row,"timestampMs"),
    clock(row,"observedMs"),clock(row,"revisionMs"),clock(run,"requestedMs"),clock(run,"startedMs"),
    clock(run,"completedMs"),"","","","","",S.no_tool_evidence()}

def operation(+row: W.Value) -> S.Evidence:
  S.Evidence{"t3_history","operation",W.field(row,"eventId"),W.field(row,"threadId"),W.field(row,"t3RunId"),
    "",W.field(row,"operation"),"",clock(row,"timestampMs"),clock(row,"observedMs"),clock(row,"revisionMs"),
    0n,clock(row,"startedMs"),clock(row,"completedMs"),"","","","","",S.no_tool_evidence()}

def ci_job(+row: W.Value) -> S.Evidence:
  +observed = clock(row,"observedMs")
  S.Evidence{"github_history","github_actions_job",W.field(row,"eventId"),"",
    W.field(row,"runId"),"",W.field(row,"jobName"),W.field(row,"conclusion"),clock(row,"timestampMs"),observed,
    observed,clock(row,"createdMs"),clock(row,"startedMs"),clock(row,"completedMs"),
    W.field(row,"repository"),W.field(row,"attempt"),W.field(row,"headSha"),W.field(row,"jobId"),"",S.no_tool_evidence()}

def source(envelope: W.Value) -> String:
  W.field(W.at(W.at(envelope,"reference"),"labels"),"plow_source")

def version(envelope: W.Value) -> Nat:
  clock(W.at(envelope,"reference"),"version")

def source_row(source: String, kind: String, row: W.Value) -> Maybe<&2,S.Evidence>:
  match source kind:
    case "t3_history" "t3_activity_run": Some{activity_run(row)}
    case "t3_history" "operation": Some{operation(row)}
    case "github_history" "github_actions_job": Some{ci_job(row)}
    case _ _: None{}

def identity(row: S.Evidence) -> Bool:
  match row:
    case S.Evidence{_,"github_actions_job",id,_,run,_,_,_,_,_,_,_,_,_,repo,attempt,_,job,_,_}:
      Bool.and(W.named(id),Bool.and(W.named(repo),Bool.and(W.named(run),Bool.and(W.named(attempt),W.named(job)))))
    case S.Evidence{_,_,id,thread,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
      Bool.and(W.named(id),W.named(thread))

def admitted(row: S.Evidence, +cutoff: Nat) -> Maybe<&2,S.Evidence>:
  match row:
    case +row:
      match row:
        case S.Evidence{_,_,_,_,_,_,_,_,+at,+observed,_,_,_,_,_,_,_,_,_,_}:
          +observed_at = Bool.and(Nat.is_gt(observed,0n),Nat.is_le(observed,cutoff))
          +in_range = Bool.and(Nat.is_gt(at,0n),Nat.is_le(at,cutoff))
          Bool.pick(Maybe<&2,S.Evidence>,Bool.and(identity(row),Bool.and(observed_at,in_range)),Some{row},None{})

def maybe_admitted(row: Maybe<&2,S.Evidence>, cutoff: Nat) -> Maybe<&2,S.Evidence>:
  match row:
    case None{}: None{}
    case Some{item}: admitted(item,cutoff)

def decode(+envelope: W.Value, cutoff: Nat) -> Maybe<&2,S.Evidence>:
  +row = W.at(envelope,"record")
  Bool.pick(Maybe<&2,S.Evidence>,Nat.is_eq(version(envelope),1n),
    maybe_admitted(source_row(source(envelope),W.field(row,"kind"),row),cutoff),None{})

def append(item: Maybe<&2,S.Evidence>, out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match item:
    case None{}: out
    case Some{row}: row <> out

def rows(input: List<&2,W.InputRow>, +cutoff: Nat, +out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match input:
    case []: out
    case W.InputRow{_,raw} <> rest: rows(rest,cutoff,append(decode(raw,cutoff),out))
