///|
/// The id of an entity: a 26 character ULID.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct EntityId {
  value : String
}

///|
/// The id of a transaction: a 26 character ULID.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct TxId {
  value : String
}

///|
/// A point in time as milliseconds since the Unix epoch, for attributes of
/// type `Time`. The caller supplies it; nothing here reads a clock.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct Timestamp {
  ms : Int64
}

///|
/// A fact's value. There is no null: an absent value is an absent datom.
#derive(Eq, Compare, Hash, Debug)
pub(all) enum Value {
  Str(String)
  Int(Int64)
  Bool(Bool)
  Ref(EntityId)
  Time(Int64)
}

///|
/// The type tag of a `Value`, fixed per attribute by the schema.
#derive(Eq, Compare, Hash, Debug)
pub(all) enum ValueType {
  Str
  Int
  Bool
  Ref
  Time
}

///|
/// How many values an attribute holds for one entity at a time.
#derive(Eq, Compare, Hash, Debug)
pub(all) enum Cardinality {
  One
  Many
}

///|
/// The type tag of `v`.
pub fn Value::value_type(self : Value) -> ValueType {
  match self {
    Str(_) => Str
    Int(_) => Int
    Bool(_) => Bool
    Ref(_) => Ref
    Time(_) => Time
  }
}

///|
/// A MoonBit type that is stored as a `Value` of one fixed `ValueType`.
pub(open) trait Codec {
  fn value_type() -> ValueType
  fn to_value(Self) -> Value
  fn from_value(Value) -> Self?
}

///|
pub impl Codec for String with fn value_type() -> ValueType {
  Str
}

///|
pub impl Codec for String with fn to_value(self : String) -> Value {
  Str(self)
}

///|
pub impl Codec for String with fn from_value(v : Value) -> String? {
  match v {
    Str(s) => Some(s)
    _ => None
  }
}

///|
pub impl Codec for Int64 with fn value_type() -> ValueType {
  Int
}

///|
pub impl Codec for Int64 with fn to_value(self : Int64) -> Value {
  Int(self)
}

///|
pub impl Codec for Int64 with fn from_value(v : Value) -> Int64? {
  match v {
    Int(n) => Some(n)
    _ => None
  }
}

///|
pub impl Codec for Bool with fn value_type() -> ValueType {
  Bool
}

///|
pub impl Codec for Bool with fn to_value(self : Bool) -> Value {
  Bool(self)
}

///|
pub impl Codec for Bool with fn from_value(v : Value) -> Bool? {
  match v {
    Bool(b) => Some(b)
    _ => None
  }
}

///|
pub impl Codec for EntityId with fn value_type() -> ValueType {
  Ref
}

///|
pub impl Codec for EntityId with fn to_value(self : EntityId) -> Value {
  Ref(self)
}

///|
pub impl Codec for EntityId with fn from_value(v : Value) -> EntityId? {
  match v {
    Ref(e) => Some(e)
    _ => None
  }
}

///|
pub impl Codec for Timestamp with fn value_type() -> ValueType {
  Time
}

///|
pub impl Codec for Timestamp with fn to_value(self : Timestamp) -> Value {
  Time(self.ms)
}

///|
pub impl Codec for Timestamp with fn from_value(v : Value) -> Timestamp? {
  match v {
    Time(ms) => Some({ ms, })
    _ => None
  }
}

///|
/// A typed attribute name. Writing through `Attr[T]` with `T : Codec` means a
/// value of the wrong type does not compile.
pub struct Attr[T] {
  name : String
  cardinality : Cardinality
  priv type_tag : ValueType
  priv encode : (T) -> Value
}

///|
/// An attribute called `name`. The type `T` fixes the value type.
pub fn[T : Codec] Attr::new(
  name : String,
  cardinality : Cardinality,
) -> Attr[T] {
  {
    name,
    cardinality,
    type_tag: T::value_type(),
    encode: fn(x) { T::to_value(x) },
  }
}

///|
/// The value type that attribute `T` stores.
pub fn[T] Attr::value_type(self : Attr[T]) -> ValueType {
  self.type_tag
}

///|
let crockford : Array[Char] = [
  '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'A', 'B', 'C', 'D', 'E', 'F',
  'G', 'H', 'J', 'K', 'M', 'N', 'P', 'Q', 'R', 'S', 'T', 'V', 'W', 'X', 'Y', 'Z',
]

///|
/// A ULID: 26 characters of Crockford base32 holding 48 bits of time then 80
/// bits of entropy (the 64 given bits zero-extended). Ids sort by time. Only
/// the low 48 bits of `time_ms` are used. The caller supplies both inputs.
pub fn ulid(time_ms : Int64, entropy : UInt64) -> String {
  let hi = (time_ms.reinterpret_as_uint64() & 0xFFFFFFFFFFFFUL) << 16
  let lo = entropy
  let buf = StringBuilder()
  for k = 0; k < 26; k = k + 1 {
    let s = 5 * (25 - k)
    let digit : UInt64 = if s >= 64 {
      hi >> (s - 64)
    } else if s == 0 {
      lo
    } else {
      (lo >> s) | (hi << (64 - s))
    }
    buf.write_char(crockford[(digit & 31UL).to_int()])
  }
  buf.to_string()
}

///|
/// A short readable form of a value, for messages.
pub fn Value::to_text(self : Value) -> String {
  match self {
    Str(s) => s.escape()
    Int(n) => n.to_string()
    Bool(b) => b.to_string()
    Ref(e) => "ref:" + e.value
    Time(ms) => "time:" + ms.to_string()
  }
}

///|
fn value_text(v : Value) -> String {
  v.to_text()
}

///|
fn binding_text(b : Map[String, Value]) -> String {
  let parts = []
  for name, v in b {
    parts.push(name + "=" + v.to_text())
  }
  "{" + parts.join(", ") + "}"
}
