import Base
import ../../activity-spans.bend as S
import ../../runtime/json.bend as W
import ../activity-input.bend as Input

def admitted(values: List<&2,W.Value>, +cutoff: Nat) -> Bool:
  match values:
    case []: False{}
    case W.ArrayValue{[seen,_]} <> rest:
      Bool.or(Nat.is_le(Input.value(W.nat(seen)),cutoff),admitted(rest,cutoff))
    case _ <> rest: admitted(rest,cutoff)

def observed_by(+row: W.Value, observations: List<&2,W.Value>, +cutoff: Nat) -> Bool:
  Bool.or(Nat.is_le(Input.clock(row,"observedMs"),cutoff),admitted(observations,cutoff))

def restamp(run: S.Evidence, seen: Nat, revision: Nat) -> S.Evidence:
  match run:
    case S.Evidence{source,kind,id,thread,key,session,group,status,stamp,_,_,first,start,end,repo,attempt,sha,job,tool,facts}:
      S.Evidence{source,kind,id,thread,key,session,group,status,stamp,seen,revision,first,start,end,repo,attempt,sha,job,tool,facts}

type Clocks is Data:
  Clocks{seen: Nat, revision: Nat}

type Revisions is Data:
  Revisions{latest: Maybe<&2,Clocks>, first: Maybe<&2,Clocks>}

def newer(running: Bool, +seen: Nat, +revision: Nat, latest: Maybe<&2,Clocks>) -> Maybe<&2,Clocks>:
  match latest:
    case None{}: Some{Clocks{seen,revision}}
    case Some{Clocks{+old_seen,+old_revision}}:
      +same = Bool.and(Nat.is_eq(revision,old_revision),
        Bool.or(Bool.not(running),Nat.is_ge(seen,old_seen)))
      Bool.pick(Maybe<&2,Clocks>,Bool.or(Nat.is_gt(revision,old_revision),same),
        Some{Clocks{seen,revision}},Some{Clocks{old_seen,old_revision}})

def first(+seen: Nat, +revision: Nat, previous: Maybe<&2,Clocks>) -> Maybe<&2,Clocks>:
  match previous:
    case None{}: Bool.pick(Maybe<&2,Clocks>,Nat.is_gt(seen,0n),Some{Clocks{seen,revision}},None{})
    case Some{Clocks{+old_seen,old_revision}}:
      Bool.pick(Maybe<&2,Clocks>,Bool.and(Nat.is_gt(seen,0n),Nat.is_lt(seen,old_seen)),
        Some{Clocks{seen,revision}},Some{Clocks{old_seen,old_revision}})

def admit(+seen: Nat, +revision: Nat, cutoff: Nat, running: Bool, +state: Revisions) -> Revisions:
  match state:
    case Revisions{+latest,+earliest}:
      Bool.pick(Revisions,Nat.is_le(seen,cutoff),
        Revisions{newer(running,seen,revision,latest),first(seen,revision,earliest)},Revisions{latest,earliest})

def fold(observations: List<&2,W.Value>, +cutoff: Nat, +running: Bool, state: Revisions) -> Revisions:
  match observations:
    case []: state
    case W.ArrayValue{[seen,revision]} <> rest:
      fold(rest,cutoff,running,admit(Input.value(W.nat(seen)),Input.value(W.nat(revision)),cutoff,running,state))
    case _ <> rest: fold(rest,cutoff,running,state)

def add(clocks: Maybe<&2,Clocks>, run: S.Evidence, tail: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match clocks:
    case Some{Clocks{seen,revision}}: restamp(run,seen,revision) <> tail
    case None{}: tail

def selected(versions: Revisions, +body: S.Evidence, tail: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match versions:
    case Revisions{latest,earliest}: add(latest,body,add(earliest,body,tail))

# The packed body is identical across observations. Selection needs the
# newest eligible revision and execution history needs the first dated witness.
def append(observations: List<&2,W.Value>, +run: S.Evidence, +cutoff: Nat, out: List<&2,S.Evidence>) -> List<&2,S.Evidence>:
  match run:
    case S.Evidence{src,kind,id,thread,key,session,group,+status,stamp,+seen,+revision,a,b,c,repo,attempt,head,job,tool,facts}:
      +running = String.eq(status,"running")
      +versions = fold(observations,cutoff,running,admit(seen,revision,cutoff,running,Revisions{None{},None{}}))
      selected(versions,S.Evidence{src,kind,id,thread,key,session,group,status,stamp,seen,revision,a,b,c,repo,attempt,head,job,tool,facts},out)
