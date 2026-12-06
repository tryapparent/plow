import Base
import ../runtime/json.bend as W
import ./codex.bend as C
import ./pricing.bend as P

type Prior is Data:
  NoPrior{}
  Prior{total: Nat, last: String}

type Decision is Data:
  Count{estimate: P.Estimate, gap: Bool}
  Repeated{}
  Uncertain{reason: String}

def counter(value: Maybe<&2,Nat>) -> String:
  match value:
    case Some{n}: Nat.show(n)
    case None{}: "?"

def signature(+last: W.Value) -> String:
  String.concat([
    counter(W.clock(last,"input_tokens")),":",counter(W.clock(last,"cached_input_tokens")),":",
    counter(W.clock(last,"cache_write_input_tokens")),":",counter(W.clock(last,"output_tokens")),":",
    counter(W.clock(last,"reasoning_output_tokens")),":",counter(W.clock(last,"total_tokens"))])

def advance(progress: Cmp, +last: String, previous: String, difference: Cmp, estimate: P.Estimate) -> Decision:
  match progress difference:
    case LT{} _: Uncertain{"cumulative_decreased"}
    case EQ{} _: Bool.pick(Decision,String.eq(last,previous),Repeated{},Uncertain{"cumulative_conflict"})
    case GT{} LT{}: Uncertain{"last_exceeds_cumulative_change"}
    case GT{} EQ{}: Count{estimate,False{}}
    case GT{} GT{}: Count{estimate,True{}}

def first(comparison: Cmp, fork: Bool, estimate: P.Estimate) -> Decision:
  match comparison fork:
    case LT{} _: Uncertain{"last_exceeds_cumulative_total"}
    case _ True{}: Uncertain{"fork_without_prior_usage"}
    case EQ{} False{}: Count{estimate,False{}}
    case GT{} False{}: Count{estimate,True{}}

def decide(prior: Prior, total: Maybe<&2,Nat>, delta: Maybe<&2,Nat>, +last: String, fork: Bool,
    estimate: P.Estimate) -> Decision:
  match prior total delta:
    case Prior{+old,prev} Some{+current} Some{amount}:
      advance(Nat.cmp(current,old),last,prev,Nat.cmp(Nat.sub(current,old),amount),estimate)
    case NoPrior{} Some{+current} Some{amount}:
      first(Nat.cmp(current,amount),fork,estimate)
    case _ _ _: Uncertain{"unknown_cumulative_usage"}

def reconcile(prior: Prior, +receipt: W.Value) -> Decision:
  +last = W.at(receipt,"last")
  decide(prior,W.clock(W.at(receipt,"cumulative"),"total_tokens"),W.clock(last,"total_tokens"),signature(last),
    W.named(W.field(receipt,"forkedFromSessionId")),C.estimate(receipt))

def compaction(last: Maybe<&2,Nat>, receipt: W.Value) -> Decision:
  match last:
    case Some{1n+_}: Count{C.estimate(receipt),False{}}
    case _: Uncertain{"unknown_cumulative_usage"}
