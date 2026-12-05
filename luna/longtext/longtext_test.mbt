///|
struct MemSink {
  files : Array[(String, String)]
  fail : Bool
}

///|
fn MemSink::new() -> MemSink {
  { files: [], fail: false, }
}

///|
impl @longtext.Sink for MemSink with fn write(self, name, text) {
  if self.fail {
    raise SinkFailed(name~, detail="disk full")
  }
  let path = "/artifacts/\{name}.md"
  self.files.push((path, text))
  path
}

///|
fn[T] attempt(
  f : () -> T raise @longtext.LongTextError,
) -> @longtext.LongTextError? {
  try {
    ignore(f())
    None
  } catch {
    e => Some(e)
  }
}

///|
let budget : @longtext.Budget = { inline_chars: 40, }

///|
fn long_text() -> String {
  let ls = []
  for i in 1..<=30 {
    ls.push("line \{i}")
  }
  ls.join("\n")
}

///|
test "short handover travels inline and unchanged" {
  let sink = MemSink::new()
  let h = @longtext.hand_over(sink, budget, "r", "short", None)
  assert_eq(h, Inline(text="short"))
  assert_eq(sink.files.length(), 0)
}

///|
test "long handover without summary is written and carries a reading guide" {
  let sink = MemSink::new()
  let text = "# Title\n" + long_text()
  let h = @longtext.hand_over(sink, budget, "report", text, None)
  guard h is File(path~, summary~, guide~) else { fail("expected File") }
  assert_eq(path, "/artifacts/report.md")
  assert_eq(summary, None)
  assert_eq(guide.lines, 31)
  assert_eq(guide.outline, [(1, "Title", 1)])
  assert_eq(sink.files[0].1, text)
  let n = h.notice()
  assert_true(n.contains("/artifacts/report.md"))
  assert_true(n.contains("you may add one"))
}

///|
test "long handover with summary is written whole and travels as path, summary and guide" {
  let sink = MemSink::new()
  let h = @longtext.hand_over(
    sink,
    budget,
    "report",
    long_text(),
    Some("thirty lines"),
  )
  guard h is File(path~, summary~, guide~) else { fail("expected File") }
  assert_eq(path, "/artifacts/report.md")
  assert_eq(summary, Some("thirty lines"))
  assert_eq(guide, @longtext.guide(Prose, long_text()))
  assert_eq(sink.files[0].1, long_text())
  assert_true(!h.notice().contains("you may add one"))
}

///|
test "sink failure is a structured error" {
  let sink : MemSink = { files: [], fail: true, }
  let r = attempt(() => {
    @longtext.hand_over(sink, budget, "r", long_text(), Some("s"))
  })
  assert_true(r is Some(SinkFailed(name="r", detail="disk full")))
}

///|
test "give writes the whole text; head ends at a line boundary and fits" {
  let sink = MemSink::new()
  let g = @longtext.give(sink, budget, "in", Prose, long_text())
  guard g is WrittenToFile(head~, path~, guide~) else {
    fail("expected WrittenToFile")
  }
  assert_eq(path, "/artifacts/in.md")
  assert_eq(sink.files[0].1, long_text())
  assert_true(head.length() <= 40)
  assert_true(long_text().has_prefix(head + "\n"))
  assert_eq(head, "line 1\nline 2\nline 3\nline 4\nline 5")
  assert_eq(guide.lines, 30)
  assert_eq(guide.chars, long_text().length())
}

///|
test "give inline when it fits, and head is empty when no line fits" {
  let sink = MemSink::new()
  assert_eq(@longtext.give(sink, budget, "x", Prose, "hi"), Inline(text="hi"))
  let tiny : @longtext.Budget = { inline_chars: 3, }
  let g = @longtext.give(sink, tiny, "x", Prose, "long line here\nb")
  assert_true(g is WrittenToFile(head="", ..))
}

