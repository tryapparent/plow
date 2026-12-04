import Base
import ./project.bend as P
import ./queue.bend as Queue
import ./github/evidence.bend as GitHub
import ./t3/policy/turn.bend as T
import ./t3/policy/history.bend as H
import ./t3/policy/thread.bend as Thread
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as J
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes

def ms(value: Nat) -> Bytes.Bytes & J.Val:
  P.clock_field("timestampMs",value)

def str(key: String,value: String) -> Bytes.Bytes & J.Val:
  P.text_field(key,value)

def num(key: String,+value: Nat) -> Bytes.Bytes & J.Val:
  (J.utf8(key),Bool.pick(J.Val,Nat.is_gt(value,0n),J.Num{J.utf8(Nat.show(value))},J.Null{}))

def or_zero(parsed: Maybe<&2,Nat>) -> Nat:
  match parsed:
    case Some{at}: at
    case None{}: 0n

def value(clock: String) -> Nat:
  or_zero(P.clock(clock))

def fresh_identity(scope: String, id: String) -> String:
  String.concat([scope,":",id])

def history_ref(thread: String, owner: String, inner: String, visibility: String, id: String) -> String:
  H.reference(thread,owner,inner,visibility,id)

def missing_runs(head: List<&2,String>, saved: List<&2,String>, current: List<&2,String>) -> List<&2,String>:
  H.missing(head,saved,current)

def history_runs(thread: String, owner: String, wanted: List<&2,String>, runs: List<&2,H.HistoricalRun>) -> List<&2,H.HistoricalRun>:
  H.exact(thread,owner,wanted,runs)

def repair_history(next: String, wanted: List<&2,String>) -> Bool:
  match wanted:
    case []: False{}
    case _ <> _: String.is_empty(next)

def run_history_gap(history: Bool, saturated: Bool) -> Bool:
  Bool.or(history,saturated)

def run_status(status: String) -> String:
  match status:
    case "idle": "idle"
    case "preparing": "preparing"
    case "queued": "queued"
    case "starting": "starting"
    case "waiting": "waiting"
    case "rolled_back": "rolled_back"
    case "pending": "pending"
    case "running": "running"
    case "completed": "completed"
    case "failed": "failed"
    case "cancelled": "cancelled"
    case "interrupted": "interrupted"
    case _: "unknown"

def terminal_trace(status: String) -> Bool:
  match status:
    case "completed": True{}
    case "failed": True{}
    case "cancelled": True{}
    case "interrupted": True{}
    case _: False{}

def trace_data(attempts: String, turns: String) -> T.TraceData:
  T.trace_data(attempts,turns)

def run(+scope: String,+thread: String,+id: String,owner: String,+status: String,requested: String,
    started: String,completed: String,updated: String,observed: String,+provider: String,refs: List<&2,P.T3Binding>,
    active: String,trace: T.TraceData) -> String:
  +r = value(requested)
  +s = value(started)
  +e = value(completed)
  +rev = value(updated)
  +seen = value(observed)
  +at = Nat.max(r,Nat.max(s,e))
  +session = P.chosen_run(P.binding(thread,provider,refs,P.Missing{}))
  +turn = Bool.pick(String,Bool.and(terminal_trace(status),Bool.and(Nat.is_gt(s,0n),Nat.is_le(s,e))),
    T.lookup(id,provider,session,active,trace),"")
  +valid = Bool.and(Bool.and(P.token(scope),H.stock_id(thread)),Bool.and(H.stock_id(id),String.eq(thread,owner)))
  +key = fresh_identity(scope,id)
  row : J.Val = J.Obj{[str("kind","t3_activity_run"),str("eventId",key),
    ms(Bool.pick(Nat,Nat.is_gt(at,0n),at,Nat.max(1n,rev))),num("revisionMs",rev),num("observedMs",seen),
    str("threadKey",fresh_identity(scope,thread)),
    (J.utf8("run"),J.Obj{[str("id",id),str("threadId",thread),str("sessionId",session),
      str("status",run_status(status)),num("requestedMs",r),num("startedMs",s),num("completedMs",e),str("codexTurnId",turn)]})]}
  Bool.pick(String,valid,P.render(row),"")

