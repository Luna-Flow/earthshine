///|
/// The most slot files an endpoint directory holds. Each acquisition probes
/// every one of them, so the ceiling of a file-backed limiter is kept small;
/// an endpoint that serves more concurrent requests than this is limited here.
pub const MaxCeiling : Int32 = 64

///|
/// Where the per-endpoint directories live and the limiter numbers every
/// endpoint starts from.
#derive(Eq, Debug)
pub(all) struct SlotSettings {
  /// The directory that holds one directory per endpoint.
  root : String
  /// Where the limit starts, its ceiling, and how many successes in a row
  /// grow it by one.
  params : @resource.LimiterParams
  /// The admission factor: at most `limit * factor` admitted sessions on an
  /// endpoint at once.
  factor : Double
  /// How long a waiting request or session sleeps between two looks.
  poll_ms : Int32
}

///|
/// Settings rooted at `root` with the placeholder numbers: start at 2, a
/// ceiling of 16, one more slot after 8 successes in a row, factor 1, a
/// look every 250 ms.
pub fn SlotSettings::default(root : String) -> SlotSettings {
  {
    root,
    params: { start: 2, ceiling: 16, increase_after: 8, },
    factor: 1.0,
    poll_ms: 250,
  }
}

///|
/// Settings from the environment, or `None` when model slots are switched
/// off (`EARTHSHINE_MODEL_SLOTS=off`) or there is no home directory to keep
/// them in. `EARTHSHINE_SLOTS_DIR` overrides the root
/// (`~/.earthshine/endpoints`); `EARTHSHINE_MODEL_SLOTS_START`,
/// `EARTHSHINE_MODEL_SLOTS_CEILING`, `EARTHSHINE_MODEL_SLOTS_INCREASE_AFTER`
/// and `EARTHSHINE_ADMISSION_FACTOR` override the numbers. A value that does
/// not parse keeps the default; the ceiling is capped at `MaxCeiling`.
pub fn SlotSettings::from_env() -> SlotSettings? {
  let get = (name : String) => {
    match @env.get_env_var(name) {
      Some(value) if !value.is_blank() => Some(value.trim().to_owned())
      _ => None
    }
  }
  if get("EARTHSHINE_MODEL_SLOTS") is Some(value) &&
    value.to_lower() is ("off" | "0" | "false" | "no") {
    return None
  }
  let root = match get("EARTHSHINE_SLOTS_DIR") {
    Some(dir) => dir
    None =>
      match @product.home_dir() {
        Some(home) => "\{@product.user_dir(home)}/endpoints"
        None => return None
      }
  }
  let base = SlotSettings::default(root)
  let int = (name : String, fallback : Int32) => {
    match get(name) {
      Some(text) => positive(@string.parse_int(text) catch { _ => 0 }, fallback)
      None => fallback
    }
  }
  let factor = match get("EARTHSHINE_ADMISSION_FACTOR") {
    Some(text) =>
      match (@string.parse_double(text) catch { _ => 0.0 }) {
        value if value > 0.0 => value
        _ => base.factor
      }
    None => base.factor
  }
  let ceiling = int("EARTHSHINE_MODEL_SLOTS_CEILING", base.params.ceiling).min(
    MaxCeiling,
  )
  Some({
    ..base,
    params: {
      start: int("EARTHSHINE_MODEL_SLOTS_START", base.params.start).min(ceiling),
      ceiling,
      increase_after: int(
        "EARTHSHINE_MODEL_SLOTS_INCREASE_AFTER",
        base.params.increase_after,
      ),
    },
    factor,
  })
}

///|
fn positive(value : Int32, fallback : Int32) -> Int32 {
  if value > 0 {
    value
  } else {
    fallback
  }
}

///|
/// The directory name of the endpoint `url` serves: its host and port, with
/// anything but letters, digits, `.` and `_` replaced by `-`. Requests to two
/// paths on one host share its limit, since the limit belongs to the server.
/// `https://api.deepseek.com/chat/completions` is `api.deepseek.com-443`.
pub fn endpoint_key(url : String) -> String {
  let (scheme, rest) = match url.split_once("://") {
    Some((scheme, rest)) => (scheme.to_lower(), rest.to_owned())
    None => ("https", url)
  }
  let authority = match rest.split_once("/") {
    Some((authority, _)) => authority.to_owned()
    None => rest
  }
  // Credentials in the authority are never part of the name.
  let authority = match authority.rev_split_once("@") {
    Some((_, host)) => host.to_owned()
    None => authority
  }
  let authority = if authority.contains(":") {
    authority
  } else if scheme == "http" {
    authority + ":80"
  } else {
    authority + ":443"
  }
  let key = StringBuilder()
  for ch in authority.to_lower() {
    if ch is ('a'..<='z' | '0'..<='9' | '.' | '_') {
      key.write_char(ch)
    } else {
      key.write_char('-')
    }
  }
  let key = key.to_string()
  if key.is_empty() {
    "unknown"
  } else {
    key
  }
}
