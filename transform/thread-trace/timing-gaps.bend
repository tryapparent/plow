import Base
import ../activity-spans.bend as S
import ../runtime/pair.bend as P

type TimingGap is Data:
  TimingGap{reason: String, count: Nat}

type TimingGaps is Data:
  TimingGaps{total: Nat, reasons: Map<&2,TimingGap>}

def empty() -> TimingGaps:
  TimingGaps{0n,Map.new(&2,TimingGap)}

def increment_gap(entry: Map<&2,TimingGap> & TimingGap, +reason: String) -> Map<&2,TimingGap>:
  match entry:
    case (table, TimingGap{_,count}):
      Map.set(&2,TimingGap,table,reason,TimingGap{reason,Nat.add(count,1n)})

def count(gaps: TimingGaps, +reason: String) -> TimingGaps:
  match gaps reason:
    case _ "": gaps
    case TimingGaps{total,reasons} _:
      TimingGaps{Nat.add(total,1n),increment_gap(Map.get(TimingGap,TimingGap{"",0n},reasons,reason),reason)}

def expected_missing(kind: String, status: String, start: Nat, end: Nat) -> Bool:
  match kind:
    case "github_actions_attempt":
      +terminal = List.contains(~String,~String.eq,["completed","success","failure",
        "cancelled","skipped","neutral","timed_out","action_required","startup_failure","stale"],status)
      Bool.and(terminal,Nat.is_eq(end,0n))
    case "github_actions_job":
      Bool.and(String.eq(status,"skipped"),Bool.and(Nat.is_eq(start,0n),Nat.is_eq(end,0n)))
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
