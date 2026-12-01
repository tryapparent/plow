import Base
import ../runtime/json.bend as W
import ./pricing.bend as P

def priced(provider: String, model: String, +input: Nat, +cached: Nat, +output: Nat) -> P.Estimate:
  Bool.pick(P.Estimate,Nat.is_le(cached,input),P.price(provider,model,P.Usage{input,cached,output}),
    P.Unpriced{"invalid_cached_input"})

def reasoning(included: W.Value, reasoning: Maybe<&2,Nat>, provider: String, model: String, input: Nat, cached: Nat,
    +output: Nat) -> P.Estimate:
  match included reasoning:
    case W.BoolValue{True{}} Some{amount}:
      Bool.pick(P.Estimate,Nat.is_le(amount,output),priced(provider,model,input,cached,output),
        P.Unpriced{"invalid_reasoning_output"})
    case W.BoolValue{True{}} None{}: priced(provider,model,input,cached,output)
    case W.BoolValue{False{}} Some{amount}: priced(provider,model,input,cached,Nat.add(output,amount))
    case _ Some{0n}: priced(provider,model,input,cached,output)
    case _ _: P.Unpriced{"unknown_reasoning_semantics"}

def counters(input: Maybe<&2,Nat>, cached: Maybe<&2,Nat>, output: Maybe<&2,Nat>, writes: Maybe<&2,Nat>,
    +last: W.Value, included: W.Value, provider: String, model: String) -> P.Estimate:
  match input cached output writes:
    case Some{i} Some{c} Some{o} Some{0n}:
      reasoning(included,W.clock(last,"reasoning_output_tokens"),provider,model,i,c,o)
    case _ _ _ Some{1n+_}: P.Unpriced{"unsupported_cache_write"}
    case _ _ _ _: P.Unpriced{"unknown_usage"}

def estimate(+receipt: W.Value) -> P.Estimate:
  +last = W.at(receipt,"last")
  counters(W.clock(last,"input_tokens"),W.clock(last,"cached_input_tokens"),W.clock(last,"output_tokens"),
    W.clock(last,"cache_write_input_tokens"),last,W.at(receipt,"lastIncludesReasoning"),
    W.field(receipt,"provider"),W.field(receipt,"model"))
