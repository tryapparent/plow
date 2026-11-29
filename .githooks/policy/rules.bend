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

def comment_action(+before: String, +after: String, old_oid: String, new_oid: String, old_path: String,
  path: String, status: String) -> String:
  +old_file = String.starts_with(before, "100")
  Bool.pick(String, String.eq(after, "000000"), "skip",
    Bool.pick(String, Bool.not(String.starts_with(after, "100")), "unsupported",
      Bool.pick(String, Bool.and(old_file, Bool.and(String.eq(old_path, path), String.eq(old_oid, new_oid))), "skip",
        Bool.pick(String, Bool.and(old_file, Bool.not(String.starts_with(status, "C"))), "compare", "fresh"))))

def increment_comment(+comment: String, found: Map<&2, Nat> & Nat) -> Map<&2, Nat>:
  match found:
    case Tuple{allowance, count}: Map.set(&2, Nat, allowance, comment, Nat.add(count, 1n))

def count_comment(allowance: Map<&2, Nat>, +comment: String) -> Map<&2, Nat>:
  increment_comment(comment, Map.get(Nat, 0n, allowance, comment))

def allowed_count(count: Nat, found: Map<&2, Nat> & Nat) -> Bool:
  match found:
    case Tuple{map, allowed}: Nat.is_le(count, allowed)

def counts_allowed(added: Map<&2, Nat>, +allowance: Map<&2, Nat>) -> Bool:
  match added:
    case MTip{}: True{}
    case MLeaf{comment, count}: allowed_count(count, Map.get(Nat, 0n, allowance, comment))
    case MNode{offset, lo, hi}: Bool.and(counts_allowed(lo, allowance), counts_allowed(hi, allowance))

def comment_counts(comments: List<&2, String>) -> Map<&2, Nat>:
  List.foldl(~&2, ~String, ~Map<&2, Nat>, ~(allowance => comment => count_comment(allowance, comment)), comments, Map.new(&2, Nat))

def comments_allowed(before: List<&2, String>, after: List<&2, String>) -> Bool:
  counts_allowed(comment_counts(after), comment_counts(before))

def all_zero(digits: List<&2, Char>) -> Bool:
  match digits:
    case []: True{}
    case head <> tail: Bool.and(Char.is_eq(head, '0'), all_zero(tail))

def push_base(+local_oid: String, remote_ref: String, remote_oid: String) -> String:
  Bool.pick(String, all_zero(String.to_list(local_oid)), "skip",
    Bool.pick(String, String.eq(remote_ref, "refs/heads/main"),
      Bool.pick(String, all_zero(String.to_list(remote_oid)), "missing", "remote"), "main"))

def matches_path(+path: String, +pattern: String) -> Bool:
  Bool.pick(Bool, String.ends_with(pattern, "/"), String.starts_with(path, pattern), String.eq(path, pattern))

def matches_any(+path: String, patterns: List<&2, String>) -> Bool:
  match patterns:
    case []: False{}
    case pattern <> rest: Bool.or(matches_path(path, pattern), matches_any(path, rest))

def node_inputs() -> List<&2, String>:
  ["package.json", "package-lock.json", "platform/enablement/bend/compiler.ts", ".githooks/verification/"]

def grafana_inputs() -> List<&2, String>:
  [".dockerignore", "transform/cli/main.ts", "transform/enablement/policy.sh", "platform/enablement/bend/compiler.ts",
    "platform/legacy/tempo.yaml", "public/assets/plow-cream.png", "public/assets/youngserif.woff2",
    "public/assets/youngserif-ofl.txt", "public/assets/field.jpg"]

def stream_inputs(scope: String) -> List<&2, String>:
  match scope:
    case "extract": List.append(&2, String,
      ["compose.yaml", "platform/legacy/compose.yaml", "platform/legacy/telemetry.compose.yaml", "platform/legacy/loki.yaml", ".dockerignore"],
      node_inputs())
    case "transform": node_inputs()
    case "load": ["package.json"]
    case "dashboard": List.append(&2, String,
      ["platform/legacy/compose.yaml", "platform/legacy/loki.yaml", "extract/alloy/", "extract/harness/codex/alloy.txt", "load/enablement/deploy/compose.yaml"],
      grafana_inputs())
    case "platform": List.append(&2, String,
      ["infra/", "verify/", "compose.yaml", "extract/alloy/", "extract/handoff.ts", "extract/loki.ts", "extract/syntax.ts",
        "extract/harness/", "extract/readers/Dockerfile", "extract/readers/fixture.ts", "extract/readers/spool.ts", "extract/readers/capture.bend",
        "extract/readers/history.bend", "extract/readers/project.bend", "extract/readers/turn.bend", "extract/readers/t3/history.ts",
        "extract/readers/t3/read.ts", "extract/readers/t3/observations.ts", "extract/readers/thread.bend",
        "transform/runtime/", "transform/overview/", "load/postgres/migrations/", "load/postgres/publish.ts",
        "load/enablement/deploy/", "dashboard/deploy/", "dashboard/dashboards/", "dashboard/access/gateway.mjs",
        "dashboard/enablement/verify.sh", "dashboard/enablement/grafana-mcp.ts"],
      List.append(&2, String, node_inputs(), grafana_inputs()))
    case "public": [".gitattributes"]
    case _: []

def legacy_policy(parts: List<&2, String>) -> Bool:
  match parts:
    case "transform" <> file <> []: String.ends_with(file, ".bend")
    case _: False{}

def scope_matches(scope: String, +path: String) -> Bool:
  match scope:
    case "hooks":
      matches_any(path, [".githooks/", "platform/enablement/bend/compiler.ts", "package.json", "package-lock.json", ".github/workflows/verify.yml",
        ".github/workflows/repository-policy.yml"])
    case +other:
      entry = String.concat([".github/workflows/", other, ".yml"])
      owner = String.concat([other, "/"])
      Bool.or(matches_any(path, entry <> owner <> stream_inputs(other)),
        Bool.and(matches_any(other, ["dashboard", "platform"]), legacy_policy(String.split(path, '/'))))

def scoped_path(scope: String, +path: String) -> Bool:
  Bool.and(Bool.not(String.ends_with(path, ".md")), scope_matches(scope, path))

def scope_has_path(+scope: String, paths: List<&2, String>) -> Bool:
  match paths:
    case []: False{}
    case path <> rest: Bool.or(scoped_path(scope, path), scope_has_path(scope, rest))

def select_scopes(+paths: List<&2, String>, scopes: List<&2, String>) -> List<&2, String>:
  match scopes:
    case []: []
    case +scope <> rest:
      +selected = select_scopes(paths, rest)
      Bool.pick(List<&2, String>, scope_has_path(scope, paths), scope <> selected, selected)

def push_scopes(paths: List<&2, String>) -> List<&2, String>:
  select_scopes(paths, ["hooks", "extract", "transform", "load", "dashboard", "platform", "public"])

def valid_component(+part: String) -> Bool:
  Bool.not(Bool.or(String.is_empty(part), Bool.or(String.eq(part, "."), String.eq(part, ".."))))

def snapshot_mode(+mode: String, kind: String, path: String) -> Nat:
  allowed = Bool.and(String.eq(kind, "blob"), List.all(~&2, ~String, ~(part => valid_component(part)), String.split(path, '/')))
  Bool.pick(Nat, allowed,
    Bool.pick(Nat, String.eq(mode, "100755"), 493n, Bool.pick(Nat, String.eq(mode, "100644"), 420n, 0n)), 0n)
