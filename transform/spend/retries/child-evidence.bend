import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../../runtime/json.bend as W
import ../../overview/activity-input.bend as Clocks
import ../../native/input.bend as I
import ../../native/output.bend as O

type Attempt is Data:
  Attempt{repo: String, run: String, number: String, head: String}

type Revision is Data:
  Revision{label: String, outcome: String, started: Nat, completed: Nat, observed: Nat, event: String, locator: V.Json, tie: String}

type Slot is Data:
  Absent{}
  Retained{job: String, step: Nat, revision: Revision, label: String, started: Nat, completed: Nat}
  Conflicting{}

def canonical_decimal(parsed: Maybe<&2,Nat>, text: String) -> Bool:
  match parsed:
    case Some{+n}: Bool.and(Nat.is_gt(n,0n),String.eq(text,Nat.show(n)))
    case None{}: False{}

def decimal(+text: String) -> Bool:
  canonical_decimal(Nat.read(text),text)

def identity_bool(value: Bool) -> Bool:
  value

def scoped(+row: W.Value, target: Attempt) -> Bool:
  match target:
    case Attempt{repo,run,number,head}:
      List.all(~&2,~Bool,~identity_bool,[
        String.eq(W.field(row,"repository"),repo),String.eq(W.field(row,"runId"),run),
        String.eq(W.field(row,"attempt"),number),String.eq(W.field(row,"headSha"),head),
        String.eq(W.prefer(W.field(row,"host"),"github.com"),"github.com"),
        String.eq(W.field(row,"status"),"completed")])

def compatible_clock(+a: Nat, +b: Nat) -> Bool:
  Bool.or(Nat.is_eq(a,b),Nat.is_eq(Nat.min(a,b),0n))

def compatible_label(+a: String, +b: String) -> Bool:
  Bool.or(String.eq(a,b),Bool.or(String.is_empty(a),String.is_empty(b)))

def label_claim(+label: String, step: Nat) -> String:
  Bool.pick(String,Bool.and(Nat.is_eq(step,0n),String.eq(label,"Other jobs")),"",label)

def count(known: Bool) -> Nat:
  Bool.pick(Nat,known,1n,0n)

def richness(label: String, started: Nat, completed: Nat) -> Nat:
  Nat.add(count(W.named(label)),Nat.add(count(Nat.is_gt(started,0n)),count(Nat.is_gt(completed,0n))))

def prefer(+a: Revision, +b: Revision, +step: Nat) -> Bool:
  match a b:
    case Revision{al,_,as,ac,+ao,_,_,at} Revision{bl,_,bs,bc,+bo,_,_,bt}:
      +ar = richness(label_claim(al,step),as,ac)
      +br = richness(label_claim(bl,step),bs,bc)
      Bool.pick(Bool,Nat.is_eq(ar,br),
        Bool.pick(Bool,Nat.is_eq(ao,bo),String.is_lt(at,bt),Nat.is_gt(ao,bo)),Nat.is_gt(ar,br))

def conclusion(value: Revision) -> String:
  match value:
    case Revision{_,outcome,_,_,_,_,_,_}: outcome

def update(job: String, +step: Nat, +previous: Revision, +next: Revision, +label: String, +started: Nat, +completed: Nat) -> Slot:
  match next:
    case Revision{+candidate,+outcome,+start,+end,observed,event,reference,tie}:
      +known_label = label_claim(label,step)
      +compatible = Bool.and(String.eq(outcome,conclusion(previous)),Bool.and(compatible_label(known_label,label_claim(candidate,step)),
        Bool.and(compatible_clock(started,start),compatible_clock(completed,end))))
      +value : Revision = Revision{candidate,outcome,start,end,observed,event,reference,tie}
      Bool.pick(Slot,compatible,Retained{job,step,Bool.pick(Revision,prefer(value,previous,step),value,previous),
        W.prefer(known_label,W.prefer(candidate,label)),Nat.max(started,start),Nat.max(completed,end)},Conflicting{})

