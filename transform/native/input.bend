import Base
import 0x597f8af3f77d8983aacfa076df42d235/main.bend as J
import 0x597f8af3f77d8983aacfa076df42d235/src/value.bend as V
import ../runtime/json.bend as W

def object(value: W.Value) -> List<&2,W.Field>:
  match value:
    case W.ObjectValue{fields}: fields
    case _: []

def wire(+depth: Nat, v: V.Json) -> W.Value:
  match depth v:
    case 0n _: W.NullValue{}
    case 1n+d V.JBool{b}: W.BoolValue{b}
    case 1n+d V.JNum{n}: W.NumericValue{n}
    case 1n+d V.JStr{s}: W.StringValue{s}
    case 1n+d V.JSpan{s,+n}: W.StringValue{V.span.str(s,n,U32.is_zero(n))}
    case 1n+d V.JArr{items}: W.ArrayValue{W.rows(wire(depth,items))}
    case 1n+d V.JObj{pairs}: W.ObjectValue{object(wire(depth,pairs))}
    case 1n+d V.JCons{item,rest}: W.ArrayValue{wire(d,item) <> W.rows(wire(depth,rest))}
    case 1n+d V.JPair{k,item,rest}: W.ObjectValue{W.Field{k,wire(d,item)} <> object(wire(depth,rest))}
    case 1n+d V.JBind{s,+n,item,rest}:
      +k = V.span.str(s,n,U32.is_zero(n))
      W.ObjectValue{W.Field{k,wire(d,item)} <> object(wire(depth,rest))}
    case _ _: W.NullValue{}

def fingerprint(enabled: Bool, item: V.Json) -> String:
  match enabled:
    case True{}: J.print(item)
    case False{}: ""

def selected_field(+doc: V.Json, +key: String) -> W.Field:
  W.Field{key,wire(1n,J.get(doc,key))}

def nested_field(+doc: V.Json, +key: String) -> W.Field:
  W.Field{key,wire(8n,J.get(doc,key))}

def metadata(+doc: V.Json) -> W.Value:
  W.ObjectValue{[
    selected_field(doc,"mode"),selected_field(doc,"cutoffMs"),selected_field(doc,"windowStartMs"),
    selected_field(doc,"observedMs"),selected_field(doc,"partial"),selected_field(doc,"t3Partial"),
    selected_field(doc,"t3WindowStartMs"),selected_field(doc,"usageWindowStartMs"),selected_field(doc,"usagePartial"),
    selected_field(doc,"ciPartial"),selected_field(doc,"ciRetriesPartial"),
    selected_field(doc,"retryInvestigationEvidence"),selected_field(doc,"retryTargetPartial"),
    selected_field(doc,"traceCutoffMs"),selected_field(doc,"spendCutoffMs"),selected_field(doc,"comparisonWindowStartMs"),
    selected_field(doc,"modelWindowStartMs"),selected_field(doc,"modelCutoffMs"),
    nested_field(doc,"runBindings"),nested_field(doc,"modelReceipts")]}

def rows(+encoded: Bool, items: List<&2,V.Json>) -> List<&2,W.InputRow>:
  match items:
    case []: []
    case +item <> rest: W.InputRow{fingerprint(encoded,item),wire(33n,item)} <> rows(encoded,rest)
