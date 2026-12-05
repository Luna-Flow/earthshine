///|
/// Every way an operation of this package is refused. Each variant carries
/// the facts as labelled fields; `constraint` and `next_step` say what
/// stopped the act and what to do.
#derive(Eq, Debug)
pub(all) suberror DataError {
  UnknownAttribute(attr~ : String)
  WrongType(attr~ : String, expected~ : ValueType, got~ : ValueType)
  Retyped(
    attr~ : String,
    was_type~ : ValueType,
    was_cardinality~ : Cardinality,
    new_type~ : ValueType,
    new_cardinality~ : Cardinality,
  )
  NotCurrent(entity~ : EntityId, attr~ : String, value~ : Value)
  TimeWentBack(at~ : Int64, previous~ : Int64)
  DuplicateTx(tx~ : TxId)
  UnknownTx(tx~ : TxId)
  ChainBroken(at~ : Int32, tx~ : TxId)
  Unsafe(rule~ : Int32, variable~ : String)
  UnknownRelation(relation~ : String)
  ArityMismatch(relation~ : String, expected~ : Int32, got~ : Int32)
  TypeConflict(variable~ : String, first~ : ValueType, second~ : ValueType)
  BadIdentifier(name~ : String)
  DecodeFailed(binding~ : Map[String, Value])
  Unsupported(what~ : String)
}

///|
fn type_name(t : ValueType) -> String {
  match t {
    Str => "Str"
    Int => "Int"
    Bool => "Bool"
    Ref => "Ref"
    Time => "Time"
  }
}

///|
fn cardinality_name(c : Cardinality) -> String {
  match c {
    One => "One"
    Many => "Many"
  }
}

///|
/// The rule that stopped the act.
pub fn DataError::constraint(self : DataError) -> String {
  match self {
    UnknownAttribute(attr~) =>
      "attribute \{attr} is not declared in the schema, and only declared attributes can be written or queried"
    WrongType(attr~, expected~, got~) =>
      "attribute \{attr} holds \{type_name(expected)} values, not \{type_name(got)}"
    Retyped(attr~, was_type~, was_cardinality~, new_type~, new_cardinality~) =>
      "attribute \{attr} is declared as \{type_name(was_type)}/\{cardinality_name(was_cardinality)} and the schema only grows, so it cannot become \{type_name(new_type)}/\{cardinality_name(new_cardinality)}"
    NotCurrent(entity~, attr~, value~) =>
      "only a current fact can be retracted, and \{value_text(value)} is not a current value of \{attr} on \{entity.value}"
    TimeWentBack(at~, previous~) =>
      "transaction times do not decrease, and \{at} is earlier than the previous transaction at \{previous}"
    DuplicateTx(tx~) =>
      "a transaction id is used once, and \{tx.value} is already in the log"
    UnknownTx(tx~) => "the log has no transaction \{tx.value}"
    ChainBroken(at~, tx~) =>
      "a transaction hashes to its recorded hash and carries the hash of its predecessor, and transaction \{tx.value} at position \{at} does not"
    Unsafe(rule~, variable~) =>
      "every variable in a rule head or a NotEqual is bound by a Fact or Rel literal of the body, and \{variable} in rule \{rule} is not"
    UnknownRelation(relation~) =>
      "relation \{relation} is not the head of any rule"
    ArityMismatch(relation~, expected~, got~) =>
      "relation \{relation} has \{expected} arguments and was used with \{got}"
    TypeConflict(variable~, first~, second~) =>
      "variable \{variable} stands where \{type_name(first)} values live and where \{type_name(second)} values live, so no value can satisfy both"
    BadIdentifier(name~) =>
      "names that become SQL identifiers match [a-z][a-z0-9_]*, and \{name.escape()} does not"
    DecodeFailed(binding~) =>
      "a query result decodes into the requested type, and the binding \{binding_text(binding)} does not"
    Unsupported(what~) =>
      "the SQL compiler supports only linear self recursion, and \{what} is outside that"
  }
}

///|
/// What to do after the refusal.
pub fn DataError::next_step(self : DataError) -> String {
  match self {
    UnknownAttribute(attr~) =>
      "declare \{attr} on the schema first, or fix the attribute name"
    WrongType(expected~, ..) =>
      "write a \{type_name(expected)} value, or declare a new attribute for the other type"
    Retyped(attr~, ..) =>
      "keep the old declaration of \{attr}, or deprecate it and declare a new attribute under another name"
    NotCurrent(..) =>
      "read the current database value and retract a fact it holds, or drop the retraction"
    TimeWentBack(previous~, ..) =>
      "give this transaction a time of at least \{previous}"
    DuplicateTx(..) => "use a fresh transaction id"
    UnknownTx(..) => "pick a transaction id from the log's transactions"
    ChainBroken(..) =>
      "treat the log as damaged from that position and restore it from a copy that verifies"
    Unsafe(variable~, ..) =>
      "add a body literal that binds \{variable}, or remove it from the head"
    UnknownRelation(relation~) =>
      "add a rule with head \{relation}, or fix the relation name"
    ArityMismatch(expected~, ..) => "use exactly \{expected} arguments"
    TypeConflict(variable~, ..) =>
      "use a separate variable in place of \{variable} for each type, or compare only values of one type"
    BadIdentifier(..) =>
      "rename it with lowercase letters, digits and underscores, starting with a letter; variables follow the same rule as attributes"
    DecodeFailed(..) =>
      "fix the decoder or the program so the binding has the variables the decoder reads"
    Unsupported(..) =>
      "rewrite the program with one self reference per recursive rule, or evaluate it with the reference evaluator"
  }
}