def operation_fields(empty: Bool,key: String,input: String, fields: List<&1,Bytes.Bytes & J.Val>) -> List<&1,Bytes.Bytes & J.Val>:
  match empty:
    case True{}: fields
    case False{}: str(key,input) <> fields

def operation(+scope: String,+thread: String,+id: String,owner: String,visibility: String,+run: String,kind: String,
    driver: String,strength: String,started: String,completed: String,updated: String,observed: String,
    +input: String,+fingerprint: String) -> String:
  +a = value(started)
  +b = value(completed)
  +rev = value(updated)
  +seen = value(observed)
  +strong = Bool.and(String.eq(driver,"codex"),String.eq(strength,"strong"))
  +local = Bool.and(String.eq(thread,owner),String.eq(visibility,"local"))
  +valid = Bool.and(Bool.and(P.token(scope),H.stock_id(thread)),Bool.and(H.stock_id(id),H.stock_id(run)))
  +eligible = Bool.and(Bool.and(strong,local),Bool.and(valid,String.eq(kind,"command_execution")))
  +at = Nat.max(a,b)
  row : J.Val = J.Obj{operation_fields(String.is_empty(fingerprint),"commandMatch",fingerprint,
    operation_fields(String.is_empty(input),"toolInput",input,[str("kind","operation"),
      str("eventId",fresh_identity(scope,id)),str("threadId",fresh_identity(scope,thread)),str("t3RunId",run),str("operation","command_execution"),
      ms(Bool.pick(Nat,Nat.is_gt(at,0n),at,Nat.max(1n,rev))),num("revisionMs",rev),num("observedMs",seen),num("startedMs",a),num("completedMs",b)]))}
  Bool.pick(String,eligible,P.render(row),"")

def trigger_kind(kind: String, actor: String, origin: String, scheduled: Bool, handoff: Bool) -> String:
  match kind actor origin scheduled handoff:
    case "user_message" _ _ True{} _: "t3_scheduled_trigger"
    case "user_message" "agent" "mcp" _ True{}: "t3_agent_handoff"
    case "user_message" "user" "web" _ _: "t3_human_input"
    case "user_message" "user" "mobile" _ _: "t3_human_input"
    case "notification" _ _ _ _: "t3_notification"
    case _ _ _ _ _: ""

def run_trigger(+scope: String,+thread: String,+id: String,owner: String,visibility: String,+run: String,
    kind: String,actor: String,origin: String,scheduled_task: String,+sender: String,
    started: String,updated: String,observed: String) -> String:
  +handoff = Bool.and(H.stock_id(sender),Bool.not(String.eq(thread,sender)))
  +label = trigger_kind(kind,actor,origin,H.stock_id(scheduled_task),handoff)
  +at = value(started)
  +local = Bool.and(String.eq(thread,owner),String.eq(visibility,"local"))
  +valid = Bool.and(Bool.and(P.token(scope),H.stock_id(thread)),Bool.and(H.stock_id(id),H.stock_id(run)))
  +known = Bool.and(Bool.not(String.is_empty(label)),Nat.is_gt(at,0n))
  row : J.Val = J.Obj{[str("kind",label),str("eventId",fresh_identity(scope,String.append("trigger:",id))),
    str("threadKey",fresh_identity(scope,thread)),str("t3RunId",run),ms(at),num("startedMs",at),
    num("revisionMs",value(updated)),num("observedMs",value(observed))]}
  Bool.pick(String,Bool.and(Bool.and(local,valid),known),P.render(row),"")

def page(+previous: String,+next: String,more: Bool) -> Bool:
  +valid = Bool.and(Bool.not(String.is_empty(next)),Bool.not(String.eq(previous,next)))
  Bool.pick(Bool,more,valid,String.is_empty(next))

