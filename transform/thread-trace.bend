import Base
import ./activity-spans.bend as S
import ./activity-ci.bend as CI
import ./critical-path/main.bend as Critical
import ./critical-path/ci-waits.bend as Waits
import ./thread-lifecycle.bend as Life
import ./thread-command-links.bend as Link
import ./thread-command-spans.bend as Command
import ./runtime/classify.bend as C
import ./runtime/evidence.bend as E
import ./runtime/json.bend as W
import ./runtime/pair.bend as P
import ./runtime/transform-v1.bend as V

type ThreadTrace is Data:
  ThreadTrace{threadKey: String, spans: List<&2, Link.Span>, unknown: Nat}

type PublishedThread is Data:
  PublishedThread{threadKey: String, spans: List<&2,Link.Span>, unknown: Nat, criticalPath: List<&2,Critical.Interval>}

type PreparedRows is Data:
  PreparedRows{runs: List<&2,S.Evidence>, rows: List<&2,S.Evidence>, partial: Bool, ciPartial: Bool}

type Publication is Data:
  Publication{version: Nat, windowStartMs: Nat, cutoffMs: Nat, partial: Bool, ciPartial: Bool,
    unlinkedCodex: Nat, threads: List<&2,PublishedThread>}

type Timelines is Data:
  Timelines{threads: Map<&2,ThreadTrace>, unlinked: Nat}

type Session is Data:
  Session{owner: P.TextClaim, runs: List<&2,S.Evidence>}

def named(value: String) -> Bool:
  Bool.not(String.is_empty(value))

def within(+a: Nat, +b: Nat, +lo: Nat, hi: Nat) -> Bool:
  Bool.and(Nat.is_gt(a,0n),Bool.and(Nat.is_le(a,b),Bool.and(Nat.is_le(lo,b),Nat.is_le(a,hi))))

