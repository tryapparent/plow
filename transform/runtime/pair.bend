import Base
import ./json.bend as W
import ./event.bend as E
import ./classify.bend as C
import ../activity-spans.bend as S

type Claim is Data:
  Missing{}
  Known{value: Nat}
  Disputed{}

type TextClaim is Data:
  Absent{}
  AssertedText{value: String}
  Clash{}

type Preview is Data:
  Preview{revision: Nat, claim: TextClaim, commandStages: TextClaim, compoundOperation: TextClaim}

type Plan is Data:
  NoPlan{}
  Plan{facts: C.Syntax, signature: String}
  PlanClash{}

type Identity is Data:
  Identity{source: String, sessionId: String, invocationId: String}

type Call is Data:
  Call{id: Identity, thread: TextClaim, clockKind: TextClaim, category: TextClaim, plan: Plan,
    start: Claim, end: Claim, reported: Claim, eventConflict: Bool, visible: Bool, receipts: Map<&2, E.Receipt>,
    toolName: TextClaim, toolInput: Preview, commandMatch: TextClaim, waitRequest: TextClaim, waitResult: TextClaim, waitPhase: TextClaim, operations: TextClaim}

def claim(+previous: Claim, +next: Maybe<&2, Nat>) -> Claim:
  match previous next:
    case Disputed{} _: Disputed{}
    case _ None{}: previous
    case Missing{} Some{value}: Known{value}
    case Known{x} Some{+y}: Bool.pick(Claim, Nat.is_eq(x, y), Known{y}, Disputed{})

def endpoint(previous: Claim, +next: Maybe<&2, Nat>, +conflict: Bool) -> Claim:
  match next:
    case Some{_}: Bool.pick(Claim, conflict, Disputed{}, claim(previous, next))
    case None{}: previous

def text_claim(+previous: TextClaim, +next: String) -> TextClaim:
  match previous next:
    case Clash{} _: Clash{}
    case _ "": previous
    case Absent{} _: AssertedText{next}
    case AssertedText{x} _: Bool.pick(TextClaim, String.eq(x, next), AssertedText{next}, Clash{})

def text_value(claim: TextClaim) -> String:
  match claim:
    case AssertedText{value}: value
    case _: ""

def preview_claim(previous: Preview, +revision: Nat, +input: String, stages: E.CommandStages) -> Preview:
  match previous input stages:
    case _ "" _: previous
    case Preview{+prior,+claim,+outline,+operation} _ E.CommandStages{+next_outline,+next_operation}:
      Bool.pick(Preview,Nat.is_lt(prior,revision),
        Preview{revision,AssertedText{input},text_claim(Absent{},next_outline),text_claim(Absent{},next_operation)},
        Bool.pick(Preview,Nat.is_eq(prior,revision),
          Preview{prior,text_claim(claim,input),text_claim(outline,next_outline),text_claim(operation,next_operation)},
          Preview{prior,claim,outline,operation}))

def preview_value(preview: Preview) -> String:
  match preview:
    case Preview{_,claim,_,_}: text_value(claim)

def preview_stages(preview: Preview) -> String:
  match preview:
    case Preview{_,AssertedText{_},stages,_}: text_value(stages)
    case _: ""

def preview_operation(preview: Preview) -> String:
  match preview:
    case Preview{_,AssertedText{_},Clash{},_}: ""
    case Preview{_,AssertedText{_},_,operation}: text_value(operation)
    case _: ""

def fingerprint_value(claim: TextClaim) -> String:
  match claim:
    case Clash{}: "!"
    case _: text_value(claim)

def binding(+explicit: TextClaim, +other: TextClaim) -> TextClaim:
  match explicit:
    case Absent{}: other
    case _: explicit

def plan(+previous: Plan, +next: C.Syntax) -> Plan:
  match previous next:
    case PlanClash{} _: PlanClash{}
    case _ C.Syntax{"", []}: previous
    case NoPlan{} _: Plan{next, C.syntax_key(next)}
    case Plan{_, seen} _:
      +key = C.syntax_key(next)
      Bool.pick(Plan, String.eq(key, seen), Plan{next, key}, PlanClash{})

