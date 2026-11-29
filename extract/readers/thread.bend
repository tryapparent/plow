import Base
import ./project.bend as P
import ./history.bend as H
import 0x419ec39802735c4664960ab4b9d962e5/json.bend as J
import 0xec25e4adfb02e59e4b817801115988ee/bytes.bend as Bytes

def nullable(key: String,+text: String) -> Bytes.Bytes & J.Val:
  (J.utf8(key),Bool.pick(J.Val,String.is_empty(text),J.Null{},J.Str{J.utf8(text)}))

def flag(key: String,+value: String) -> Bytes.Bytes & J.Val:
  (J.utf8(key),Bool.pick(J.Val,String.eq(value,"true"),J.Flag{True{}},
    Bool.pick(J.Val,String.eq(value,"false"),J.Flag{False{}},J.Null{})))

def clock_field(key: String,parsed: Maybe<&2,Nat>) -> Bytes.Bytes & J.Val:
  match parsed:
    case Some{at}: P.clock_field(key,at)
    case None{}: (J.utf8(key),J.Null{})

def clock(key: String,value: String) -> Bytes.Bytes & J.Val:
  clock_field(key,P.clock(value))

def observed_value(parsed: Maybe<&2,Nat>) -> Nat:
  match parsed:
    case Some{at}: at
    case None{}: 0n

def known(+value: String, values: List<&2,String>) -> String:
  Bool.pick(String,List.contains(~String,~String.eq,values,value),value,"")

def has_marker(+lower: String,markers: List<&2,String>) -> Bool:
  match markers:
    case []: False{}
    case marker <> rest: Bool.or(String.contains(lower,marker),has_marker(lower,rest))

def title(+value: String) -> String:
  +lower = String.to_lower(value)
  +blocked = Bool.or(String.starts_with(lower,"sk-"),has_marker(lower,
    ["bearer ","authorization:","password","secret=","token=","api_key","api-key"," sk-","sk-ant-","sk-proj-","ghp_","gho_","github_pat_","-----begin "]))
  Bool.pick(String,Bool.and(Nat.is_le(String.length(value),256n),Bool.not(blocked)),value,"")

def run_status(status: String) -> String:
  known(status,["idle","preparing","queued","starting","running","waiting","completed","interrupted","failed","cancelled","rolled_back"])

def activity_status(status: String) -> String:
  known(status,["preparing","starting","running","waiting"])

def request_kind(kind: String) -> String:
  known(kind,["command","file-read","file-change","mcp-elicitation","permission","dynamic_tool_call","user_input","auth_refresh"])

def identity(key: String,+id: String) -> Bytes.Bytes & J.Val:
  nullable(key,Bool.pick(String,H.stock_id(id),id,""))

def request(kind: String, at: String, blocking: String) -> Bytes.Bytes & J.Val:
  +native = request_kind(kind)
  (J.utf8("pendingRuntimeRequest"),Bool.pick(J.Val,String.is_empty(native),J.Null{},
    J.Obj{[nullable("kind",native),clock("createdMs",at),flag("blocking",blocking)]}))

def within(+revision: Nat,+seen: Nat) -> Bool:
  Bool.and(Nat.is_gt(revision,0n),Bool.and(Nat.is_le(revision,seen),Nat.is_le(Nat.sub(seen,revision),300000n)))

def admission(id: String,status: String,active_id: String,activity: String,blocked: String,
    kind: String,blocking: String,revision: String,seen: String) -> String:
  +live_status = known(status,["preparing","queued","starting","running","waiting"])
  +live_run = Bool.or(H.stock_id(active_id),Bool.or(Bool.not(String.is_empty(live_status)),Bool.not(String.is_empty(activity_status(activity)))))
  +pending = Bool.and(Bool.not(String.is_empty(request_kind(kind))),Bool.not(String.eq(blocking,"false")))
  +live = Bool.or(live_run,Bool.or(String.eq(blocked,"true"),pending))
  +recent = within(observed_value(P.clock(revision)),observed_value(P.clock(seen)))
  Bool.pick(String,H.stock_id(id),Bool.pick(String,live,"active",Bool.pick(String,recent,"recent","")),"")

def project(+scope: String,+id: String,name: String,status: String,+seen: String,revision: String,
    latest_id: String,requested: String,started: String,completed: String,active_id: String,activity: String,
    activity_started: String,blocked: String,request_type: String,request_at: String,blocking: String,
    archived: String,settled: String,override: String) -> String:
  +at = observed_value(P.clock(seen))
  +key = String.concat([scope,":",id])
  +id_valid = Bool.and(P.token(scope),H.stock_id(id))
  row : J.Val = J.Obj{[P.text_field("kind","t3_thread_observation"),P.clock_field("schemaVersion",2n),
    P.text_field("eventId",String.concat([key,":shell:",seen])),P.text_field("threadKey",key),P.text_field("threadId",id),
    nullable("title",title(name)),nullable("status",run_status(status)),
    P.clock_field("observedMs",at),P.clock_field("timestampMs",at),clock("sourceRevisionMs",revision),
    identity("latestRunId",latest_id),clock("latestRunRequestedMs",requested),
    clock("latestRunStartedMs",started),clock("latestRunCompletedMs",completed),
    identity("activeRunId",active_id),nullable("activityRunStatus",activity_status(activity)),
    clock("activityRunStartedMs",activity_started),flag("blockedOnThreadWait",blocked),
    request(request_type,request_at,blocking),clock("archivedAtMs",archived),
    clock("settledAtMs",settled),nullable("settledOverride",known(override,["settled","active"]))]}
  Bool.pick(String,Bool.and(id_valid,Nat.is_gt(at,0n)),P.render(row),"")

def coverage(+scope: String,+seen: String,scanned: String,candidates: String,emitted: String) -> String:
  +at = observed_value(P.clock(seen))
  +candidate_count = observed_value(P.clock(candidates))
  +emitted_count = observed_value(P.clock(emitted))
  row : J.Val = J.Obj{[P.text_field("kind","t3_thread_observation_coverage"),P.clock_field("schemaVersion",2n),
    P.text_field("eventId",String.concat([scope,":shell-coverage:",seen])),P.text_field("scope",scope),
    P.clock_field("observedMs",at),P.clock_field("timestampMs",at),P.clock_field("scannedCount",observed_value(P.clock(scanned))),
    P.clock_field("candidateCount",candidate_count),P.clock_field("emittedCount",emitted_count),
    (J.utf8("partial"),J.Flag{Nat.is_gt(candidate_count,emitted_count)})]}
  Bool.pick(String,Bool.and(P.token(scope),Nat.is_gt(at,0n)),P.render(row),"")