///|
test "person words are never shortened except through the file path" {
  let sink = MemSink::new()
  let text = long_text()
  match @longtext.give(sink, budget, "words", PersonWords, text) {
    WrittenToFile(path~, head~, ..) => {
      assert_eq(path, "/artifacts/words.md")
      assert_eq(sink.files[0].1, text)
      assert_true(text.has_prefix(head))
    }
    Inline(..) => fail("expected WrittenToFile")
  }
  let short = "all of it"
  assert_eq(
    @longtext.give(MemSink::new(), budget, "w", PersonWords, short),
    Inline(text=short),
  )
}

///|
test "outline ignores hash lines inside code fences" {
  let text = "# Title\ntext\n```\n# not a heading\n```\n## Part\n#nospace\n~~~\n## also not\n~~~\n### Deep"
  let g = @longtext.guide(Prose, text)
  assert_eq(g.outline, [(1, "Title", 1), (2, "Part", 6), (3, "Deep", 11)])
  assert_eq(g.first, [])
  assert_eq(g.errors, [])
}

///|
test "log guide lists first, last and error lines with line numbers" {
  let ls = []
  for i in 1..<=20 {
    ls.push("ok \{i}")
  }
  ls[6] = "ERROR: boom"
  ls[11] = "thread panic at x"
  ls[19] = "FAILED test"
  let g = @longtext.guide(Log, ls.join("\n") + "\n")
  assert_eq(g.lines, 20)
  assert_eq(g.first, ["ok 1", "ok 2", "ok 3", "ok 4", "ok 5"])
  assert_eq(g.last, ["ok 16", "ok 17", "ok 18", "ok 19", "FAILED test"])
  assert_eq(g.errors, [
    (7, "ERROR: boom"),
    (12, "thread panic at x"),
    (20, "FAILED test"),
  ])
  let r = @longtext.render_guide(g, "/a/log.md")
  assert_true(r.contains("/a/log.md"))
  assert_true(r.contains("line 7: ERROR: boom"))
  assert_true(r.contains("Last lines (line 16 on)"))
}

///|
test "short log: first and last do not repeat" {
  let g = @longtext.guide(Log, "a\nb\nc")
  assert_eq(g.first, ["a", "b", "c"])
  assert_eq(g.last, [])
}

///|
test "render guide notes unlisted error lines" {
  let ls = []
  for i in 1..<=30 {
    ls.push("error \{i}")
  }
  let r = @longtext.render_guide(@longtext.guide(Log, ls.join("\n")), "/p")
  assert_true(r.contains("10 more error lines"))
}

///|
test "read_range reads lines and clips at the end" {
  let t = long_text()
  assert_eq(@longtext.read_range(t, 2, 2), "line 2\nline 3")
  assert_eq(@longtext.read_range(t, 29, 10), "line 29\nline 30")
}

///|
test "read_range out of range says the valid range" {
  let t = long_text()
  let r = attempt(() => @longtext.read_range(t, 31, 1))
  guard r is Some(e) else { fail("expected error") }
  assert_true(e is RangeOutOfBounds(from_line=31, count=1, lines=30))
  assert_true(@vocab.Explain::constraint(e).contains("1 to 30"))
  assert_true(@vocab.Explain::next_step(e).contains("between 1 and 30"))
  assert_true(attempt(() => @longtext.read_range(t, 0, 1)) is Some(_))
  assert_true(attempt(() => @longtext.read_range(t, 1, 0)) is Some(_))
  assert_true(attempt(() => @longtext.read_range("", 1, 1)) is Some(_))
}

///|
test "a blank summary counts as no summary" {
  for s in ["", "   ", "\n\t "] {
    let sink = MemSink::new()
    let h = @longtext.hand_over(sink, budget, "report", long_text(), Some(s))
    assert_true(h is File(summary=None, ..))
    assert_eq(sink.files.length(), 1)
  }
}

///|
test "read_range with a huge count reads to the end" {
  let t = long_text()
  assert_eq(
    @longtext.read_range(t, 2, 2147483647),
    @longtext.read_range(t, 2, 29),
  )
  assert_eq(@longtext.read_range(t, 30, 2147483647), "line 30")
}

///|
test "range error text does not say must" {
  let e : @longtext.LongTextError = RangeOutOfBounds(
    from_line=31,
    count=1,
    lines=30,
  )
  assert_true(!@vocab.Explain::constraint(e).contains("must"))
}
