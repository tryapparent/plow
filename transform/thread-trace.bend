import Base
import ./activity-spans.bend as S
import ./activity-ci.bend as CI
import ./critical-path/main.bend as Critical
import ./critical-path/ci-waits.bend as Waits
import ./critical-path/wait-targets.bend as Targets
import ./critical-path/wait-ci.bend as WaitCI
import ./thread-lifecycle.bend as Life
import ./thread-command-links.bend as Link
import ./thread-command-spans.bend as Command
import ./runtime/classify.bend as C
import ./runtime/evidence.bend as E
import ./runtime/json.bend as W
import ./runtime/pair.bend as P
import ./runtime/transform-v1.bend as V
import ./thread-trace/timing-gaps.bend as Gaps

type CommandStages is Data:
  CommandStages{spanId: String, outline: String}

type ThreadTrace is Data:
  ThreadTrace{threadKey: String, spans: List<&2, Link.Span>, gaps: Gaps.TimingGaps, commandStages: List<&2,CommandStages>}

type PublishedThread is Data:
  PublishedThread{threadKey: String, spans: List<&2,Link.Span>, unknown: Nat, criticalPath: List<&2,Critical.Interval>, timingGaps: List<&2,Gaps.TimingGap>,
    commandStages: List<&2,CommandStages>}

type PreparedRows is Data:
  PreparedRows{runs: List<&2,S.Evidence>, rows: List<&2,S.Evidence>, partial: Bool, ciPartial: Bool, context: Map<&2,List<&2,S.Evidence>>}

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
      +active = add(Link.Span{t3_key(run),"","Agent run",source,id,status,s,e,"","","","","","model_call"},lo,hi,tail)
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
      Bool.pick(List<&2,Link.Span>,within(s,e,lo,hi),
        Command.ci_step(command,Link.Span{key,parent,String.append("CI step ",step),source,id,status,s,e,url,"",input,"",C.ci_category(repo,session,group),"ci_execution"},tail),tail)
    case _: tail

def project(row: S.Evidence, lo: Nat, +hi: Nat, tail: List<&2,Link.Span>) -> List<&2,Link.Span>:
  match row:
    case S.Evidence{"t3_history","run",id,_,run,_,_,"running",_,seen,_,_,s,0n,_,_,_,_,_,_}:
      add(Link.Span{t3_key(run),"","Agent run · last seen running","t3_history",id,"running",s,Nat.min(seen,hi),
        "","","","","","running"},lo,hi,tail)
    case S.Evidence{source,kind,id,_,run,session,group,status,_,_,_,first,s,e,repo,attempt,sha,job,input,command}:
      project_kind(kind,source,id,run,session,group,status,first,s,e,repo,attempt,sha,job,input,command,lo,hi,tail)

def record_row(entry: Map<&2,ThreadTrace> & ThreadTrace, +row: S.Evidence, +lo: Nat, hi: Nat) -> Map<&2,ThreadTrace>:
  match entry:
    case (table, ThreadTrace{+key,spans,gaps,stages}):
      Map.set(&2,ThreadTrace,table,key,ThreadTrace{key,project(row,lo,hi,spans),Gaps.count(gaps,Gaps.row(row,lo)),stages})