def merge(prior: Slot, job: String, step: Nat, next: Revision) -> Slot:
  match prior next:
    case Absent{} Revision{+label,outcome,+start,+end,observed,event,reference,tie}:
      Retained{job,step,Revision{label,outcome,start,end,observed,event,reference,tie},label,start,end}
    case Retained{_,_,previous,label,start,end} next: update(job,step,previous,next,label,start,end)
    case _ _: Conflicting{}

def store(result: Map<&2,Slot> & Slot, key: String, job: String, step: Nat, next: Revision) -> Map<&2,Slot>:
  match result:
    case (slots,old): Map.set(&2,Slot,slots,key,merge(old,job,step,next))

def revision(+record: W.Value, +ref: V.Json, label: String) -> Revision:
  Revision{label,W.field(record,"conclusion"),Clocks.clock(record,"startedMs"),Clocks.clock(record,"completedMs"),
    Clocks.clock(record,"observedMs"),W.field(record,"eventId"),ref,J.print(ref)}

def has_locator(+ref: W.Value, +row: W.Value) -> Bool:
  Bool.and(String.eq(W.field(W.at(ref,"labels"),"plow_source"),"github_history"),
    Bool.and(W.named(W.field(row,"eventId")),Bool.and(W.named(W.field(ref,"timestampNs")),
      Nat.is_eq(String.length(W.field(ref,"lineSha256")),64n))))

type Inventory is Data:
  Inventory{jobs: Map<&2,Slot>, steps: Map<&2,Map<&2,Slot>>, counts: Map<&2,Bool>}

def empty() -> Inventory:
  Inventory{Map.new(&2,Slot),Map.new(&2,Map<&2,Slot>),Map.new(&2,Bool)}

def add_step(result: Map<&2,Map<&2,Slot>> & Map<&2,Slot>, +job: String, +number: Nat, value: Revision) -> Map<&2,Map<&2,Slot>>:
  match result:
    case (all,table):
      +key = Nat.show(number)
      Map.set(&2,Map<&2,Slot>,all,job,store(Map.get(Slot,Absent{},table,key),key,job,number,value))

def retain(kind: String, +job: String, +record: W.Value, ref: V.Json, receipt: String, +inventory: Inventory) -> Inventory:
  match kind inventory:
    case "github_actions_attempt" Inventory{jobs,steps,counts}:
      +verified = Bool.and(String.eq(W.field(record,"eventId"),receipt),W.flag(record,"jobsComplete"))
      +size = Nat.show(Clocks.clock(record,"jobCount"))
      Inventory{jobs,steps,Bool.pick(Map<&2,Bool>,verified,Map.set(&2,Bool,counts,size,True{}),counts)}
    case "github_actions_job" Inventory{jobs,steps,counts}:
      +next = revision(record,ref,W.field(record,"jobName"))
      Inventory{store(Map.get(Slot,Absent{},jobs,job),job,job,0n,next),steps,counts}
    case "github_actions_step" Inventory{jobs,steps,counts}:
      +number = Clocks.clock(record,"stepNumber")
      +next = revision(record,ref,W.field(record,"stepName"))
      +updated = add_step(Map.get(Map<&2,Slot>,Map.new(&2,Slot),steps,job),job,number,next)
      Inventory{jobs,Bool.pick(Map<&2,Map<&2,Slot>>,Nat.is_gt(number,0n),updated,steps),counts}
    case _ inventory: inventory

def candidate(+row: V.Json, scope: Attempt, receipt: String, +inventory: Inventory) -> Inventory:
  +ref = J.get(row,"reference")
  +record = I.wire(4n,J.get(row,"record"))
  +kind = W.field(record,"kind")
  +job = W.field(record,"jobId")
  +valid = Bool.and(scoped(record,scope),Bool.and(has_locator(I.wire(5n,ref),record),
    Bool.or(String.eq(kind,"github_actions_attempt"),Bool.and(decimal(job),W.named(W.field(record,"conclusion"))))))
  Bool.pick(Inventory,valid,retain(kind,job,record,ref,receipt,inventory),inventory)

def read(rows: List<&2,V.Json>, +scope: Attempt, +receipt: String, +inventory: Inventory) -> Inventory:
  match rows:
    case []: inventory
    case row <> rest: read(rest,scope,receipt,candidate(row,scope,receipt,inventory))

