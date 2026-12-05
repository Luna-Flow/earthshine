///|
/// Prefix of the environment variables Earthshine reads.
pub const EnvPrefix : String = "EARTHSHINE_"

///|
/// Prefixes of the variables earlier releases read, before the product became
/// Earthshine. `OPENSEEK_X` and `SEEKMOON_X` stand for `EARTHSHINE_X`.
pub let legacy_env_prefixes : ReadOnlyArray[String] = ["OPENSEEK_", "SEEKMOON_"]

///|
/// The current name of a legacy variable, or `None` when `name` carries no
/// legacy prefix.
pub fn current_env_name(name : String) -> String? {
  for prefix in legacy_env_prefixes {
    if name.has_prefix(prefix) && name.length() > prefix.length() {
      return Some(
        EnvPrefix +
        name.unsafe_substring(start=prefix.length(), end=name.length()),
      )
    }
  }
  None
}

///|
/// The assignments that make legacy variables in `vars` visible under their
/// current names: one `(EARTHSHINE_X, value)` per legacy `OPENSEEK_X` or
/// `SEEKMOON_X` whose current name is unset. A current name that is already
/// set wins; when both legacy spellings are set, `OPENSEEK_X` wins.
pub fn legacy_env_fallbacks(
  vars : Map[String, String],
) -> Array[(String, String)] {
  let adopted : Map[String, String] = Map([])
  for prefix in legacy_env_prefixes {
    for name, value in vars {
      guard name.has_prefix(prefix) && current_env_name(name) is Some(current) else {
        continue
      }
      if vars.contains(current) || adopted.contains(current) {
        continue
      }
      adopted[current] = value
    }
  }
  let result = []
  for name, value in adopted {
    result.push((name, value))
  }
  result
}

///|
/// Read the legacy `OPENSEEK_*` and `SEEKMOON_*` variables of this process as
/// their `EARTHSHINE_*` names. Each entry point calls this once at startup,
/// before it reads any variable. It sets every unset `EARTHSHINE_X` from its
/// legacy spelling, then unsets the legacy names, so the process and the
/// children it starts see each setting under one name only. A child
/// environment that removes `EARTHSHINE_X` therefore cannot be refilled from an
/// inherited `OPENSEEK_X`.
pub fn adopt_legacy_env() -> Unit {
  let vars = @sys.get_env_vars()
  for assignment in legacy_env_fallbacks(vars) {
    let (name, value) = assignment
    @sys.set_env_var(name, value)
  }
  for name, _ in vars {
    if current_env_name(name) is Some(_) {
      @sys.unset_env_var(name)
    }
  }
}

///|
/// Add the legacy `OPENSEEK_X` spelling of every `EARTHSHINE_X` in `env`, for
/// a child environment whose engine may predate the rename. The TUI's default
/// engine is the pinned upstream release, which reads only `OPENSEEK_*`; an
/// Earthshine engine reads the `EARTHSHINE_X` value, which wins over the copy.
/// An existing `OPENSEEK_X` is overwritten so both names carry one value.
pub fn add_legacy_env_names(env : Map[String, String]) -> Unit {
  let aliases = []
  for name, value in env {
    if name.has_prefix(EnvPrefix) && name.length() > EnvPrefix.length() {
      let suffix = name.unsafe_substring(
        start=EnvPrefix.length(),
        end=name.length(),
      )
      aliases.push((legacy_env_prefixes[0] + suffix, value))
    }
  }
  for assignment in aliases {
    let (name, value) = assignment
    env[name] = value
  }
}
