import Base

type Action is Data:
  Action{kind: String, path: String}

type Command is Data:
  Command{kind: String, method: String, at: Nat, session: String, turn: String,
    id: String, itemType: String, source: String, status: String, exitCode: String, cwd: String,
    actions: List<&2, Action>}

type Receipt is Data:
  Open{}
  Closed{session: String, status: String, code: String, paths: List<&2, String>, unknown: Bool}
  Conflict{}

type Index is Data:
  Index{commands: Map<&2, Receipt>, invalid: Nat}

type ReadTotal is Data:
  ReadTotal{file: String, reads: Nat, sessions: Nat}

type Tally is Data:
  Tally{file: ReadTotal, seen: Map<&2, Bool>}

type Coverage is Data:
  Coverage{successful: Nat, unknownActions: Nat, unsuccessful: Nat, unconfirmed: Nat, conflicts: Nat}

type Outcome is Data:
  Successful{}
  Unsuccessful{}
  Unconfirmed{}

type Analysis is Data:
  Analysis{files: Map<&2, Tally>, coverage: Coverage}

type Report is Data:
  Report{files: List<&2, ReadTotal>, coverage: Coverage, invalid: Nat, partial: Bool}

def key(+left: String, right: String) -> String:
  String.concat([Nat.show(String.length(left)), ":", left, right])

def path_parts(parts: List<&2, String>, +stack: List<&2, String>) -> List<&2, String>:
  match parts:
    case []: List.reverse(&2, String, stack)
    case "" <> rest: path_parts(rest, stack)
    case "." <> rest: path_parts(rest, stack)
    case ".." <> rest:
      match stack:
        case []: path_parts(rest, [])
        case _ <> previous: path_parts(rest, previous)
    case part <> rest: path_parts(rest, part <> stack)

def path_text(parts: List<&2, String>) -> String:
  match parts:
    case []: ""
    case _: String.append("/", String.join(parts, "/"))

def resolve_if(valid: Bool, joined: String) -> String:
  match valid:
    case False{}: ""
    case True{}: path_text(path_parts(String.split(joined, '/'), []))

def resolved(+cwd: String, +path: String) -> String:
  +absolute = String.starts_with(path, "/")
  joined = Bool.pick(String, absolute, path, String.concat([cwd, "/", path]))
  resolve_if(Bool.and(Bool.not(String.is_empty(path)), Bool.or(absolute, String.starts_with(cwd, "/"))), joined)

def sorted_before(a: String, b: String) -> Bool:
  String.is_lt(a, b)

def add_path(missing: Bool, +file: String, paths: Map<&2, String>) -> Map<&2, String>:
  match missing:
    case True{}: paths
    case False{}: Map.set(&2, String, paths, file, file)

def parsed(actions: List<&2, Action>, +cwd: String, +paths: Map<&2, String>, +unknown: Bool) -> List<&2, String> & Bool:
  match actions:
    case []: (List.sort(~String, ~sorted_before, Map.values(&2, String, paths)), unknown)
    case Action{kind, path} <> rest:
      match kind:
        case "listFiles": parsed(rest, cwd, paths, unknown)
        case "search": parsed(rest, cwd, paths, unknown)
        case "read":
          +file = resolved(cwd, path)
          +missing = String.is_empty(file)
          parsed(rest, cwd, add_path(missing, file, paths), Bool.or(unknown, missing))
        case _: parsed(rest, cwd, paths, True{})

def same_paths(a: List<&2, String>, b: List<&2, String>) -> Bool:
  match a b:
    case Nil{} Nil{}: True{}
    case Con{x, xs} Con{y, ys}: Bool.and(String.eq(x, y), same_paths(xs, ys))
    case _ _: False{}

def closed(evidence: List<&2, String> & Bool, session: String, status: String, code: String) -> Receipt:
  match evidence:
    case (paths, unknown): Closed{session, status, code, paths, unknown}

def receipt(method: String, session: String, status: String, code: String, cwd: String, +actions: List<&2, Action>) -> Receipt:
  match method:
    case "item/completed":
      closed(parsed(actions, cwd, Map.new(&2, String), Nat.is_eq(List.length(&2, Action, actions), 0n)), session, status, code)
    case _: Open{}

def version(+a: Receipt, +b: Receipt) -> Receipt:
  match a b:
    case Conflict{} _: Conflict{}
    case _ Open{}: a
    case Open{} _: b
    case Closed{_, p, x, old, u} Closed{_, q, y, new, v}:
      +same = Bool.and(String.eq(p, q), Bool.and(String.eq(x, y), Bool.and(Bool.pick(Bool, u, v, Bool.not(v)), same_paths(old, new))))
      Bool.pick(Receipt, same, a, Conflict{})
    case _ _: Conflict{}

def updated(entry: Map<&2, Receipt> & Receipt, id: String, value: Receipt) -> Map<&2, Receipt>:
  match entry:
    case (table, prior): Map.set(&2, Receipt, table, id, version(prior, value))

def indexed_command(valid: Bool, method: String, +session: String, turn: String, id: String, status: String,
    code: String, cwd: String, actions: List<&2, Action>, invalid: Nat, +table: Map<&2, Receipt>, source: String) -> Index:
  match valid source:
    case False{} _: Index{table, Nat.add(invalid, 1n)}
    case True{} "userShell": Index{table, invalid}
    case True{} _:
      +identity = key(session, key(turn, id))
      Index{updated(Map.get(Receipt, Open{}, table, identity), identity,
        receipt(method, session, status, code, cwd, actions)), invalid}

