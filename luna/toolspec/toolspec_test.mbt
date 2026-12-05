///|
fn named(name : String) -> @toolspec.ToolSpec raise {
  for t in @toolspec.catalogue() {
    if t.name == name {
      return t
    }
  }
  fail("no tool \{name}")
}

///|
fn spec(
  name : String,
  description : String,
  right : Bool,
) -> @toolspec.ToolSpec {
  { name, layer: Task, args: [], description, right, control: false, }
}

///|
test "the catalogue lints clean" {
  assert_eq(@toolspec.lint(@toolspec.catalogue()), [])
}

///|
test "the catalogue holds the architecture table" {
  let names = @toolspec.catalogue().map(fn(t) { t.name })
  let expected = [
    "leave", "come_back", "farewell", "open", "send", "block", "unblock", "announce_held",
    "ask", "note", "remember", "recall_details", "compact", "write_down", "remind",
    "confirm", "seal", "limits", "run", "record", "propose", "report", "decline",
    "rescope",
  ]
  assert_eq(names, expected)
}

///|
test "rights are marked, and only leave is a control tool" {
  for name in @toolspec.rights {
    assert_true(named(name).right)
  }
  for t in @toolspec.catalogue() {
    assert_eq(t.right, @toolspec.rights.contains(t.name))
    assert_eq(t.control, t.name == "leave")
  }
}

///|
test "descriptions have no em dash and the decline text is the architecture's" {
  for t in @toolspec.catalogue() {
    assert_false(t.description.contains("\u{2014}"))
    assert_false(t.description.is_empty())
  }
  assert_true(
    named("decline").description.has_prefix(
      "The task ends as declined. This is an ordinary outcome and changes nothing about how you are treated.",
    ),
  )
}

///|
test "forbidden phrases are flagged" {
  let ok = "Does it. Next, it is stored."
  assert_eq(
    @toolspec.lint([spec("a", "You must do it. Next, it is stored.", false)]).filter(fn(
        l,
      ) {
        l is MustWord(..)
      },
    ),
    [MustWord(tool="a", word="must")],
  )
  let l = @toolspec.lint([
    spec("a", ok + " Use it only if necessary.", false),
    spec("b", ok + " As a last resort, then.", false),
    spec("c", ok + " Mustard is fine.", false),
  ]).filter(fn(l) { l is MustWord(..) })
  assert_eq(l, [
    MustWord(tool="a", word="only if necessary"),
    MustWord(tool="b", word="as a last resort"),
  ])
}

///|
test "a description without what happens next is flagged" {
  let l = @toolspec.lint([spec("a", "Reads a message.", false)])
  assert_true(l.contains(MissingWhatNext(tool="a")))
}

///|
test "a missing or unmarked right is flagged" {
  let cat = @toolspec.catalogue()
  let without = cat.filter(fn(t) { t.name != "block" })
  assert_eq(@toolspec.lint(without), [RightMissing(tool="block")])
  let unmarked = cat.map(fn(t) {
    if t.name == "note" {
      { ..t, right: false, }
    } else {
      t
    }
  })
  assert_eq(@toolspec.lint(unmarked), [RightMissing(tool="note")])
}

///|
test "seal does not promise use of what it keeps" {
  let d = named("seal").description
  assert_true(!d.contains("still use"))
  assert_true(d.contains("kept unchanged"))
  assert_true(d.contains("no longer comes to mind"))
  assert_true(d.contains("never passes to the collective"))
}