def observation_window(first: Maybe<&2, Nat>, last: Maybe<&2, Nat>, +from: Nat, +to: Nat) -> Bool:
  match first last:
    case Some{+a} Some{+b}: Bool.and(Nat.is_lt(from, b), Bool.and(Nat.is_le(a, to), Nat.is_le(a, b)))
    case _ _: False{}

def in_window(+at: Maybe<&2, Nat>, +from: Nat, +to: Nat) -> Bool:
  observation_window(at, at, from, to)

def as_of(at: Maybe<&2, Nat>, to: Nat) -> Bool:
  match at:
    case Some{x}: Nat.is_le(x, to)
    case None{}: True{}

def source_clock(+at: Maybe<&2, Nat>, to: Nat) -> Maybe<&2, Nat>:
  Bool.pick(Maybe<&2, Nat>, as_of(at, to), at, None{})

def clock_key(at: Maybe<&2, Nat>) -> String:
  match at:
    case Some{x}: W.key_part(Nat.show(x))
    case None{}: "0:"

def signature(event: E.InvocationEvent) -> String:
  match event:
    case E.InvocationEvent{_, session, invocation, _, E.Receipt{_, kind, _}, _, start, end, reported, _, _, _, _}:
      String.concat([W.key_part(session), W.key_part(invocation), W.key_part(kind),
        clock_key(start), clock_key(end), clock_key(reported)])

def event_key(event: E.InvocationEvent) -> String:
  match event:
    case E.InvocationEvent{source, _, _, _, E.Receipt{id, _, _}, _, _, _, _, _, _, _, _}: W.key(String.reverse(id), source)

def update_index(found: Map<&2, TextClaim> & TextClaim, key: String, value: String) -> Map<&2, TextClaim>:
  match found:
    case (index, Absent{}): Map.set(&2, TextClaim, index, key, text_claim(Absent{}, value))
    case (index, previous): Map.put(&2, TextClaim, index, key, text_claim(previous, value))

def index_event(+event: E.InvocationEvent, table: Map<&2, TextClaim>) -> Map<&2, TextClaim>:
  +key = event_key(event)
  update_index(Map.get(TextClaim, Absent{}, table, key), key, signature(event))

def text_conflict(found: Map<&2, TextClaim> & TextClaim) -> Bool:
  match found:
    case (_, AssertedText{_}): False{}
    case _: True{}

def conflict(table: Map<&2, TextClaim>, event: E.InvocationEvent) -> Bool:
  text_conflict(Map.get(TextClaim, Absent{}, table, event_key(event)))

def invocation_key(+id: Identity) -> String:
  match id:
    case Identity{source, session, invocation}: String.concat([W.key_part(source), W.key_part(session), invocation])

def empty(id: Identity) -> Call:
  Call{id, Absent{}, Absent{}, Absent{}, NoPlan{}, Missing{}, Missing{}, Missing{},
    False{}, False{}, Map.new(&2, E.Receipt), Absent{}, Preview{0n,Absent{},Absent{},Absent{}}, Absent{}, Absent{}, Absent{}, Absent{}, Absent{}}

# A later projection can identify the reviewed command for the same invocation.
# Two different specific claims still conflict.
def wait_extension(+old: String, +next: String) -> Bool:
  Bool.or(W.parallel_extension(old,next),Bool.and(String.eq(old,"command"),String.starts_with(next,"command|")))

def wait_claim(prior: TextClaim, +next: String) -> TextClaim:
  match prior:
    case AssertedText{+old}:
      Bool.pick(TextClaim,wait_extension(old,next),AssertedText{next},
        Bool.pick(TextClaim,wait_extension(next,old),AssertedText{old},text_claim(AssertedText{old},next)))
    case _: text_claim(prior,next)