def index(records: List<&2, Command>, +from: Nat, +to: Nat, state: Index) -> Index:
  match records state:
    case [] _: state
    case Command{kind, +method, +at, +session, +turn, +id, item, source, status, code, cwd, actions} <> rest Index{table, invalid}:
      +inside = Bool.and(Nat.is_gt(at, 0n), Bool.and(Nat.is_le(from, at), Nat.is_le(at, to)))
      +keyed = Bool.not(Bool.or(String.is_empty(session), Bool.or(String.is_empty(turn), String.is_empty(id))))
      +command = Bool.and(String.eq(kind, "t3_file_actions"), String.eq(item, "commandExecution"))
      +observed = Bool.or(String.eq(method, "item/started"), String.eq(method, "item/completed"))
      index(rest, from, to, indexed_command(Bool.and(inside, Bool.and(keyed, Bool.and(command, observed))), method,
        session, turn, id, status, code, cwd, actions, invalid, table, source))

def counted(membership: Map<&2, Bool> & Bool, table: Map<&2, Tally>, +path: String, session: String, reads: Nat, sessions: Nat) -> Map<&2, Tally>:
  match membership:
    case (prior, present):
      total = Nat.add(sessions, Bool.pick(Nat, present, 0n, 1n))
      Map.set(&2, Tally, table, path, Tally{ReadTotal{path, Nat.add(reads, 1n), total},
        Map.set(&2, Bool, prior, session, True{})})

def hit(entry: Map<&2, Tally> & Tally, path: String, +session: String) -> Map<&2, Tally>:
  match entry:
    case (table, Tally{ReadTotal{_, reads, sessions}, seen}):
      counted(Map.has(&2, Bool, seen, session), table, path, session, reads, sessions)

def count_paths(paths: List<&2, String>, +session: String, table: Map<&2, Tally>) -> Map<&2, Tally>:
  match paths:
    case []: table
    case +path <> rest:
      count_paths(rest, session, hit(Map.get(Tally, Tally{ReadTotal{path, 0n, 0n}, Map.new(&2, Bool)}, table, path), path, session))

def outcome(+status: String, +code: String) -> Outcome:
  +failed = Bool.or(Bool.or(String.eq(status, "failed"), String.eq(status, "declined")),
    Bool.not(Bool.or(String.is_empty(code), String.eq(code, "0"))))
  success = Bool.and(String.eq(status, "completed"), String.eq(code, "0"))
  Bool.pick(Outcome, success, Successful{}, Bool.pick(Outcome, failed, Unsuccessful{}, Unconfirmed{}))

def apply_outcome(result: Outcome, session: String, paths: List<&2, String>, gap: Bool, state: Analysis) -> Analysis:
  match result state:
    case Successful{} Analysis{table, Coverage{ok, unknown, failed, open, conflicts}}:
      missing = Nat.add(unknown, Bool.pick(Nat, gap, 1n, 0n))
      Analysis{count_paths(paths, session, table), Coverage{Nat.add(ok, 1n), missing, failed, open, conflicts}}
    case Unsuccessful{} Analysis{table, Coverage{ok, unknown, failed, open, conflicts}}:
      Analysis{table, Coverage{ok, unknown, Nat.add(failed, 1n), open, conflicts}}
    case Unconfirmed{} Analysis{table, Coverage{ok, unknown, failed, open, conflicts}}:
      Analysis{table, Coverage{ok, unknown, failed, Nat.add(open, 1n), conflicts}}

def collect(rows: List<&2, Receipt>, state: Analysis) -> Analysis:
  match rows state:
    case [] _: state
    case Conflict{} <> rest Analysis{table, Coverage{ok, unknown, failed, open, conflicts}}:
      collect(rest, Analysis{table, Coverage{ok, unknown, failed, open, Nat.add(conflicts, 1n)}})
    case Open{} <> rest Analysis{table, Coverage{ok, unknown, failed, open, conflicts}}:
      collect(rest, Analysis{table, Coverage{ok, unknown, failed, Nat.add(open, 1n), conflicts}})
    case Closed{session, status, code, paths, gap} <> rest _:
      collect(rest, apply_outcome(outcome(status, code), session, paths, gap, state))

def earlier(a: ReadTotal, b: ReadTotal) -> Bool:
  match a b:
    case ReadTotal{x, +m, _} ReadTotal{y, +n, _}:
      Bool.or(Nat.is_lt(n, m), Bool.and(Nat.is_eq(m, n), String.is_lt(x, y)))

def totals(items: List<&2, Tally>, rows: List<&2, ReadTotal>) -> List<&2, ReadTotal>:
  match items:
    case []: rows
    case Tally{file, _} <> rest: totals(rest, file <> rows)

def ranked(result: Analysis, invalid: Nat, partial: Bool) -> Report:
  match result:
    case Analysis{files, coverage}:
      ordered = List.sort(~ReadTotal, ~earlier, totals(Map.values(&2, Tally, files), []))
      Report{List.take(&2, ReadTotal, ordered, 10n), coverage, invalid, partial}

def analyze(indexed: Index, partial: Bool) -> Report:
  match indexed:
    case Index{commands, invalid}:
      ranked(collect(Map.values(&2, Receipt, commands), Analysis{Map.new(&2, Tally), Coverage{0n, 0n, 0n, 0n, 0n}}), invalid, partial)

def rank(records: List<&2, Command>, from: Nat, to: Nat, partial: Bool) -> Report:
  analyze(index(records, from, to, Index{Map.new(&2, Receipt), 0n}), partial)
