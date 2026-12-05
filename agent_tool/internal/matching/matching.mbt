///|
/// Normalize CRLF (`\r\n`) to LF (`\n`) for matching purposes. Returns
/// the normalized content and an offset map: `offset_map[i]` = position in
/// the original content corresponding to normalized position `i`. Use this
/// to map match offsets found in the normalized content back to the
/// original content for the actual replacement.
pub fn normalize_content_for_matching(
  content : String,
) -> (String, Array[Int32]) {
  let result = StringBuilder()
  let map : Array[Int32] = []
  let mut i = 0
  while i < content.length() {
    map.push(i)
    if i + 1 < content.length() && content[i] == '\r' && content[i + 1] == '\n' {
      result.write_char('\n')
      i += 2
    } else {
      result.write_string(content.unsafe_substring(start=i, end=i + 1))
      i += 1
    }
  }
  (result.to_string(), map)
}

///|
/// Replace curly/smart quotes with straight quotes for matching.
/// Curly quotes cannot be output by language models, so this normalization
/// bridges the gap between what the model can produce and what the file
/// actually contains.
pub fn normalize_quotes(s : String) -> String {
  s
  .replace_all(old="\u{2018}", new="'")
  .replace_all(old="\u{2019}", new="'")
  .replace_all(old="\u{201C}", new="\"")
  .replace_all(old="\u{201D}", new="\"")
}

///|
/// Find a match after normalizing both `body` and `needle` with
/// `normalize_quotes`. The returned offset is in the original (un-quote-
/// normalized) body, because quote normalization does not change character
/// positions (curly and straight quotes are both single characters).
pub fn find_quote_normalized_match(body : String, needle : String) -> Int32? {
  let norm_body = normalize_quotes(body)
  let norm_needle = normalize_quotes(needle)
  norm_body.find(norm_needle)
}

///|
/// Give `new_string` the line endings of `content`: when the file's first
/// line ends in CRLF, every bare LF in `new_string` becomes CRLF, so a
/// replacement written with LF (as matching allows) does not leave a CRLF
/// file with mixed endings. CRLF already present is kept, and an LF file or
/// a file without a line break leaves `new_string` unchanged.
pub fn adapt_line_endings(content : String, new_string : String) -> String {
  guard content.find("\n") is Some(first) &&
    first > 0 &&
    content[first - 1] == '\r' &&
    new_string.contains("\n") else {
    return new_string
  }
  let out = StringBuilder()
  for i in 0..<new_string.length() {
    if new_string[i] == '\n' && (i == 0 || new_string[i - 1] != '\r') {
      out.write_char('\r')
    }
    out.write_string(new_string.unsafe_substring(start=i, end=i + 1))
  }
  out.to_string()
}
