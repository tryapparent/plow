import Base

type Usage is Data:
  Usage{input: Nat, cached: Nat, output: Nat}

type Estimate is Data:
  Estimated{usdNano: Nat}
  Unpriced{reason: String}

type Rates is Data:
  Rates{input: Nat, cached: Nat, output: Nat}
  Unsupported{}

def revision() -> String:
  "openai-standard-short-text-2026-12-01"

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

def short_context(eligible: Bool, usage: Usage, rate: Rates) -> Estimate:
  match eligible:
    case False{}: Unpriced{"unsupported_context"}
    case True{}: estimate(usage,rate)

def price(provider: String, model: String, usage: Usage) -> Estimate:
  match usage:
    case Usage{+input,cached,output}:
      short_context(Nat.is_lt(input,272000n),Usage{input,cached,output},rates(provider,model))