def collect(rows: List<&2,S.Evidence>, +lo: Nat, +hi: Nat, +table: Map<&2,ThreadTrace>) -> Map<&2,ThreadTrace>:
  match rows:
    case []: table
    case +row <> rest:
      match row:
        case S.Evidence{_,_,_,+key,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
          collect(rest,lo,hi,Bool.pick(Map<&2,ThreadTrace>,named(key),
            record_row(Map.get(ThreadTrace,ThreadTrace{key,[],Gaps.empty(),[]},table,key),row,lo,hi),table))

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

def codex_span(+key: String, +session: String, +invocation: String, start: P.Claim, end: P.Claim, conflict: Bool,
    name_claim: P.TextClaim, +input_claim: P.Preview, match_claim: P.TextClaim, actions: P.TextClaim, request: P.TextClaim,
    rows: List<&2,S.Evidence>, +from: Nat, +to: Nat, entry: Map<&2,ThreadTrace> & ThreadTrace) -> Map<&2,ThreadTrace>:
  match start end conflict entry:
    case P.Known{+a} P.Known{+b} False{} Tuple{table, ThreadTrace{_,spans,gaps,+stages}}:
      +id = String.concat(["codex:",W.key(session,invocation)])
      +tool = P.text_value(name_claim)
      +has_tool = named(tool)
      +input = Bool.pick(String,has_tool,P.preview_value(input_claim),"")
      +outline = Bool.pick(String,has_tool,P.preview_stages(input_claim),"")
      +compound = named(outline)
      +placed = add(Link.codex_command(id,invocation,a,b,tool,input,outline,P.fingerprint_value(match_claim),
        P.text_value(actions),P.text_value(request),rows),from,to,spans)
      +attached = Bool.pick(List<&2,CommandStages>,Bool.and(compound,within(a,b,from,to)),CommandStages{id,outline} <> stages,stages)
      Map.set(&2,ThreadTrace,table,key,ThreadTrace{key,placed,Gaps.count(gaps,Gaps.codex(False{},P.Known{a},P.Known{b})),attached})
    case _ _ _ Tuple{table, ThreadTrace{_,spans,gaps,stages}}:
      Map.set(&2,ThreadTrace,table,key,ThreadTrace{key,spans,Gaps.count(gaps,Gaps.codex(conflict,start,end)),stages})

def codex_bound(found: Map<&2,Session> & Session, call: P.Call, from: Nat, to: Nat, out: Timelines) -> Timelines:
  match found call out:
    case Tuple{_, Session{P.AssertedText{+key},runs}} P.Call{P.Identity{_,session,invocation},_,_,_,_,a,b,_,conflict,_,_,name,input,match_claim,request,_,_,actions} Timelines{table,unlinked}:
      Timelines{codex_span(key,session,invocation,a,b,conflict,name,input,match_claim,actions,request,runs,from,to,
        Map.get(ThreadTrace,ThreadTrace{key,[],Gaps.empty(),[]},table,key)),unlinked}
    case _ _ Timelines{table,unlinked}: Timelines{table,Nat.add(unlinked,1n)}

def codex_call(+call: P.Call, owners: Map<&2,Session>, +from: Nat, +to: Nat, +out: Timelines) -> Timelines:
  match call:
    case P.Call{P.Identity{_,session,_},_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_}:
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

def project_context(row: S.Evidence, from: Nat, to: Nat, out: List<&2,Link.Span>) -> List<&2,Link.Span>:
  project(row,from,to,out)

def finish_thread(key: String, unknown: Nat, reasons: Map<&2,Gaps.TimingGap>, stages: List<&2,CommandStages>,
    value: Targets.WaitProjection, context: Map<&2,List<&2,S.Evidence>>, from: Nat, to: Nat) -> PublishedThread:
  match value:
    case Targets.WaitProjection{+trace,path}:
      +eligible = Waits.path_spans(Critical.eligible_spans(trace,[]))
      +extra = WaitCI.bindings(trace,context,Map.new(&2,WaitCI.Phase))
      PublishedThread{key,WaitCI.context_spans(~project_context,extra,from,to,trace),unknown,Critical.intervals(S.concat(~Link.Span,[path,eligible])),
        Map.values(&2,Gaps.TimingGap,reasons),stages}

def finalize(rows: List<&2,ThreadTrace>, +facts: Targets.WaitIndex, +context: Map<&2,List<&2,S.Evidence>>, +from: Nat, +to: Nat, +out: List<&2,PublishedThread>) -> List<&2,PublishedThread>:
  match rows:
    case []: List.reverse(&2,PublishedThread,out)
    case ThreadTrace{_,[],Gaps.TimingGaps{0n,_},_} <> rest: finalize(rest,facts,context,from,to,out)
    case ThreadTrace{key,spans,Gaps.TimingGaps{unknown,reasons},stages} <> rest:
      finalize(rest,facts,context,from,to,finish_thread(key,unknown,reasons,stages,Targets.project(Link.link(spans),facts),context,from,to) <> out)

def report(result: Timelines, facts: Targets.WaitIndex, +from: Nat, +to: Nat, partial: Bool, ci_partial: Bool, context: Map<&2,List<&2,S.Evidence>>) -> Publication:
  match result:
    case Timelines{table,unlinked}:
      Publication{1n,from,to,partial,ci_partial,unlinked,finalize(Map.values(&2,ThreadTrace,table),facts,context,from,to,[])}

def publication(prepared: PreparedRows, +calls: List<&2,P.Call>, +from: Nat, +to: Nat) -> Publication:
  match prepared:
    case PreparedRows{runs,rows,partial,ci_partial,context}:
      +result = codex_calls(calls,sessions(runs,Map.new(&2,Session)),from,to,Timelines{collect(rows,from,to,Map.new(&2,ThreadTrace)),0n})
      report(result,Targets.index(calls),from,to,partial,ci_partial,context)
