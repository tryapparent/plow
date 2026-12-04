import Base
import ./json.bend as W
import ./classify.bend as C
import ./event.bend as E
import ./pair.bend as P

type Estimate is Data:
  Estimate{occurrence: Nat, category: Maybe<&2, String>, estimatedMs: Nat, windowEstimatedMs: Nat}

type Execution is Data:
  Execution{source: String, sessionId: String, invocationId: String, threadId: Maybe<&2, String>,
    startMs: Maybe<&2, Nat>, endMs: Maybe<&2, Nat>, durationMs: Maybe<&2, Nat>, windowRuntimeMs: Maybe<&2, Nat>,
    clockKind: Maybe<&2, String>, timingStatus: String, category: Maybe<&2, String>, classificationStatus: String,
    receipts: List<&2, E.Receipt>, estimateMethod: Maybe<&2, String>, estimates: List<&2, Estimate>}

type Total is Data:
  Total{runtime: Nat, executions: Nat, threads: Nat}

type Ranking is Data:
  Ranking{rank: Nat, category: String, runtimeMs: Nat, executionCount: Nat, affectedThreadCount: Nat}

type CategoryTotal is Data:
  CategoryTotal{category: String, total: Total}

type Totals is Data:
  Totals{categories: Map<&2, CategoryTotal>, seen: Map<&2, Bool>}

def totals() -> Totals:
  Totals{Map.new(&2, CategoryTotal), Map.new(&2, Bool)}

def nullable(+value: String) -> Maybe<&2, String>:
  Bool.pick(Maybe<&2, String>, W.named(value), Some{value}, None{})

def resolved_category(claim: P.TextClaim, facts: P.Plan) -> String:
  match claim facts:
    case P.Clash{} _: ""
    case _ P.PlanClash{}: ""
    case _ P.Plan{syntax, _}: C.classified(syntax, P.text_value(claim))
    case _ P.NoPlan{}: P.text_value(claim)

def classification(claim: P.TextClaim, facts: P.Plan, label: String) -> String:
  match claim facts:
    case P.Clash{} _: "conflicting_classification"
    case _ P.PlanClash{}: "conflicting_classification"
    case _ _: Bool.pick(String, W.named(label), "classified", "unclassified")

def all_executed(commands: List<&2, C.Command>, +count: Nat) -> Nat:
  match commands:
    case []: count
    case C.Command{_, True{}} <> rest: all_executed(rest, Nat.add(count, 1n))
    case _ <> _: 0n

def share(group: String, +total: Nat, +count: Nat, position: Nat) -> Nat:
  match group:
    case "parallel": total
    case _:
      +bonus = Bool.pick(Nat, Nat.is_le(position, Nat.mod(total, count)), 1n, 0n)
      Nat.add(Nat.div(total, count), bonus)

def estimate_rows(commands: List<&2, C.Command>, +group: String, +full: Nat, +window: Nat, +count: Nat,
    +position: Nat, +output: List<&2, Estimate>) -> List<&2, Estimate>:
  match commands:
    case []: List.reverse(&2, Estimate, output)
    case C.Command{label, _} <> rest:
      +item : Estimate = Estimate{position, nullable(label), share(group, full, count, position), share(group, window, count, position)}
      estimate_rows(rest, group, full, window, count, Nat.add(position, 1n), item <> output)

def estimate_group(valid: Bool, +commands: List<&2, C.Command>, +group: String, full: Nat, window: Nat, count: Nat) ->
    Maybe<&2, String> & List<&2, Estimate>:
  match valid:
    case True{}: (Some{group}, estimate_rows(commands, group, full, window, count, 1n, []))
    case False{}: (None{}, [])

def estimate(+facts: P.Plan, +full: Maybe<&2, Nat>, +window: Maybe<&2, Nat>) -> Maybe<&2, String> & List<&2, Estimate>:
  match facts full window:
    case P.Plan{C.Syntax{+group, +commands}, _} Some{duration} Some{runtime}:
      +count = all_executed(commands, 0n)
      +supported = Bool.or(String.eq(group, "parallel"), String.eq(group, "sequential"))
      estimate_group(Bool.and(supported, Nat.is_gt(count, 1n)), commands, group, duration, runtime, count)
    case _ _ _: (None{}, [])