def clock(+value: Nat) -> V.Json:
  Bool.pick(V.Json,Nat.is_gt(value,0n),O.number(value),V.JNull{})

def child(job: String, step: V.Json, value: Revision) -> V.Json:
  match value:
    case Revision{label,outcome,started,completed,observed,event,reference,_}:
      J.obj([("jobId",J.str(job)),("stepNumber",step),("label",J.str(label)),("conclusion",J.str(outcome)),
        ("startedMs",clock(started)),("completedMs",clock(completed)),("observedMs",clock(observed)),
        ("eventId",J.str(event)),("reference",reference)])

type Children is Data:
  Children{jobs: Nat, conflicts: Nat, rows: List<&2,V.Json>}

def steps(rows: List<&2,Slot>, state: Children) -> Children:
  match rows state:
    case [] state: state
    case Retained{job,number,row,_,_,_} <> rest Children{n,c,result}:
      steps(rest,Children{n,c,child(job,O.number(number),row) <> result})
    case Conflicting{} <> rest Children{n,c,result}:
      steps(rest,Children{n,Nat.add(c,1n),result})
    case _ <> rest state: steps(rest,state)

def lookup_steps(found: Map<&2,Map<&2,Slot>> & Map<&2,Slot>) -> Map<&2,Slot>:
  match found:
    case (_,rows): rows

def jobs(rows: List<&2,Slot>, +all: Map<&2,Map<&2,Slot>>, state: Children) -> Children:
  match rows state:
    case [] state: state
    case Retained{+job,_,row,_,_,_} <> rest Children{n,c,result}:
      jobs(rest,all,steps(Map.values(&2,Slot,lookup_steps(Map.get(Map<&2,Slot>,Map.new(&2,Slot),all,job))),
        Children{Nat.add(n,1n),c,child(job,V.JNull{},row) <> result}))
    case Conflicting{} <> rest Children{n,c,result}:
      jobs(rest,all,Children{n,Nat.add(c,1n),result})
    case _ <> rest state: jobs(rest,all,state)

def found_count(found: Map<&2,Bool> & Bool) -> Bool:
  match found:
    case (_,known): known

def identity_json(value: V.Json) -> V.Json:
  value

def result(+run: V.Json, +partial: Bool, +counts: Map<&2,Bool>, rows: Children) -> V.Json:
  match rows:
    case Children{+n,+conflicts,children}:
      +one_count = Nat.is_eq(Map.size(&2,Bool,counts),1n)
      +has_all = found_count(Map.get(Bool,False{},counts,Nat.show(n)))
      +complete = Bool.and(Bool.and(one_count,has_all),Bool.and(Bool.not(partial),Nat.is_eq(conflicts,0n)))
      J.obj([("repository",J.get(run,"repository")),("host",J.str("github.com")),
        ("runId",J.get(run,"runId")),("headSha",J.get(run,"headSha")),("attempt",J.get(J.get(run,"failed"),"attempt")),
        ("scanPartial",J.bool(partial)),("jobInventoryComplete",J.bool(complete)),
        ("conflictingChildren",O.number(conflicts)),("children",O.array(~V.Json,~identity_json,children))])

def pack(run: V.Json, partial: Bool, inventory: Inventory) -> V.Json:
  match inventory:
    case Inventory{job_map,step_map,counts}:
      result(run,partial,counts,jobs(Map.values(&2,Slot,job_map),step_map,Children{0n,0n,[]}))

def publication(+run: V.Json, rows: List<&2,V.Json>, partial: Bool) -> V.Json:
  +meta = I.wire(6n,run)
  +failed = W.at(meta,"failed")
  scope : Attempt = Attempt{W.field(meta,"repository"),W.field(meta,"runId"),Nat.show(Clocks.clock(failed,"attempt")),W.field(meta,"headSha")}
  pack(run,partial,read(rows,scope,W.field(failed,"receipt"),empty()))

def report(runs: List<&2,V.Json>, +rows: List<&2,V.Json>, +partial: Bool) -> List<&2,V.Json>:
  match runs:
    case []: []
    case run <> rest: publication(run,rows,partial) <> report(rest,rows,partial)
