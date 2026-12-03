import Base
import ./rules.bend as Rules
import ./width.bend as Width

def valid_object_id(value: String) -> Bool:
  Rules.valid_object_id(value)

def push_base(local_oid: String, remote_ref: String, remote_oid: String) -> String:
  Rules.push_base(local_oid, remote_ref, remote_oid)

def verification_required(scope: String, paths: List<&2, String>, inputs: List<&2, String>) -> Bool:
  Rules.verification_required(scope, paths, inputs)

def snapshot_mode(mode: String, kind: String, path: String) -> Nat:
  Rules.snapshot_mode(mode, kind, path)

def has_first_party_changes(paths: List<&2, String>) -> Bool:
  Width.has_first_party_changes(paths)

def check_width(before: List<&2, Width.TreeEntry>, after: List<&2, Width.TreeEntry>,
  changed: List<&2, String>) -> List<&2, Width.Violation>:
  Width.check_width(before, after, changed)

def first_component(parts: List<&2, String>) -> String:
  match parts:
    case directory <> rest: directory
    case []: "."

def top_level_scope(+path: String) -> String:
  Bool.pick(String, String.contains(path, "/"), first_component(String.split(path, '/')), ".")

def add_scope(+scopes: List<&2, String>, path: String) -> List<&2, String>:
  +scope = top_level_scope(path)
  Bool.pick(List<&2, String>, List.contains(~String, ~String.eq, scopes, scope), scopes, scope <> scopes)

def collect_commit_scopes(paths: List<&2, String>, scopes: List<&2, String>) -> List<&2, String>:
  match paths:
    case []: scopes
    case path <> rest: collect_commit_scopes(rest, add_scope(scopes, path))

def commit_scopes(paths: List<&2, String>) -> List<&2, String>:
  collect_commit_scopes(paths, [])

def valid_tree_pair(from: String, to: String) -> Bool:
  Rules.valid_tree_pair(from, to)

def non_bend_path(+path: String) -> Bool:
  Bool.not(Bool.or(String.ends_with(path, ".bend"), Bool.or(String.ends_with(path, ".md"),
    Bool.or(String.eq(path, "LICENSE"), String.ends_with(path, "/LICENSE")))))

def budget_lockfile(name: String) -> Bool:
  List.contains(~String, ~String.eq, ["Cargo.lock", "package-lock.json", "npm-shrinkwrap.json", "bun.lock",
    "bun.lockb", "yarn.lock", "pnpm-lock.yaml", "uv.lock", "poetry.lock"], name)

def budget_path_excluded(parts: List<&2, String>) -> Bool:
  match parts:
    case []: False{}
    case +name <> tail:
      Bool.or(Bool.or(budget_lockfile(name), Rules.excluded_component(name)),
        List.any(~&2, ~String, ~Rules.excluded_component, tail))

def source_budget_candidate(mode: String, path: String) -> Bool:
  Bool.and(String.starts_with(mode, "100"),
    Bool.not(budget_path_excluded(List.reverse(&2, String, String.split(path, '/')))))

def source_extension(parts: List<&2, String>) -> Bool:
  match parts:
    case ext <> _ <> _:
      List.contains(~String, ~String.eq, ["js", "jsx", "cjs", "cjsx", "mjs", "mjsx", "ts", "tsx", "cts",
        "ctsx", "mts", "mtsx", "bend", "rs", "py", "swift", "sh", "bash", "zsh", "css", "htm", "html",
        "c", "h", "cc", "cpp", "cxx", "hpp", "hh", "m", "mm", "metal", "sql", "dockerfile", "lock", "lockb"], String.to_lower(ext))
    case _: False{}

def source_budget_covered(+path: String, prefix: String) -> Bool:
  Bool.or(Bool.or(String.eq(prefix, "#!"), String.eq(path, "Dockerfile")),
    Bool.or(String.ends_with(path, "/Dockerfile"), source_extension(List.reverse(&2, String, String.split(path, '.')))))

def source_budget_inherits(+status: String, +old_mode: String, mode: String, old_oid: String, oid: String) -> Bool:
  Bool.or(Bool.and(String.eq(status, "M"), String.starts_with(old_mode, "100")),
    Bool.and(String.eq(status, "R100"), Bool.and(String.eq(old_mode, mode), String.eq(old_oid, oid))))

def source_budget_violation(count: Nat, previous: Nat) -> Nat:
  +allowance = Nat.max(4000n, previous)
  Bool.pick(Nat, Nat.is_le(count, allowance), 0n, allowance)
