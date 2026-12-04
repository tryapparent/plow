import Base

type Value is Data:
  NullValue{}
  NumericValue{number: String}
  StringValue{text: String}
  BoolValue{value: Bool}
  ArrayValue{items: List<&2, Value>}
  ObjectValue{fields: List<&2, Field>}

type Field is Data:
  Field{key: String, value: Value}

type InputRow is Data:
  InputRow{encoded: String, value: Value}

def field_value(fields: List<&2, Field>, +key: String) -> Value:
  match fields:
    case []: NullValue{}
    case Field{label, value} <> rest:
      Bool.pick(Value, String.eq(key, label), value, field_value(rest, key))

def at(value: Value, key: String) -> Value:
  match value:
    case ObjectValue{fields}: field_value(fields, key)
    case _: NullValue{}

def text(value: Value) -> String:
  match value:
    case StringValue{value}: value
    case _: ""

def field(value: Value, key: String) -> String:
  text(at(value, key))

def rows(value: Value) -> List<&2, Value>:
  match value:
    case ArrayValue{items}: items
    case _: []

def nat(value: Value) -> Maybe<&2, Nat>:
  match value:
    case NumericValue{text}: Nat.read(text)
    case _: None{}

def clock(value: Value, key: String) -> Maybe<&2, Nat>:
  nat(at(value, key))

def bool(value: Value) -> Bool:
  match value:
    case BoolValue{on}: on
    case _: False{}

def flag(value: Value, key: String) -> Bool:
  bool(at(value, key))

def named(value: String) -> Bool:
  Bool.not(String.is_empty(value))

def prefer(+value: String, fallback: String) -> String:
  Bool.pick(String, named(value), value, fallback)

def key_part(+value: String) -> String:
  String.concat([Nat.show(String.length(value)), ":", value])

def key(a: String, b: String) -> String:
  String.concat([key_part(a), b])

def fallback(first: Maybe<&2, Nat>, second: Maybe<&2, Nat>) -> Maybe<&2, Nat>:
  match first:
    case Some{x}: Some{x}
    case None{}: second

def parallel_extension(+old: String, next: String) -> Bool:
  Bool.and(String.starts_with(old,"parallel|"),Bool.and(Bool.not(String.contains(old,";")),String.starts_with(next,String.append(old,";"))))

