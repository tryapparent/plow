import Base
import ../activity-spans.bend as S
import ../runtime/pair.bend as P
import ../thread-lifecycle.bend as Life

type TimingGap is Data:
  TimingGap{reason: String, count: Nat}

type GapBounds is Data:
  GapBounds{fromMs: Nat, toMs: Nat}

type Scope is Data:
  Scope{scope: String, repository: String, headSha: String}

type GapWindow is Data:
  GapWindow{fromMs: Nat, toMs: Nat, scope: Scope}

def windows(rows: List<&2,GapWindow>) -> List<&2,GapBounds>:
  match rows:
    case []: []
    case GapWindow{from,to,_} <> rest: GapBounds{from,to} <> windows(rest)

def origins(rows: List<&2,GapWindow>) -> List<&2,Scope>:
  match rows:
    case []: []
    case GapWindow{_,_,source} <> rest: source <> origins(rest)

type TimingGaps is Data:
  TimingGaps{total: Nat, reasons: Map<&2,TimingGap>, windows: List<&2,GapWindow>}

def empty() -> TimingGaps:
  TimingGaps{0n,Map.new(&2,TimingGap),[]}

def increment_gap(entry: Map<&2,TimingGap> & TimingGap, +reason: String) -> Map<&2,TimingGap>:
  match entry:
    case (table, TimingGap{_,count}):
      Map.set(&2,TimingGap,table,reason,TimingGap{reason,Nat.add(count,1n)})

def retain_window(total: Nat, window: GapWindow, windows: List<&2,GapWindow>) -> List<&2,GapWindow>:
  Bool.pick(List<&2,GapWindow>,Nat.is_lt(total,64n),window <> windows,[GapWindow{0n,0n,Scope{"unknown","",""}}])

def count(gaps: TimingGaps, +reason: String, window: GapWindow) -> TimingGaps:
  match gaps reason:
    case _ "": gaps
    case TimingGaps{+total,reasons,windows} _:
      TimingGaps{Nat.add(total,1n),increment_gap(Map.get(TimingGap,TimingGap{"",0n},reasons,reason),reason),
        retain_window(total,window,windows)}

def expected_missing(kind: String, status: String, start: Nat, end: Nat) -> Bool:
  match kind:
    case "github_actions_attempt":
      +terminal = List.contains(~String,~String.eq,["completed","success","failure",
        "cancelled","skipped","neutral","timed_out","action_required","startup_failure","stale"],status)
      Bool.and(terminal,Nat.is_eq(end,0n))
    case "github_actions_job":
      Bool.and(List.contains(~String,~String.eq,["skipped","prior_attempt_execution"],status),
        Bool.and(Nat.is_eq(start,0n),Nat.is_eq(end,0n)))
    case _: False{}

def row(row: S.Evidence, lo: Nat) -> String:
  match row:
    case S.Evidence{_,+kind,_,_,_,_,_,status,stamp,_,_,_,+a,+b,_,_,_,_,_,_}:
      +timed = List.contains(~String,~String.eq,
        ["run","operation","github_actions_attempt","github_actions_job","github_actions_step"],kind)
      +missing = Bool.or(Nat.is_eq(a,0n),Nat.is_eq(b,0n))
      +reason = Bool.pick(String,missing,"_missing_clock","_reversed_clocks")
      +invalid = Bool.and(Bool.or(missing,Nat.is_gt(a,b)),Bool.not(expected_missing(kind,status,a,b)))
      Bool.pick(String,Bool.and(Bool.and(timed,Nat.is_le(lo,stamp)),invalid),
        String.append(kind,reason),"")

def codex(conflict: Bool, start: P.Claim, end: P.Claim) -> String:
  match conflict start end:
    case True{} _ _: "codex_conflicting_receipts"
    case _ P.Disputed{} _: "codex_conflicting_clocks"
    case _ _ P.Disputed{}: "codex_conflicting_clocks"
    case _ P.Missing{} P.Missing{}: "codex_missing_clocks"
    case _ P.Missing{} _: "codex_missing_request"
    case _ _ P.Missing{}: "codex_missing_result"
    case _ P.Known{a} P.Known{b}: Bool.pick(String,Nat.is_gt(a,b),"codex_reversed_clocks","")

# A missing or disputed bound remains open. A record's observation time is
# neither an execution clock nor evidence that an open interval has ended.
def scope(kind: String, repository: String, head: String) -> Scope:
  Bool.pick(Scope,String.starts_with(kind,"github_actions_"),Scope{"github_actions",repository,head},Scope{"local","",""})

def bounds(start: Nat, end: Nat, source: Scope) -> GapWindow:
  match start end:
    case 0n end: GapWindow{0n,end,source}
    case start 0n: GapWindow{start,0n,source}
    case _ _: GapWindow{0n,0n,source}

def row_window(row: S.Evidence, cutoff: Nat) -> GapWindow:
  match row:
    case S.Evidence{"t3_history","run",_,_,_,_,_,"running",_,seen,_,_,+start,0n,_,_,_,_,_,_}:
      +through = Life.observed_prefix(start,seen,cutoff)
      GapWindow{Nat.max(start,through),0n,Scope{"local","",""}}
    case S.Evidence{_,kind,_,_,_,_,_,_,_,_,_,_,start,end,repository,_,head,_,_,_}:
      bounds(start,end,scope(kind,repository,head))

def codex_window(conflict: Bool, start: P.Claim, end: P.Claim) -> GapWindow:
  match conflict start end:
    case False{} P.Known{a} P.Missing{}: GapWindow{a,0n,Scope{"local","",""}}
    case False{} P.Missing{} P.Known{b}: GapWindow{0n,b,Scope{"local","",""}}
    case _ _ _: GapWindow{0n,0n,Scope{"local","",""}}

def add_row(gaps: TimingGaps, +evidence: S.Evidence, lo: Nat, cutoff: Nat) -> TimingGaps:
  count(gaps,row(evidence,lo),row_window(evidence,cutoff))

def add_codex(gaps: TimingGaps, +conflict: Bool, +start: P.Claim, +end: P.Claim) -> TimingGaps:
  count(gaps,codex(conflict,start,end),codex_window(conflict,start,end))
