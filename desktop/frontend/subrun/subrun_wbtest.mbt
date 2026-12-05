///|
fn progress_lane(activity : String) -> Lane {
  { id: "a", kind: "task", label: "investigate", activity, run: None, }
}

///|
test "a lane with nothing readable yet still says it started" {
  assert_eq(activity_text(progress_lane("")), "starting…")
}

///|
test "readable activity replaces the placeholder" {
  assert_eq(activity_text(progress_lane("reading files")), "reading files")
}
