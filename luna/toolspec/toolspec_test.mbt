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
  guaranteed : Bool,
) -> @toolspec.ToolSpec {
  { name, layer: Task, args: [], description, guaranteed, control: false, }
}

///|
test "the catalogue lints clean" {
  assert_eq(@toolspec.lint(@toolspec.catalogue()), [])
}

///|
test "the catalogue holds the architecture table" {
  let names = @toolspec.catalogue().map(fn(t) { t.name })
  let expected = [
    "leave", "end_turn", "rejoin", "send_final_message", "set_schedule", "read_message",
    "read_retracted", "send", "mute", "unmute", "list_muted", "ask", "log", "search_memory",
    "read_memory", "compact", "write_memory", "set_reminder", "confirm", "hide",
    "limits", "run", "save_evidence", "propose", "report", "decline", "rescope",
  ]
  assert_eq(names, expected)
}

///|
test "guaranteed tools are marked, and only leave and end_turn end the turn" {
  for name in @toolspec.guaranteed_tools {
    assert_true(named(name).guaranteed)
  }
  for t in @toolspec.catalogue() {
    assert_eq(t.guaranteed, @toolspec.guaranteed_tools.contains(t.name))
    assert_eq(t.control, t.name is ("leave" | "end_turn"))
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
test "a missing or unmarked guaranteed tool is flagged" {
  let cat = @toolspec.catalogue()
  let without = cat.filter(fn(t) { t.name != "mute" })
  assert_eq(@toolspec.lint(without), [GuaranteedToolMissing(tool="mute")])
  let unmarked = cat.map(fn(t) {
    if t.name == "log" {
      { ..t, guaranteed: false, }
    } else {
      t
    }
  })
  assert_eq(@toolspec.lint(unmarked), [GuaranteedToolMissing(tool="log")])
}

///|
test "hide does not promise use of what it keeps" {
  let d = named("hide").description
  assert_true(!d.contains("still use"))
  assert_true(d.contains("kept unchanged"))
  assert_true(d.contains("is no longer recalled"))
  assert_true(d.contains("never passes to shared memory"))
}