def observe(+prior: Call, +event: E.InvocationEvent, +conflict: Bool, +from: Nat, +to: Nat) -> Call:
  match prior event:
    case Call{key, thread, clock, category, facts, began, ended, duration, collided, visible, receipts, tool_name, tool_input, command_match, request, result, phase, operations}
         E.InvocationEvent{_, _, _, owner, +ref, at, start, end, reported, kind, label, syntax, E.ToolDetail{name, input, fingerprint, revision, request_value, result_value, phase_value, operation_values, stages}}:
      Call{key, text_claim(thread, owner), text_claim(clock, kind), text_claim(category, label), plan(facts, syntax),
        endpoint(began, source_clock(start, to), conflict), endpoint(ended, source_clock(end, to), conflict),
        endpoint(duration, reported, conflict), Bool.or(collided, conflict), Bool.or(visible, in_window(at, from, to)),
        Map.set(&2, E.Receipt, receipts, E.receipt_key(ref), ref), text_claim(tool_name, name), preview_claim(tool_input, revision, input, stages), text_claim(command_match, fingerprint),
        wait_claim(request,request_value),text_claim(result,result_value),text_claim(phase,phase_value),text_claim(operations,operation_values)}

type PairEvent is Data:
  PairEvent{event: E.InvocationEvent, conflict: Bool}

type Invocation is Data:
  Invocation{id: Identity, evidence: List<&2, PairEvent>}

type CellBoundary is Data:
  CellBoundary{firstOutput: Nat, yielded: Claim, handle: TextClaim}

def add_evidence(found: Map<&2, Invocation> & Invocation, key: String, event: PairEvent) -> Map<&2, Invocation>:
  match found:
    case (table, Invocation{id, []}):
      Map.set(&2, Invocation, table, key, Invocation{id, [event]})
    case (table, Invocation{id, prior}):
      Map.put(&2, Invocation, table, key, Invocation{id, event <> prior})

def group_event(table: Map<&2, Invocation>, +event: E.InvocationEvent, index: Map<&2, TextClaim>) -> Map<&2, Invocation>:
  match event:
    case E.InvocationEvent{source, session, invocation, _, _, _, _, _, _, _, _, _, _}:
      +id : Identity = Identity{source, session, invocation}
      +key = invocation_key(id)
      add_evidence(Map.get(Invocation, Invocation{id, []}, table, key), key, PairEvent{event, conflict(index, event)})

def group(events: List<&2, E.InvocationEvent>, +index: Map<&2, TextClaim>, table: Map<&2, Invocation>) -> Map<&2, Invocation>:
  match events:
    case []: table
    case event <> rest: group(rest, index, group_event(table, event, index))

def fold_invocation(events: List<&2, PairEvent>, call: Call, +from: Nat, +to: Nat) -> Call:
  match events:
    case []: call
    case PairEvent{event, conflict} <> rest:
      fold_invocation(rest, observe(call, event, conflict, from, to), from, to)

def cell_boundary(events: List<&2,PairEvent>, +cutoff: Nat, +boundary: CellBoundary) -> CellBoundary:
  match events boundary:
    case [] _: boundary
    case PairEvent{E.InvocationEvent{_,_,_,_,_,_,_,Some{+at},_,_,_,_,E.ToolDetail{_,_,_,_,_,+handle,_,_,_}},False{}} <> rest
         CellBoundary{first,yielded,seen}:
      +visible = Nat.is_le(at,cutoff)
      +cell = Bool.and(visible,String.starts_with(handle,"cell|"))
      +next = Bool.pick(CellBoundary,visible,CellBoundary{Nat.min(first,at),
        claim(yielded,Bool.pick(Maybe<&2,Nat>,cell,Some{at},None{})),
        text_claim(seen,Bool.pick(String,cell,handle,""))},boundary)
      cell_boundary(rest,cutoff,next)
    case _ <> rest _: cell_boundary(rest,cutoff,boundary)

def use_cell_boundary(+call: Call, boundary: CellBoundary) -> Call:
  match call boundary:
    case Call{id,thread,clock,category,facts,Known{+start},Disputed{},duration,False{},visible,receipts,name,input,match_claim,request,_,phase,operations}
         CellBoundary{first,Known{+at},AssertedText{handle}}:
      +valid = Bool.and(Nat.is_le(start,at),Nat.is_eq(first,at))
      paired : Call = Call{id,thread,clock,category,facts,Known{start},Known{at},duration,False{},visible,receipts,name,input,match_claim,request,AssertedText{handle},phase,operations}
      Bool.pick(Call,valid,paired,call)
    case _ _: call

