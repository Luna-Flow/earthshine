///|
fn is_hex_char(c : Char) -> Bool {
  c.is_ascii_digit() || (c >= 'a' && c <= 'f')
}

///|
fn is_alnum(c : Char) -> Bool {
  c.is_ascii_digit() || (c >= 'a' && c <= 'z')
}

///|
fn is_space(c : Char) -> Bool {
  c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

///|
fn is_path_end(c : Char) -> Bool {
  is_space(c) ||
  c == ')' ||
  c == ']' ||
  c == '}' ||
  c == ',' ||
  c == ';' ||
  c == '"' ||
  c == '\'' ||
  c == '`'
}

///|
fn is_path_start_context(prev : Char?) -> Bool {
  match prev {
    None => true
    Some(p) =>
      is_space(p) ||
      p == '(' ||
      p == '[' ||
      p == '{' ||
      p == '=' ||
      p == ',' ||
      p == ':' ||
      p == ';' ||
      p == '"' ||
      p == '\'' ||
      p == '`'
  }
}

///|
/// Lowercases the text and replaces what differs from run to run by a
/// placeholder: quoted strings, absolute paths, hex runs and numbers. Space
/// is collapsed. The same error from two runs gives the same signature.
pub fn normalise_error(text : String) -> String {
  let cs : Array[Char] = []
  for c in text.to_lower() {
    cs.push(c)
  }
  let n = cs.length()
  let out = StringBuilder()
  let mut i = 0
  while i < n {
    let c = cs[i]
    let prev : Char? = if i == 0 { None } else { Some(cs[i - 1]) }
    if (c == '"' || c == '`' || c == '\'') && quote_closes(cs, i) is Some(j) {
      out.write_string("<str>")
      i = j + 1
    } else if c == '/' &&
      i + 1 < n &&
      !is_space(cs[i + 1]) &&
      is_path_start_context(prev) {
      i = skip_path(cs, i)
      out.write_string("<path>")
    } else if is_alnum(c) &&
      i + 2 < n &&
      cs[i + 1] == ':' &&
      (cs[i + 2] == '\\' || cs[i + 2] == '/') &&
      is_path_start_context(prev) {
      i = skip_path(cs, i)
      out.write_string("<path>")
    } else if is_alnum(c) {
      let mut j = i
      while j < n && is_alnum(cs[j]) {
        j += 1
      }
      i = write_token(cs, i, j, out)
    } else {
      out.write_char(c)
      i += 1
    }
  }
  collapse_space(out.to_string())
}

///|
/// The index of the quote that closes the one at `i`, if the quote opens a
/// string and not an apostrophe.
fn quote_closes(cs : Array[Char], i : Int32) -> Int32? {
  let q = cs[i]
  if q == '\'' && i > 0 && is_alnum(cs[i - 1]) {
    return None
  }
  let mut j = i + 1
  while j < cs.length() {
    if cs[j] == q && (q != '\'' || j + 1 == cs.length() || !is_alnum(cs[j + 1])) {
      return Some(j)
    }
    j += 1
  }
  None
}

///|
/// The index after the path that starts at `i`; trailing punctuation stays
/// outside the path.
fn skip_path(cs : Array[Char], i : Int32) -> Int32 {
  let mut j = i
  while j < cs.length() && !is_path_end(cs[j]) {
    j += 1
  }
  while j > i + 1 && (cs[j - 1] == '.' || cs[j - 1] == ':') {
    j -= 1
  }
  j
}

///|
/// Writes the token `cs[i:j]`, a run of letters and digits, and returns where
/// to go on.
fn write_token(
  cs : Array[Char],
  i : Int32,
  j : Int32,
  out : StringBuilder,
) -> Int32 {
  let len = j - i
  let mut all_hex = true
  let mut has_digit = false
  let mut all_digit = true
  for k in i..<j {
    if !is_hex_char(cs[k]) {
      all_hex = false
    }
    if cs[k].is_ascii_digit() {
      has_digit = true
    } else {
      all_digit = false
    }
  }
  if all_digit {
    let mut e = j
    while e + 1 < cs.length() &&
          (cs[e] == '.' || cs[e] == ',') &&
          cs[e + 1].is_ascii_digit() {
      e += 1
      while e < cs.length() && cs[e].is_ascii_digit() {
        e += 1
      }
    }
    out.write_string("<n>")
    return e
  }
  let mut rest_hex = true
  for k in (i + 2)..<j {
    if !is_hex_char(cs[k]) {
      rest_hex = false
    }
  }
  let zero_x = len > 2 && cs[i] == '0' && cs[i + 1] == 'x' && rest_hex
  if zero_x || (all_hex && len >= 6 && (len >= 8 || has_digit)) {
    out.write_string("<hex>")
    return j
  }
  if cs[i].is_ascii_digit() {
    let mut k = i
    while k < j && cs[k].is_ascii_digit() {
      k += 1
    }
    out.write_string("<n>")
    for m in k..<j {
      out.write_char(cs[m])
    }
    return j
  }
  for m in i..<j {
    out.write_char(cs[m])
  }
  j
}

///|
/// The error signature keyword of a raw error text.
pub fn error_sig(text : String) -> Keyword {
  ErrorSig(normalise_error(text))
}

///|
/// Splits on whitespace and joins with single spaces.
fn collapse_space(text : String) -> String {
  let words : Array[String] = []
  let cur = StringBuilder()
  let mut has = false
  for c in text {
    if is_space(c) {
      if has {
        words.push(cur.to_string())
        cur.reset()
        has = false
      }
    } else {
      cur.write_char(c)
      has = true
    }
  }
  if has {
    words.push(cur.to_string())
  }
  words.join(" ")
}
