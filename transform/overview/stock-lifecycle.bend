import Base
import ../runtime/json.bend as W
import ./activity-input.bend as I

type State is Data:
  State{status: String, request: Nat, start: Nat, end: Nat, wait: Nat}

def past(+clock: Nat, observed: Nat) -> Nat:
  Bool.pick(Nat,Nat.is_le(clock,observed),clock,0n)

def clock(row: W.Value, key: String, at: Nat) -> Nat:
  past(I.clock(row,key),at)

def live_phase(status: String) -> String:
  match status:
    case "preparing": "starting"
    case "queued": "starting"
    case "starting": "starting"
    case "running": "running"
    case "waiting": "waiting"
    case _: ""

def displayed_phase(status: String) -> String:
  match status:
    case "idle": ""
    case "completed": ""
    case "interrupted": ""
    case "failed": ""
    case "cancelled": ""
    case "rolled_back": ""
    case _: W.prefer(live_phase(status),"unknown")

def wait_phase(kind: String) -> String:
  match kind:
    case "command": "waiting_for_approval"
    case "file-read": "waiting_for_approval"
    case "file-change": "waiting_for_approval"
    case "permission": "waiting_for_approval"
    case "user_input": "waiting_for_input"
    case "mcp-elicitation": "waiting_for_input"
    case "auth_refresh": "waiting"
    case "dynamic_tool_call": "waiting"
    case _: ""

def known_clock(+native: Nat, +display: Nat) -> Nat:
  +same = Nat.is_eq(native,display)
  +missing = Nat.is_eq(Nat.min(native,display),0n)
  Bool.pick(Nat,Bool.or(same,missing),Nat.max(native,display),0n)

def observation(+row: W.Value, +at: Nat) -> State:
  +active = W.field(row,"activeRunId")
  +latest = W.field(row,"latestRunId")
  +has_active = W.named(active)
  +bound = Bool.and(W.named(latest),Bool.or(Bool.not(has_active),String.eq(active,latest)))
  +displayed = displayed_phase(W.field(row,"status"))
  +running = live_phase(W.field(row,"activityRunStatus"))
  +base = Bool.pick(String,has_active,W.prefer(running,Bool.pick(String,bound,displayed,"unknown")),displayed)
  +request = Bool.pick(Nat,bound,clock(row,"latestRunRequestedMs",at),0n)
  +display_start = Bool.pick(Nat,bound,clock(row,"latestRunStartedMs",at),0n)
  +active_start = Bool.pick(Nat,has_active,clock(row,"activityRunStartedMs",at),0n)
  +start = known_clock(active_start,display_start)
  +end = Bool.pick(Nat,bound,clock(row,"latestRunCompletedMs",at),0n)
  +pending = W.at(row,"pendingRuntimeRequest")
  +wait = Bool.pick(String,W.flag(pending,"blocking"),wait_phase(W.field(pending,"kind")),"")
  +blocked = W.flag(row,"blockedOnThreadWait")
  +state = W.prefer(wait,Bool.pick(String,blocked,"waiting_on_thread",base))
  +wait_at = Bool.pick(Nat,W.named(wait),clock(pending,"createdMs",at),0n)
  +override = W.field(row,"settledOverride")
  +settled = clock(row,"settledAtMs",at)
  +archived = clock(row,"archivedAtMs",at)
  +explicit = String.eq(override,"settled")
  +previous = Nat.is_gt(settled,0n)
  +newer = Nat.is_lt(settled,Nat.max(wait_at,Nat.max(request,start)))
  +open = Bool.or(String.eq(override,"active"),Bool.and(previous,newer))
  +closed = Bool.and(Bool.or(explicit,previous),Bool.not(open))
  +status = Bool.pick(String,Bool.or(Nat.is_gt(archived,0n),closed),"",state)
  State{status,request,start,end,wait_at}