def status(input: String) -> String:
  match input:
    case "working": "working"
    case "idle": "idle"
    case "retrying": "retrying"
    case "blocked": "blocked"
    case "complete": "complete"
    case _: "blocked"

def gap(input: String) -> String:
  match input:
    case "access": "access"
    case "source_unavailable": "source_unavailable"
    case "bounded_inventory": "bounded_inventory"
    case "incomplete_projection": "incomplete_projection"
    case "checkpoint_io": "checkpoint_io"
    case "unsupported_archive": "unsupported_archive"
    case "record_limit": "record_limit"
    case _: ""

def numeric(key: String,parsed: Maybe<&2,Nat>) -> Bytes.Bytes & J.Val:
  match parsed:
    case None{}: (J.utf8(key),J.Null{})
    case Some{at}: P.clock_field(key,at)

def measure(key: String,value: String) -> Bytes.Bytes & J.Val:
  numeric(key,Nat.read(value))

def scan_progress(scanned: Maybe<&2,Nat>,eligible: Maybe<&2,Nat>) -> String:
  match scanned eligible:
    case Some{done} Some{+total}:
      +tenths = Nat.div(Nat.mul(Nat.min(done,total),1000n),Nat.max(total,1n))
      Bool.pick(String,Nat.is_gt(total,0n),
        String.concat([Nat.show(Nat.div(tenths,10n)),".",Nat.show(Nat.mod(tenths,10n)),"%"]),"")
    case _ _: ""

def health(collector: String,+scope: String,lane: String,state: String,observed: String,last: String,newest: String,
    oldest: String,+scanned: String,+eligible: String,written: String,unit: String,reason: String) -> String:
  row : J.Val = J.Obj{[str("kind","collector_health"),P.clock_field("schemaVersion",1n),str("collector",collector),
    str("scope",scope),str("lane",lane),str("status",status(state)),num("observedMs",value(observed)),
    measure("lastSuccessMs",last),measure("newestSourceMs",newest),measure("oldestScannedMs",oldest),
    measure("scannedUnits",scanned),measure("eligibleUnits",eligible),measure("ingestedRecords",written),
    str("scanProgress",scan_progress(Nat.read(scanned),Nat.read(eligible))),
    str("unit",unit),str("gapCode",gap(reason))]}
  Bool.pick(String,P.token(scope),P.render(row),"")

def coverage(+scope: String, collector: String, lane: String, state: String, +observed: String, oldest: String, cutoff: String) -> String:
  +at = value(observed)
  +id = String.concat([scope,":",lane,":",observed])
  row : J.Val = J.Obj{[str("kind",collector),str("eventId",id),str("status",status(state)),
    ms(at),num("observedMs",at),num("oldestSourceMs",value(oldest)),num("cutoffMs",value(cutoff))]}
  Bool.pick(String,P.token(scope),P.render(row),"")

def inventory(items: List<&2,Queue.Target>) -> List<&2,Queue.Target>:
  Queue.inventory(items)

def backfill_inventory(items: List<&2,Queue.Target>) -> List<&2,Queue.Target>:
  Queue.backfill_inventory(items)

def continues_recent_replay(done: Bool, prior: Nat, next: Nat, updated: Nat, recent_after: Nat) -> Bool:
  Queue.continues_recent_replay(done,prior,next,updated,recent_after)

def repo_chars(input: String) -> Bool:
  match input:
    case SNil{}: True{}
    case SCon{+ch,tail}:
      +code = Char.to_u32(ch)
      +valid = Bool.or(U32.is_eq(code,47),Bool.or(U32.is_eq(code,46),P.token_chars(SCon{ch,SNil{}})))
      Bool.and(valid,repo_chars(tail))

