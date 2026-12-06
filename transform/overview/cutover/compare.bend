import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../../runtime/json.bend as W
import ../../native/input.bend as I
import ../../native/output.bend as O

# The source snapshots come from the same read-only publication query. Compare
# the whole union so a missing PR cannot make either side look better covered.
type Sample is Data:
  Absent{}
  Present{value: V.Json}
  Duplicate{}

type ComparisonRow is Data:
  ComparisonRow{repository: String, pr: String, before: Sample, after: Sample}

def nat(parsed: Maybe<&2,Nat>) -> Nat:
  match parsed:
    case Some{n}: n
    case None{}: 0n

def number(doc: V.Json, key: String) -> Nat:
  nat(W.nat(I.wire(1n,J.get(doc,key))))

def text(doc: V.Json, key: String) -> String:
  W.text(I.wire(1n,J.get(doc,key)))

def insert(old: Sample, row: V.Json) -> Sample:
  match old:
    case Absent{}: Present{row}
    case _: Duplicate{}

def store(found: Map<&2,ComparisonRow> & ComparisonRow, key: String, prior: Bool, row: V.Json) -> Map<&2,ComparisonRow>:
  match found prior:
    case (table,ComparisonRow{repo,pr,before,after}) True{}:
      Map.set(&2,ComparisonRow,table,key,ComparisonRow{repo,pr,insert(before,row),after})
    case (table,ComparisonRow{repo,pr,before,after}) False{}:
      Map.set(&2,ComparisonRow,table,key,ComparisonRow{repo,pr,before,insert(after,row)})

def index(rows: V.Json, +prior: Bool, +pairs: Map<&2,ComparisonRow>, +invalid: Nat) -> Map<&2,ComparisonRow> & Nat:
  match rows:
    case V.JNil{}: (pairs,invalid)
    case V.JCons{+row,rest}:
      +repo = String.to_lower(text(row,"repository"))
      +pr = text(row,"pr_number")
      +named = Bool.and(W.named(repo),W.named(pr))
      +key = W.key(repo,pr)
      +next = Bool.pick(Map<&2,ComparisonRow>,named,store(Map.get(ComparisonRow,ComparisonRow{repo,pr,Absent{},Absent{}},pairs,key),key,prior,row),pairs)
      index(rest,prior,next,Nat.add(invalid,Bool.pick(Nat,named,0n,1n)))
    case _: (pairs,Nat.add(invalid,1n))

def sorted(a: ComparisonRow, b: ComparisonRow) -> Bool:
  match a b:
    case ComparisonRow{+repo,pr,_,_} ComparisonRow{+other,number,_,_}:
      Bool.pick(Bool,String.eq(repo,other),String.is_lt(pr,number),String.is_lt(repo,other))

def merge_state(+before: V.Json, +after: V.Json) -> String:
  +old_sha = text(before,"merge_sha")
  +new_sha = text(after,"merge_sha")
  +old_clock = number(before,"merged_ms")
  +new_clock = number(after,"merged_ms")
  +known = Bool.and(Bool.and(W.named(old_sha),W.named(new_sha)),Bool.and(Nat.is_gt(old_clock,0n),Nat.is_gt(new_clock,0n)))
  +same = Bool.and(String.eq(old_sha,new_sha),Nat.is_eq(old_clock,new_clock))
  Bool.pick(String,known,Bool.pick(String,same,"same","different"),"unverified")

def changes(fields: List<&2,String>, +before: V.Json, +after: V.Json) -> List<&2,V.Json>:
  match fields:
    case []: []
    case +field <> rest:
      +old = J.get(before,field)
      +new = J.get(after,field)
      +next = changes(rest,before,after)
      +delta = J.obj([("field",J.str(field)),("before",old),("after",new)])
      Bool.pick(List<&2,V.Json>,String.eq(J.print(old),J.print(new)),next,delta <> next)

