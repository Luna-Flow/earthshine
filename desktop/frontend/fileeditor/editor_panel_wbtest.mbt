///|
test "in-place model replacement preserves view state" {
  let current = @common.Uri::from(
    scheme="openseek",
    authority="local",
    path="/work/src/main.mbt",
  )
  let other = @common.Uri::from(
    scheme="openseek",
    authority="local",
    path="/work/src/other.mbt",
  )
  assert_true(should_restore_view_state(false, Some(current), current))
  assert_false(should_restore_view_state(false, Some(other), current))
  assert_false(should_restore_view_state(false, None, current))
  assert_true(should_restore_view_state(true, Some(other), current))
}

///|
test "symbol navigation highlights the exact target without a selection" {
  let range = @common.Range(7, 3, 7, 12)
  let target = navigation_target_presentation(range)
  assert_eq(target.position, @common.Position(7, 3))
  assert_eq(target.decoration.range, range)
  assert_eq(target.decoration.options.class_name, "symbolHighlight")
  assert_eq(
    target.decoration.options.description,
    "symbol-navigate-action-highlight",
  )
  assert_false(target.decoration.options.is_whole_line)
  assert_true(target.is_transient)
}

///|
test "point navigation keeps its column and highlights the whole line" {
  let target = navigation_target_presentation(@common.Range(9, 17, 9, 17))
  assert_eq(target.position, @common.Position(9, 17))
  assert_eq(target.decoration.range, @common.Range(9, 1, 9, 1))
  assert_eq(target.decoration.options.class_name, "rangeHighlight")
  assert_eq(target.decoration.options.description, "point-range-line-highlight")
  assert_true(target.decoration.options.is_whole_line)
  assert_false(target.is_transient)
}

///|
/// Behavior port of VS Code
/// `searchTreeModel/fileMatch.ts::FileMatchImpl.updateHighlights` at pinned
/// revision b18492a2: every file match is decorated. Earthshine intentionally
/// keeps one presentation for readability instead of promoting a current row.
test "workspace Search decorates every match with one readable style" {
  let decorations = search_match_decorations([
    @common.Range(2, 1, 2, 5),
    @common.Range(4, 7, 4, 11),
    @common.Range(9, 3, 9, 7),
  ])
  assert_eq(decorations.length(), 3)
  assert_eq(decorations[0].range, @common.Range(2, 1, 2, 5))
  assert_eq(decorations[0].options.class_name, "findMatch")
  assert_eq(decorations[0].options.inline_class_name, Some("findMatchInline"))
  assert_eq(decorations[0].options.z_index, 10)
  assert_eq(
    decorations[0].options.stickiness,
    @model.NeverGrowsWhenTypingAtEdges,
  )
  assert_eq(decorations[1].range, @common.Range(4, 7, 4, 11))
  assert_eq(decorations[1].options.class_name, "findMatch")
  assert_eq(decorations[1].options.inline_class_name, Some("findMatchInline"))
  assert_eq(decorations[1].options.z_index, 10)
  assert_eq(decorations[2].options.class_name, "findMatch")
}

///|
test "pending slot keeps only the newest offer and empties on take" {
  let slot : PendingSlot[String] = PendingSlot::new()
  let ticket = slot.ticket()
  assert_true(slot.take() is None)
  assert_true(slot.offer(ticket, "first"))
  assert_true(slot.offer(ticket, "second"))
  assert_eq(slot.take(), Some("second"))
  assert_true(slot.take() is None)
  assert_true(slot.offer(ticket, "third"))
  slot.clear()
  assert_true(slot.take() is None)
}

///|
test "a pending show is dropped when another view is opened before mount" {
  let slot : PendingSlot[String] = PendingSlot::new()
  // Show A found the viewers unmounted and waits.
  let a = slot.ticket()
  assert_true(slot.offer(a, "A"))
  // A history diff (or an Office document, or a clear) takes over first.
  slot.invalidate()
  assert_true(slot.take() is None)
  // A show whose after-render step runs late is retired with its ticket.
  assert_false(slot.offer(a, "A late"))
  assert_true(slot.take() is None)
}

///|
test "a reply that arrives before the editor mounts is applied on mount" {
  let slot : PendingSlot[String] = PendingSlot::new()
  let ticket = slot.ticket()
  // The read_file reply settles before the mount's after-render phase.
  assert_true(slot.offer(ticket, "reply"))
  // Mount completion flushes the slot exactly once.
  assert_eq(slot.take(), Some("reply"))
  assert_true(slot.take() is None)
  // A newer show started after the first keeps its own, current ticket.
  slot.invalidate()
  let next = slot.ticket()
  assert_true(slot.offer(next, "newer"))
  assert_eq(slot.take(), Some("newer"))
}