def pr_link(+scope: String,+thread: String,host: String,+repo: String,+number: String,+origin: String,
    revision: String,observed: String,created: String) -> String:
  +owned = Bool.or(String.eq(origin,"created"),String.eq(origin,"agent"))
  +valid = Bool.and(Bool.and(P.token(scope),H.stock_id(thread)),Bool.and(owned,String.eq(host,"github.com")))
  +at = value(revision)
  +key = String.concat([scope,":",thread,":",repo,":",number])
  +started_thread = value(created)
  +created_clock = Bool.pick(Nat,Nat.is_le(started_thread,at),started_thread,0n)
  row : J.Val = J.Obj{[str("kind","t3_pr_link"),str("eventId",key),str("threadId",fresh_identity(scope,thread)),
    str("repository",String.to_lower(repo)),str("prNumber",number),str("linkSource",origin),ms(at),num("revisionMs",at),num("observedMs",value(observed)),
    num("threadCreatedMs",created_clock)]}
  Bool.pick(String,Bool.and(valid,Bool.and(repo_chars(repo),Bool.and(Nat.is_gt(value(number),0n),Nat.is_gt(at,0n)))),P.render(row),"")

def pr_watch(+scope: String,+thread: String,+id: String,owner: String,+run: String,run_owner: String,
    message_ref: String,requested: String,created: String,watch: String,kind: String,host: String,
    +repo: String,+number: String,+head: String,+outcome: String,+summary: String,observed: String) -> String:
  +at = value(created)
  +registered = value(watch)
  +checks = Bool.or(
    Bool.and(String.eq(outcome,"completed"),String.eq(summary,String.concat(["#",number,": checks passed"]))),
    Bool.and(String.eq(outcome,"failed"),String.eq(summary,String.concat(["#",number,": checks failed"]))))
  +identity = Bool.and(Bool.and(P.token(scope),H.stock_id(thread)),Bool.and(H.stock_id(id),H.stock_id(run)))
  +bound = Bool.and(Bool.and(String.eq(thread,owner),String.eq(thread,run_owner)),
    Bool.and(String.eq(id,message_ref),String.starts_with(id,"message:pr-watch:")))
  +clocks = Bool.and(Bool.and(Nat.is_gt(registered,0n),Nat.is_le(registered,at)),Nat.is_eq(at,value(requested)))
  +target = Bool.and(Bool.and(String.eq(host,"github.com"),String.eq(kind,"monitor")),
    Bool.and(GitHub.valid_repo(String.to_lower(repo)),Bool.and(GitHub.identifier(number),GitHub.sha(head))))
  row : J.Val = J.Obj{[str("kind","t3_pr_watch_result"),str("eventId",fresh_identity(scope,id)),
    str("threadKey",fresh_identity(scope,thread)),str("t3RunId",run),str("repository",String.to_lower(repo)),
    str("prNumber",number),str("headSha",head),str("status",Bool.pick(String,String.eq(outcome,"failed"),"failure","success")),
    ms(at),num("startedMs",at),num("createdMs",registered),
    num("revisionMs",at),num("observedMs",value(observed))]}
  Bool.pick(String,Bool.and(Bool.and(identity,bound),Bool.and(clocks,Bool.and(target,checks))),P.render(row),"")

def poll_priority(updated: Nat, +retry: Nat, +now: Nat) -> Nat:
  Bool.pick(Nat,Nat.is_gt(retry,0n),Nat.sub(now,retry),Nat.add(now,updated))


def thread_observation(scope: String,id: String,title: String,status: String,seen: String,revision: String,
    latest_id: String,requested: String,started: String,completed: String,active_id: String,activity: String,
    activity_started: String,blocked: String,request_type: String,request_at: String,blocking: String,
    archived: String,settled: String,override: String) -> String:
  Thread.project(scope,id,title,status,seen,revision,latest_id,requested,started,completed,active_id,
    activity,activity_started,blocked,request_type,request_at,blocking,archived,settled,override)

def thread_observation_admission(id: String,status: String,active_id: String,activity: String,blocked: String,
    kind: String,blocking: String,revision: String,seen: String) -> String:
  Thread.admission(id,status,active_id,activity,blocked,kind,blocking,revision,seen)

def thread_observation_coverage(scope: String,seen: String,scanned: String,candidates: String,emitted: String) -> String:
  Thread.coverage(scope,seen,scanned,candidates,emitted)