def fields() -> List<&2,String>:
  ["thread_key","status","opened_ms","started_ms","elapsed_ms","human_wait_ms","adjusted_elapsed_ms",
    "before_open_adjusted_ms","after_open_adjusted_ms","spend_status","estimated_usd_nano","priced_requests",
    "unpriced_requests","observed_before_open_usd_nano","observed_after_open_usd_nano","observed_total_usd_nano",
    "sequential_spend_usd_nano","sequential_spend_coverage","sequential_priced_requests"]

def identity(+value: V.Json) -> V.Json:
  J.obj([("mergeSha",J.get(value,"merge_sha")),("mergedMs",J.get(value,"merged_ms")),
    ("threadKey",J.get(value,"thread_key")),("status",J.get(value,"status"))])

def keep(value: V.Json) -> V.Json:
  value

def row(repo: String, pr: String, state: String, before: V.Json, after: V.Json, delta: List<&2,V.Json>) -> V.Json:
  J.obj([("repository",J.str(repo)),("prNumber",J.str(pr)),("merge",J.str(state)),("before",before),("after",after),
    ("changes",O.array(~V.Json,~keep,delta))])

def compare(pair: ComparisonRow) -> V.Json:
  match pair:
    case ComparisonRow{repo,pr,Present{+before},Present{+after}}:
      row(repo,pr,merge_state(before,after),identity(before),identity(after),changes(fields(),before,after))
    case ComparisonRow{repo,pr,Present{before},Absent{}}: row(repo,pr,"missing-candidate",identity(before),V.JNull{},[])
    case ComparisonRow{repo,pr,Absent{},Present{after}}: row(repo,pr,"missing-baseline",V.JNull{},identity(after),[])
    case ComparisonRow{repo,pr,_,_}: row(repo,pr,"duplicate",V.JNull{},V.JNull{},[])

def finish(indexed: Map<&2,ComparisonRow> & Nat, cutoff: Nat, coverage: V.Json) -> String:
  match indexed:
    case (table,+invalid):
      +rows = List.sort(~ComparisonRow,~sorted,Map.values(&2,ComparisonRow,table))
      +status = Bool.pick(String,Nat.is_eq(invalid,0n),"compared","invalid-rows")
      J.print(J.obj([("status",J.str(status)),("cutoffMs",O.number(cutoff)),("invalidRows",O.number(invalid)),
        ("coverage",coverage),("pullRequests",O.array(~ComparisonRow,~compare,rows))]))

def candidates(first: Map<&2,ComparisonRow> & Nat, rows: V.Json, cutoff: Nat, coverage: V.Json) -> String:
  match first:
    case (table,invalid): finish(index(rows,False{},table,invalid),cutoff,coverage)

def array_items(raw: V.Json) -> V.Json:
  match raw:
    case V.JArr{items}: items
    case _: V.JNull{}

def compare_snapshots(same: Bool, +before: V.Json, +after: V.Json, old: Nat, new: Nat) -> String:
  match same:
    case False{}: J.print(J.obj([("status",J.str("different-or-missing-cutoff")),
      ("baselineCutoffMs",O.number(old)),("candidateCutoffMs",O.number(new))]))
    case True{}:
      +before_rows = array_items(J.get(before,"rows"))
      +after_rows = array_items(J.get(after,"rows"))
      +coverage = J.obj([("baseline",J.get(before,"coverage")),("candidate",J.get(after,"coverage"))])
      candidates(index(before_rows,True{},Map.new(&2,ComparisonRow),0n),after_rows,old,coverage)

def documents(baseline: Maybe<&2,V.Json>, candidate: Maybe<&2,V.Json>) -> String:
  match baseline candidate:
    case Some{+before} Some{+after}:
      +old = number(before,"cutoffMs")
      +new = number(after,"cutoffMs")
      compare_snapshots(Bool.and(Nat.is_gt(old,0n),Nat.is_eq(old,new)),before,after,old,new)
    case _ _: J.print(J.obj([("status",J.str("invalid-snapshot"))]))

def compare_cutover(baseline: String, candidate: String) -> String:
  documents(J.parse(baseline),J.parse(candidate))