def with_estimates(exec: Execution, extra: Maybe<&2, String> & List<&2, Estimate>) -> Execution:
  match exec extra:
    case Execution{source, session, invocation, thread, start, end, full, window, clock, status, label, class, refs, _, _}
         (method, estimates):
      Execution{source, session, invocation, thread, start, end, full, window, clock, status, label, class, refs, method, estimates}

def resolved_clock(claim: P.TextClaim) -> Maybe<&2, String>:
  match claim:
    case P.Absent{}: Some{"invocation"}
    case _: nullable(P.text_value(claim))

def execution(+call: P.Call, owner_thread: P.TextClaim, +from: Nat, +to: Nat) -> Execution:
  match call:
    case P.Call{P.Identity{source, session, invocation}, _, clock, +category, +plan,
        +start, +end, reported, conflict, _, refs, _, _, _, _, _, _,_}:
      +status = P.timing(start, end, reported, conflict)
      +full = P.duration(start, end, reported, status)
      +runtime = P.runtime(start, end, full, from, to)
      +label = resolved_category(category, plan)
      +class = classification(category, plan, label)
      +owner = nullable(P.text_value(owner_thread))
      with_estimates(Execution{source, session, invocation, owner, P.clock_value(start), P.clock_value(end), full, runtime,
        resolved_clock(clock), status, nullable(label), class, Map.values(&2, E.Receipt, refs), None{}, []},
        estimate(plan, full, runtime))

def add_runtime(prior: CategoryTotal, runtime: Nat, increment: Nat) -> CategoryTotal:
  match prior:
    case CategoryTotal{category, Total{sum, executions, threads}}:
      CategoryTotal{category, Total{Nat.add(sum, runtime), Nat.add(executions, 1n), Nat.add(threads, increment)}}

def update_total(found: Map<&2, CategoryTotal> & CategoryTotal, counted: Map<&2, Bool> & Nat, category: String, runtime: Nat) -> Totals:
  match found counted:
    case Tuple{table, prior} Tuple{next, increment}:
      Totals{Map.set(&2, CategoryTotal, table, category, add_runtime(prior, runtime, increment)), next}

def add_thread(found: Map<&2, Bool> & Bool, key: String) -> Map<&2, Bool> & Nat:
  match found:
    case (seen, True{}): (seen, 0n)
    case (seen, False{}): (Map.set(&2, Bool, seen, key, True{}), 1n)

def count_thread(+seen: Map<&2, Bool>, category: String, thread: Maybe<&2, String>) -> Map<&2, Bool> & Nat:
  match thread:
    case None{}: (seen, 0n)
    case Some{owner}:
      +key = W.key(category, owner)
      add_thread(Map.has(&2, Bool, seen, key), key)

def add_total(+totals: Totals, +category: String, +runtime: Nat, +thread: Maybe<&2, String>) -> Totals:
  match totals:
    case Totals{categories, seen}:
      update_total(Map.get(CategoryTotal, CategoryTotal{category, Total{0n, 0n, 0n}}, categories, category),
        count_thread(seen, category, thread), category, runtime)

def record(+totals: Totals, category: Maybe<&2, String>, runtime: Maybe<&2, Nat>, thread: Maybe<&2, String>) -> Totals:
  match category runtime:
    case Some{label} Some{time}: add_total(totals, label, time, thread)
    case _ _: totals

def record_estimates(estimates: List<&2, Estimate>, +totals: Totals, +thread: Maybe<&2, String>) -> Totals:
  match estimates:
    case []: totals
    case Estimate{_, label, _, time} <> rest:
      record_estimates(rest, record(totals, label, Some{time}, thread), thread)

def before_total(a: CategoryTotal, b: CategoryTotal) -> Bool:
  match a b:
    case CategoryTotal{label, Total{+first, _, _}} CategoryTotal{other, Total{+second, _, _}}:
      Bool.or(Nat.is_gt(first, second), Bool.and(Nat.is_eq(first, second), String.is_lt(label, other)))

def top(categories: List<&2, CategoryTotal>, +rank: Nat) -> List<&2, Ranking>:
  match categories rank:
    case _ 4n: []
    case [] _: []
    case CategoryTotal{label, Total{time, executions, threads}} <> rest _:
      Ranking{rank, label, time, executions, threads} <> top(rest, Nat.add(rank, 1n))

def ranking(totals: Totals) -> List<&2, Ranking>:
  match totals:
    case Totals{categories, _}:
      top(List.sort(~CategoryTotal, ~before_total, Map.values(&2, CategoryTotal, categories)), 1n)
