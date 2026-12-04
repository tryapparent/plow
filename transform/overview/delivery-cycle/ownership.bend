import Base
import ../../activity-ci.bend as Link
import ../../runtime/json.bend as W
import ../activity-input.bend as Input

type Associations is Data:
  Associations{pulls: Map<&2,Link.Link>, creators: Map<&2,Link.Link>, threads: Map<&2,Link.Link>, created: Map<&2,Nat>}

def insert_link(found: Map<&2,Link.Link> & Link.Link, key: String, thread: String) -> Map<&2,Link.Link>:
  match found:
    case (table,prior): Map.set(&2,Link.Link,table,key,Link.bind(prior,thread))

def remember_creation(found: Map<&2,Nat> & Nat, thread: String, +at: Nat) -> Map<&2,Nat>:
  match found:
    case (+table,+old):
      +first = Bool.pick(Nat,Nat.is_eq(old,0n),at,Nat.min(at,old))
      Bool.pick(Map<&2,Nat>,Nat.is_gt(at,0n),Map.set(&2,Nat,table,thread,first),table)

def register_link(valid: Bool, creator: Bool, +pr: String, +thread: String, at: Nat, links: Associations) -> Associations:
  match valid links:
    case True{} Associations{pulls,+creators,threads,created}:
      Associations{insert_link(Map.get(Link.Link,Link.Unlinked{},pulls,pr),pr,thread),
        Bool.pick(Map<&2,Link.Link>,creator,insert_link(Map.get(Link.Link,Link.Unlinked{},creators,pr),pr,thread),creators),
        insert_link(Map.get(Link.Link,Link.Unlinked{},threads,thread),thread,pr),
        remember_creation(Map.get(Nat,0n,created,thread),thread,at)}
    case _ links: links

def link(+row: W.Value, table: Associations) -> Associations:
  +repository = String.to_lower(W.field(row,"repository"))
  +pr = W.field(row,"prNumber")
  +thread = W.field(row,"threadId")
  +key = W.key(repository,pr)
  register_link(Bool.and(W.named(repository),Bool.and(W.named(pr),W.named(thread))),
    String.eq(W.field(row,"linkSource"),"created"),key,thread,Input.clock(row,"threadCreatedMs"),table)

def owner(creator: Link.Link, fallback: Link.Link) -> Link.Link:
  match creator:
    case Link.Unlinked{}: fallback
    case creator: creator

def empty() -> Associations:
  Associations{Map.new(&2,Link.Link),Map.new(&2,Link.Link),Map.new(&2,Link.Link),Map.new(&2,Nat)}
