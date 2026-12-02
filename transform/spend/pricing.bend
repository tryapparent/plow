import Base

type Usage is Data:
  Usage{input: Nat, cached: Nat, output: Nat}

type Estimate is Data:
  Estimated{usdNano: Nat}
  Unpriced{reason: String}

type Rates is Data:
  Rates{input: Nat, cached: Nat, output: Nat}
  Unsupported{}

def priced(estimate: Estimate) -> Bool:
  match estimate:
    case Estimated{_}: True{}
    case _: False{}

def revision() -> String:
  "openai-standard-text-2026-12-02"

def rates(provider: String, model: String) -> Rates:
  match provider model:
    case "openai" "gpt-6.2-sol": Rates{2000n,100n,10000n}
    case "openai" "gpt-6.2-astra": Rates{8000n,400n,40000n}
    case _ _: Unsupported{}

def estimate(usage: Usage, rate: Rates) -> Estimate:
  match usage rate:
    case Usage{+input,+cached,output} Rates{i,c,o}:
      Estimated{Nat.add(Nat.mul(Nat.sub(input,cached),i),Nat.add(Nat.mul(cached,c),Nat.mul(output,o)))}
    case _ Unsupported{}: Unpriced{"unknown_price"}

def context_rate(long: Bool, rate: Rates) -> Rates:
  match long rate:
    case True{} Rates{input,cached,output}:
      Rates{Nat.mul(input,2n),Nat.mul(cached,2n),Nat.div(Nat.mul(output,3n),2n)}
    case _ rate: rate

def priced_context(valid: Bool, long: Bool, usage: Usage, rate: Rates) -> Estimate:
  match valid rate:
    case _ Unsupported{}: Unpriced{"unknown_price"}
    case False{} _: Unpriced{"unsupported_context"}
    case True{} rate: estimate(usage,context_rate(long,rate))

def price(provider: String, model: String, usage: Usage) -> Estimate:
  match usage:
    case Usage{+input,cached,output}:
      priced_context(Nat.is_le(input,922000n),Nat.is_gt(input,272000n),
        Usage{input,cached,output},rates(provider,model))