def add(+span: Link.Span, from: Nat, to: Nat, +tail: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match span:
    case Link.Span{_,_,_,_,_,_,a,b,_,_,_,_,_,_}:
      Bool.pick(List<&2,Link.Span>,within(a,b,from,to),span <> tail,tail)

def t3_key(run: String) -> String:
  String.append("run:",run)

def ci_key(repo: String,run: String,attempt: String,sha: String) -> String:
  String.append("ci:",CI.key(repo,run,attempt,sha))

def ci_url(repo: String,run: String) -> String:
  String.concat(["https://github.com/",repo,"/actions/runs/",run])

def command_operation(command: S.ToolEvidence, source: String, +id: String, run: String, +name: String,
    status: String, +s: Nat, +e: Nat, input: String, lo: Nat, hi: Nat, +tail: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match command:
    case S.ToolEvidence{fingerprint,syntax}:
      +measured : Link.Span = Link.Span{String.append("operation:",id),t3_key(run),name,source,id,status,s,e,"","",input,fingerprint,"","command_execution"}
      Bool.pick(List<&2,Link.Span>,Bool.and(named(name),within(s,e,lo,hi)),Command.command(syntax,measured,tail),tail)

def project_kind(kind: String, +source: String, +id: String, +run: String, session: String, +group: String,
    +status: String, first: Nat, +s: Nat, +e: Nat, +repo: String, +attempt: String, sha: String, +job: String,
    +input: String, command: S.ToolEvidence, +lo: Nat, +hi: Nat, +tail: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match kind:
    case "run":
      +wait = add(Link.Span{String.append("admission:",id),"","T3 admission wait",source,id,"",first,s,"","","","","","admission_wait"},lo,hi,tail)
      +active = add(Link.Span{t3_key(run),"","Agent run",source,id,status,s,e,"","","","","","model_call"},lo,hi,wait)
      Bool.pick(List<&2,Link.Span>,Life.terminal(status),
        add(Link.Span{String.append("end:",id),"","Agent run ended",source,id,status,e,e,"","","","","",""},lo,hi,active),active)
    case "t3_human_input":
      add(Link.Span{String.append("input:",id),"","Human input",source,id,status,s,s,"","","","","",""},lo,hi,tail)
    case "t3_notification":
      add(Link.Span{String.append("notification:",id),"","T3 notification",source,id,status,s,s,"","","","","",""},lo,hi,tail)
    case "t3_scheduled_trigger":
      add(Link.Span{String.append("schedule:",id),"","Scheduled request",source,id,status,s,s,"","","","","",""},lo,hi,tail)
    case "t3_agent_handoff":
      add(Link.Span{String.append("handoff:",id),"","Agent handoff",source,id,status,s,s,"","","","","",""},lo,hi,tail)
    case "t3_inter_run":
      add(Link.Span{String.append("gap:",id),"",group,source,id,status,s,e,"","","","","",session},lo,hi,tail)
    case "t3_ci_wait":
      +url = String.concat(["https://github.com/",repo,"/pull/",group])
      +name = String.concat(["Waiting for CI · PR #",group])
      add(Link.Span{String.append("ci-wait:",id),"",name,source,id,status,s,e,url,"","","","","ci_wait"},lo,hi,tail)
    case "operation":
      command_operation(command,source,id,run,S.safe_operation(group),status,s,e,input,lo,hi,tail)
    case "github_actions_attempt":
      +key = ci_key(repo,run,attempt,sha)
      +url = String.concat([ci_url(repo,run),"/attempts/",attempt])
      +wait = add(Link.Span{String.append("queue:",key),input,"CI attempt queue",source,id,"",first,s,url,"","","","","ci_queue"},lo,hi,tail)
      +name = String.concat(["CI attempt ",attempt," · ",repo," #",run])
      add(Link.Span{key,input,name,source,id,status,s,e,url,"","","","","ci_execution"},lo,hi,wait)
    case "github_actions_job":
      +workflow = ci_key(repo,run,attempt,sha)
      +parent = Bool.pick(String,named(input),input,workflow)
      +key = String.concat([workflow,"/job/",job])
      +url = String.concat([ci_url(repo,run),"/job/",job])
      +wait = add(Link.Span{String.append("queue:",key),parent,"CI job queue",source,id,"",first,s,url,"","","","","ci_queue"},lo,hi,tail)
      +name = String.concat(["CI job · ",group," #",job])
      add(Link.Span{key,parent,name,source,id,status,s,e,url,"","","","","ci_execution"},lo,hi,wait)
    case "github_actions_step":
      +parent = String.concat([ci_key(repo,run,attempt,sha),"/job/",job])
      +step = Nat.show(first)
      +key = String.concat([parent,"/step/",step])
      +url = String.concat([ci_url(repo,run),"/job/",job,"#step:",step,":1"])
      +span : Link.Span = Link.Span{key,parent,String.append("CI step ",step),source,id,status,s,e,url,"",input,"",C.category(session,group),"ci_execution"}
      Bool.pick(List<&2,Link.Span>,within(s,e,lo,hi),Command.ci_step(command,span,tail),tail)
    case _: tail

def project(row: S.Evidence, lo: Nat, hi: Nat, tail: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match row:
    case S.Evidence{source,kind,id,_,run,session,group,status,_,_,_,first,s,e,repo,attempt,sha,job,input,command}:
      project_kind(kind,source,id,run,session,group,status,first,s,e,repo,attempt,sha,job,input,command,lo,hi,tail)

def missing(kind: String, a: Nat, +b: Nat) -> Bool:
  +timed = List.contains(~String,~String.eq,
    ["run","operation","github_actions_attempt","github_actions_job","github_actions_step"],kind)
  Bool.and(timed,Bool.not(within(a,b,0n,b)))

def timing_gap(row: S.Evidence, lo: Nat) -> Bool:
  match row:
    case S.Evidence{_,kind,_,_,_,_,_,_,stamp,_,_,_,a,b,_,_,_,_,_,_}:
      Bool.and(Nat.is_le(lo,stamp),missing(kind,a,b))

def record_row(entry: Map<&2,ThreadTrace> & ThreadTrace, +row: S.Evidence, +lo: Nat, hi: Nat) -> Map<&2,ThreadTrace>:
  match entry:
    case (table, ThreadTrace{+key,spans,unknown}):
      Map.set(&2,ThreadTrace,table,key,ThreadTrace{key,project(row,lo,hi,spans),V.increment(unknown,timing_gap(row,lo))})

def collect(rows: List<&2,S.Evidence>, +lo: Nat, +hi: Nat, +table: Map<&2,ThreadTrace>) -> Map<&2,ThreadTrace>:
  match rows:
    case []: table
    case +row <> rest:
      match row:
        case S.Evidence{_,_,_,+key,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
          collect(rest,lo,hi,Bool.pick(Map<&2,ThreadTrace>,named(key),
            record_row(Map.get(ThreadTrace,ThreadTrace{key,[],0n},table,key),row,lo,hi),table))

def record_session(found: Map<&2,Session> & Session, +session: String, thread: String, row: S.Evidence) -> Map<&2,Session>:
  match found:
    case (table, Session{prior,runs}):
      Map.set(&2,Session,table,session,Session{P.text_claim(prior,thread),row <> runs})

def sessions(rows: List<&2,S.Evidence>, +table: Map<&2,Session>) -> Map<&2,Session>:
  match rows:
    case []: table
    case +row <> rest:
      match row:
        case S.Evidence{_,_,_,+thread,_,+session,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
          sessions(rest,Bool.pick(Map<&2,Session>,Bool.and(named(thread),named(session)),
            record_session(Map.get(Session,Session{P.Absent{},[]},table,session),session,thread,row),table))

def parent_for(rows: List<&2,S.Evidence>, +a: Nat, +b: Nat, +prior: P.TextClaim) -> String:
  match rows:
    case []: P.text_value(prior)
    case S.Evidence{_,_,_,_,run,_,_,_,_,_,_,_,+s,+e,_,_,_,_,_,_} <> rest:
      +contains = Bool.and(S.valid(s,e),Bool.and(Nat.is_le(s,a),Nat.is_le(b,e)))
      parent_for(rest,a,b,Bool.pick(P.TextClaim,contains,P.text_claim(prior,t3_key(run)),prior))

def codex_row(label: C.CodexLabel, id: String, parent: String, invocation: String, a: Nat, b: Nat,
    +tool: String, +input: String, +fingerprint: String) -> Link.Span:
  match label:
    case C.CodexLabel{name,classification}:
      +activity = C.codex_activity(tool,input,fingerprint)
      +command = Bool.pick(String,String.eq(activity,"command_execution"),classification,"")
      Link.Span{id,parent,name,"codex_history",invocation,"",a,b,"",tool,input,fingerprint,command,activity}

def codex_span(+key: String, +session: String, +invocation: String, start: P.Claim, end: P.Claim, conflict: Bool,
    name_claim: P.TextClaim, input_claim: P.Preview, match_claim: P.TextClaim,
    rows: List<&2,S.Evidence>, from: Nat, to: Nat, entry: Map<&2,ThreadTrace> & ThreadTrace) -> Map<&2,ThreadTrace>:
  match start end conflict entry:
    case P.Known{+a} P.Known{+b} False{} Tuple{table, ThreadTrace{_,spans,unknown}}:
      +id = String.concat(["codex:",W.key(session,invocation)])
      +tool = P.text_value(name_claim)
      +input = Bool.pick(String,named(tool),P.preview_value(input_claim),"")
      +placed = add(codex_row(C.codex_call(tool,input),id,parent_for(rows,a,b,P.Absent{}),invocation,a,b,tool,input,
        P.fingerprint_value(match_claim)),from,to,spans)
      Map.set(&2,ThreadTrace,table,key,ThreadTrace{key,placed,V.increment(unknown,Nat.is_gt(a,b))})
    case _ _ _ Tuple{table, ThreadTrace{_,spans,unknown}}:
      Map.set(&2,ThreadTrace,table,key,ThreadTrace{key,spans,Nat.add(unknown,1n)})

def codex_bound(found: Map<&2,Session> & Session, call: P.Call, from: Nat, to: Nat, out: Timelines) -> Timelines:
  match found call out:
    case Tuple{_, Session{P.AssertedText{+key},runs}} P.Call{P.Identity{_,session,invocation},_,_,_,_,a,b,_,conflict,_,_,name,input,match_claim} Timelines{table,unlinked}:
      Timelines{codex_span(key,session,invocation,a,b,conflict,name,input,match_claim,runs,from,to,
        Map.get(ThreadTrace,ThreadTrace{key,[],0n},table,key)),unlinked}
    case _ _ Timelines{table,unlinked}: Timelines{table,Nat.add(unlinked,1n)}

def codex_call(+call: P.Call, owners: Map<&2,Session>, +from: Nat, +to: Nat, +out: Timelines) -> Timelines:
  match call:
    case P.Call{P.Identity{_,session,_},_,_,_,_,_,_,_,_,_,_,_,_,_}:
      Bool.pick(Timelines,V.visible(call,from,to),
        codex_bound(Map.get(Session,Session{P.Absent{},[]},owners,session),call,from,to,out),out)

def codex_calls(rows: List<&2,P.Call>, +owners: Map<&2,Session>, +from: Nat, +to: Nat, +out: Timelines) -> Timelines:
  match rows:
    case []: out
    case call <> rest: codex_calls(rest,owners,from,to,codex_call(call,owners,from,to,out))

def pair_codex(input: V.Input, from: Nat, to: Nat) -> List<&2,P.Call>:
  match input:
    case V.Input{rows,index,_,_,_,_}: P.calls(rows,index,from,to)

def empty_codex() -> V.Input:
  V.Input{[],Map.new(&2,P.TextClaim),Map.new(&2,P.TextClaim),Map.new(&2,Bool),Set.new(),Set.new()}

def waterfall_spans(spans: List<&2,Link.Span>, +out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match spans:
    case []: List.reverse(&2,Link.Span,out)
    case +span <> rest:
      match span:
        case Link.Span{id,parent,_,source,_,_,_,_,_,_,_,_,_,_}:
          +operation = String.starts_with(id,"operation:")
          +local = Bool.or(String.eq(source,"t3_history"),String.eq(source,"transform"))
          +ci_estimate = Bool.and(String.eq(source,"transform"),String.starts_with(parent,"ci:"))
          waterfall_spans(rest,Bool.pick(List<&2,Link.Span>,Bool.or(ci_estimate,Bool.and(operation,local)),out,span <> out))

def finalize(rows: List<&2,ThreadTrace>, +out: List<&2,PublishedThread>) -> List<&2,PublishedThread>:
  match rows:
    case []: List.reverse(&2,PublishedThread,out)
    case ThreadTrace{_,[],0n} <> rest: finalize(rest,out)
    case ThreadTrace{key,spans,unknown} <> rest:
      +linked = Link.link(spans)
      finalize(rest,PublishedThread{key,linked,unknown,Critical.intervals(Waits.path_spans(waterfall_spans(linked,[])))} <> out)

def report(result: Timelines, from: Nat, to: Nat, partial: Bool, ci_partial: Bool) -> Publication:
  match result:
    case Timelines{table,unlinked}:
      Publication{1n,from,to,partial,ci_partial,unlinked,finalize(Map.values(&2,ThreadTrace,table),[])}

def publication(prepared: PreparedRows, calls: List<&2,P.Call>, +from: Nat, +to: Nat) -> Publication:
  match prepared:
    case PreparedRows{runs,rows,partial,ci_partial}:
      +result = codex_calls(calls,sessions(runs,Map.new(&2,Session)),from,to,Timelines{collect(rows,from,to,Map.new(&2,ThreadTrace)),0n})
      report(result,from,to,partial,ci_partial)
