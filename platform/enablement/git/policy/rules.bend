import Base

def hex_digits(digits: List<&2, Char>) -> Bool:
  match digits:
    case []: True{}
    case +head <> tail:
      Bool.and(Bool.or(Char.is_digit(head), String.contains("abcdef", String.from_list([head]))), hex_digits(tail))

def valid_object_id(+value: String) -> Bool:
  +length = String.length(value)
  Bool.and(Bool.or(Nat.is_eq(length, 40n), Nat.is_eq(length, 64n)), hex_digits(String.to_list(value)))

def valid_tree_pair(+from: String, +to: String) -> Bool:
  Bool.or(Bool.and(String.is_empty(from), String.is_empty(to)),
    Bool.and(valid_object_id(from), valid_object_id(to)))

def excluded_component(part: String) -> Bool:
  List.contains(~String, ~String.eq,
    [".git", "target", "node_modules", "vendor", "third_party", "third-party", "__pycache__"], part)

def all_zero(digits: List<&2, Char>) -> Bool:
  match digits:
    case []: True{}
    case head <> tail: Bool.and(Char.is_eq(head, '0'), all_zero(tail))

def push_base(+local_oid: String, remote_ref: String, remote_oid: String) -> String:
  Bool.pick(String, all_zero(String.to_list(local_oid)), "skip",
    Bool.pick(String, String.eq(remote_ref, "refs/heads/main"),
      Bool.pick(String, all_zero(String.to_list(remote_oid)), "missing", "remote"), "main"))

def matches_parts(+path: String, +pattern: String, parts: List<&2, String>) -> Bool:
  match parts:
    case +prefix <> +suffix <> []:
      +path_depth = List.length(&2, String, String.split(path, '/'))
      +pattern_depth = List.length(&2, String, String.split(pattern, '/'))
      +long_enough = Nat.is_ge(String.length(path), Nat.add(String.length(prefix), String.length(suffix)))
      Bool.and(Nat.is_eq(path_depth, pattern_depth), Bool.and(long_enough,
        Bool.and(String.starts_with(path, prefix), String.ends_with(path, suffix))))
    case _:
      Bool.pick(Bool, String.ends_with(pattern, "/"), String.starts_with(path, pattern), String.eq(path, pattern))

def matches_path(path: String, +pattern: String) -> Bool:
  matches_parts(path, pattern, String.split(pattern, '*'))

def matches_any(+path: String, patterns: List<&2, String>) -> Bool:
  match patterns:
    case []: False{}
    case pattern <> rest: Bool.or(matches_path(path, pattern), matches_any(path, rest))

def scope_inputs(scope: String, inputs: List<&2, String>) -> List<&2, String>:
  match scope:
    case "hooks":
      [".githooks/", "platform/enablement/git/", "platform/enablement/bend/compiler.ts", "package.json",
        "package-lock.json", ".github/workflows/verify.yml", ".github/workflows/repository-policy.yml"]
    case +owner:
      String.concat([".github/workflows/", owner, ".yml"]) <> String.append(owner, "/") <> inputs

def inputs_changed(paths: List<&2, String>, +patterns: List<&2, String>) -> Bool:
  match paths:
    case []: False{}
    case +path <> rest:
      Bool.or(Bool.and(Bool.not(String.ends_with(path, ".md")), matches_any(path, patterns)), inputs_changed(rest, patterns))

def verification_required(scope: String, paths: List<&2, String>, inputs: List<&2, String>) -> Bool:
  inputs_changed(paths, scope_inputs(scope, inputs))

def valid_component(+part: String) -> Bool:
  Bool.not(Bool.or(String.is_empty(part), Bool.or(String.eq(part, "."), String.eq(part, ".."))))

def snapshot_mode(+mode: String, kind: String, path: String) -> Nat:
  allowed = Bool.and(String.eq(kind, "blob"), List.all(~&2, ~String, ~(part => valid_component(part)), String.split(path, '/')))
  Bool.pick(Nat, allowed,
    Bool.pick(Nat, String.eq(mode, "100755"), 493n, Bool.pick(Nat, String.eq(mode, "100644"), 420n, 0n)), 0n)
