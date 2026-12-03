import Base
import ../runtime/json.bend as W

type Step is Data:
  Step{number: String, name: String, conclusion: String, startedMs: Maybe<&2,Nat>, completedMs: Maybe<&2,Nat>, elapsedMs: Maybe<&2,Nat>,
    nativeCompileOutcome: Maybe<&2,String>, nativeCompileElapsedMs: Maybe<&2,Nat>}

type Job is Data:
  Job{id: String, name: String, conclusion: String, createdMs: Maybe<&2,Nat>, startedMs: Maybe<&2,Nat>,
    completedMs: Maybe<&2,Nat>, queueMs: Maybe<&2,Nat>, elapsedMs: Maybe<&2,Nat>, steps: List<&2,Step>}

def elapsed(start: Maybe<&2,Nat>, finish: Maybe<&2,Nat>) -> Maybe<&2,Nat>:
  match start finish:
    case Some{+a} Some{+b}:
      Bool.pick(Maybe<&2,Nat>,Bool.and(Nat.is_gt(a,0n),Nat.is_le(a,b)),Some{Nat.sub(b,a)},None{})
    case _ _: None{}

def bounded_clock(value: Maybe<&2,Nat>, cutoff: Nat) -> Maybe<&2,Nat>:
  match value:
    case Some{+at}:
      Bool.pick(Maybe<&2,Nat>,Bool.and(Nat.is_gt(at,0n),Nat.is_le(at,cutoff)),Some{at},None{})
    case _: None{}

def clock(row: W.Value, key: String, cutoff: Nat) -> Maybe<&2,Nat>:
  bounded_clock(W.clock(row,key),cutoff)

def native_outcome(value: String, elapsed_ms: Maybe<&2,Nat>) -> Maybe<&2,String>:
  match value elapsed_ms:
    case "cached" None{}: Some{"cached"}
    case "compiled" Some{ms}: Bool.pick(Maybe<&2,String>,Nat.is_gt(ms,0n),Some{"compiled"},None{})
    case _ _: None{}

def native_elapsed(outcome: Maybe<&2,String>, elapsed_ms: Maybe<&2,Nat>) -> Maybe<&2,Nat>:
  match outcome:
    case Some{"compiled"}: elapsed_ms
    case _: None{}

def steps(items: List<&2,W.Field>, +cutoff: Nat) -> List<&2,Step>:
  match items:
    case []: []
    case W.Field{id,+row} <> tail:
      +start = clock(row,"startedMs",cutoff)
      +end = clock(row,"completedMs",cutoff)
      +duration = W.clock(row,"nativeCompileElapsedMs")
      +outcome = native_outcome(W.field(row,"nativeCompileOutcome"),duration)
      Step{id,W.field(row,"name"),W.field(row,"conclusion"),start,end,elapsed(start,end),outcome,native_elapsed(outcome,duration)} <> steps(tail,cutoff)

def fields(row: W.Value) -> List<&2,W.Field>:
  match row:
    case W.ObjectValue{items}: items
    case _: []

def rows(items: List<&2,W.Field>, +cutoff: Nat) -> List<&2,Job>:
  match items:
    case []: []
    case W.Field{id,+row} <> tail:
      +created = clock(row,"createdMs",cutoff)
      +start = clock(row,"startedMs",cutoff)
      +end = clock(row,"completedMs",cutoff)
      Job{id,W.field(row,"name"),W.field(row,"conclusion"),created,start,end,
        elapsed(created,start),elapsed(start,end),steps(fields(W.at(row,"steps")),cutoff)} <> rows(tail,cutoff)

def inventory(row: W.Value, cutoff: Nat) -> Maybe<&2,List<&2,Job>>:
  match row:
    case W.ObjectValue{items}: Some{rows(items,cutoff)}
    case _: None{}

type Summary is Data:
  Summary{started: List<&2,String>, last: List<&2,String>}

def add_name(include: Bool, name: String, names: List<&2,String>) -> List<&2,String>:
  match include:
    case True{}: name <> names
    case False{}: names

def known(time: Maybe<&2,Nat>) -> Bool:
  match time:
    case Some{_}: True{}
    case None{}: False{}

def same_clock(a: Maybe<&2,Nat>, b: Maybe<&2,Nat>) -> Bool:
  match a b:
    case Some{x} Some{y}: Nat.is_eq(x,y)
    case _ _: False{}

def summarize(jobs: List<&2,Job>, +end: Maybe<&2,Nat>, summary: Summary) -> Summary:
  match jobs summary:
    case [] result: result
    case Job{_,+name,_,_,start,completed,_,_,_} <> tail Summary{started,last}:
      summarize(tail,end,Summary{add_name(known(start),name,started),add_name(same_clock(completed,end),name,last)})

def ordered(summary: Summary) -> Summary:
  match summary:
    case Summary{started,last}: Summary{List.sort(~String,~String.is_lt,started),List.sort(~String,~String.is_lt,last)}

def summary(jobs: Maybe<&2,List<&2,Job>>, end: Maybe<&2,Nat>) -> Maybe<&2,Summary>:
  match jobs:
    case Some{items}: Some{ordered(summarize(items,end,Summary{[],[]}))}
    case None{}: None{}
