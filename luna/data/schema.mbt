///|
/// What the schema records about one attribute.
#derive(Eq, Debug)
pub(all) struct AttrSpec {
  name : String
  value_type : ValueType
  cardinality : Cardinality
  deprecated : Bool
}

///|
/// The declared attributes. The schema only grows: there is no removal.
pub struct Schema {
  priv specs : Map[String, AttrSpec]
}

///|
/// An empty schema.
pub fn Schema::new() -> Schema {
  { specs: Map([]), }
}

///|
/// Whether `name` is usable as a SQL identifier: `[a-z][a-z0-9_]*`.
pub fn is_identifier(name : String) -> Bool {
  if name.length() == 0 {
    return false
  }
  let mut first = true
  for c in name {
    let ok = if first {
      c >= 'a' && c <= 'z'
    } else {
      (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_'
    }
    if !ok {
      return false
    }
    first = false
  }
  true
}

///|
/// Declare an attribute. Declaring the same type and cardinality again is a
/// no-op; a different one is `Retyped`. A name that is not an identifier is
/// `BadIdentifier`, so every declared name can become a table name.
pub fn[T : Codec] Schema::declare_(
  self : Schema,
  attr : Attr[T],
) -> Unit raise DataError {
  if !is_identifier(attr.name) {
    raise BadIdentifier(name=attr.name)
  }
  let vt = T::value_type()
  match self.specs.get(attr.name) {
    Some(old) =>
      if old.value_type != vt || old.cardinality != attr.cardinality {
        raise Retyped(
          attr=attr.name,
          was_type=old.value_type,
          was_cardinality=old.cardinality,
          new_type=vt,
          new_cardinality=attr.cardinality,
        )
      }
    None =>
      self.specs[attr.name] = {
        name: attr.name,
        value_type: vt,
        cardinality: attr.cardinality,
        deprecated: false,
      }
  }
}

///|
/// Mark an attribute as deprecated. Old facts stay readable; the attribute is
/// never removed. Deprecating twice is a no-op.
pub fn Schema::deprecate(self : Schema, name : String) -> Unit raise DataError {
  match self.specs.get(name) {
    Some(old) => self.specs[name] = { ..old, deprecated: true, }
    None => raise UnknownAttribute(attr=name)
  }
}

///|
/// The spec of `name`, if declared.
pub fn Schema::spec(self : Schema, name : String) -> AttrSpec? {
  self.specs.get(name)
}

///|
/// All specs, in the order they were declared.
pub fn Schema::specs(self : Schema) -> Array[AttrSpec] {
  self.specs.values().collect()
}