def pair_invocation(+call: Call, events: List<&2,PairEvent>, +cutoff: Nat) -> Call:
  match call:
    case Call{Identity{"codex_history",_,_},_,_,_,_,Known{_},Disputed{},_,False{},_,_,name,_,_,AssertedText{request},_,_,_}:
      +exec = C.tool_leaf(text_value(name))
      +observer = Bool.and(String.eq(exec,"exec"),Bool.or(String.starts_with(request,"process|"),String.starts_with(request,"processes|")))
      Bool.pick(Call,observer,use_cell_boundary(call,cell_boundary(events,cutoff,CellBoundary{cutoff,Missing{},Absent{}})),call)
    case _: call

def pair_batch(groups: List<&2, Invocation>, +from: Nat, +to: Nat, result: List<&2, Call>) -> List<&2, Call>:
  match groups:
    case []: List.reverse(&2, Call, result)
    case Invocation{id, +events} <> rest:
      +call = fold_invocation(List.reverse(&2, PairEvent, events), empty(id), from, to)
      pair_batch(rest, from, to, pair_invocation(call,events,to) <> result)

def take(groups: List<&2, Invocation>, count: Nat, taken: List<&2, Invocation>) -> List<&2, Invocation>:
  match groups count:
    case [] _: List.reverse(&2, Invocation, taken)
    case _ 0n: List.reverse(&2, Invocation, taken)
    case group <> rest 1n+n: take(rest, n, group <> taken)

def pair_parallel(+depth: Nat, +groups: List<&2, Invocation>, +count: Nat, +from: Nat, +to: Nat) -> List<&2, Call>:
  match depth:
    case 0n: pair_batch(groups, from, to, [])
    case 1n+d:
      +half = Nat.div(count, 2n)
      left right = pair_parallel(d, take(groups, half, []), half, from, to) pair_parallel(d, List.drop(&2, Invocation, groups, half), Nat.sub(count, half), from, to)
      S.concat(~Call, [left, right])

def pair_groups(+groups: List<&2, Invocation>, +from: Nat, +to: Nat) -> List<&2, Call>:
  +count = S.count(~Invocation, groups, 0n)
  +depth = Bool.pick(Nat, Nat.is_lt(count, 64n), 0n, 3n)
  pair_parallel(depth, groups, count, from, to)

def calls(events: List<&2, E.InvocationEvent>, index: Map<&2, TextClaim>, from: Nat, to: Nat) -> List<&2, Call>:
  pair_groups(Map.values(&2, Invocation, group(events, index, Map.new(&2, Invocation))), from, to)

def clock_value(claim: Claim) -> Maybe<&2, Nat>:
  match claim:
    case Known{value}: Some{value}
    case _: None{}

def timing(start: Claim, end: Claim, reported: Claim, conflict: Bool) -> String:
  match start end reported conflict:
    case _ _ _ True{}: "conflicting_event_id"
    case Disputed{} _ _ _: "conflicting_start"
    case _ Disputed{} _ _: "conflicting_end"
    case _ _ Disputed{} _: "conflicting_duration"
    case Known{+a} Known{+b} Known{value} _:
      +consistent = Nat.is_eq(Nat.sub(b, a), value)
      Bool.pick(String, Nat.is_lt(b, a), "reversed_clock",
        Bool.pick(String, consistent, "measured", "conflicting_duration"))
    case Known{a} Known{b} _ _: Bool.pick(String, Nat.is_le(a, b), "measured", "reversed_clock")
    case _ _ Known{_} _: "measured"
    case Missing{} _ _ _: "missing_start"
    case _ Missing{} _ _: "missing_end"
    case _ _ _ _: "missing_clock"

def duration(+start: Claim, +end: Claim, reported: Claim, status: String) -> Maybe<&2, Nat>:
  match start end status:
    case Known{a} Known{b} "measured": Some{Nat.sub(b, a)}
    case _ _ "measured": clock_value(reported)
    case _ _ _: None{}

def runtime(start: Claim, end: Claim, full: Maybe<&2, Nat>, +from: Nat, +to: Nat) -> Maybe<&2, Nat>:
  match start end full:
    case Known{a} Known{b} Some{_}: Some{Nat.sub(Nat.min(b, to), Nat.max(a, from))}
    case _ Known{b} Some{measured}: Some{Nat.min(measured, Nat.sub(Nat.min(b, to), from))}
    case _ _ _: None{}
