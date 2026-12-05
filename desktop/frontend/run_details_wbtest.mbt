///|
/// "Show run details" is off by default and its switch flips the stored
/// preference, which every run-details view reads.
test "the run details setting defaults off and toggles" {
  let dispatch = test_dispatch()
  let model = test_model()
  assert_false(model.display.show_run_details)
  let (_, on) = update(dispatch, ShowRunDetailsChanged(true), model)
  assert_true(on.display.show_run_details)
  let (_, off) = update(dispatch, ShowRunDetailsChanged(false), on)
  assert_false(off.display.show_run_details)
}

///|
/// The header's "Step N" is a run detail: with the setting off it reads as
/// Running; other statuses are unchanged either way.
test "the header step number follows the run details setting" {
  assert_true(Status::Step(Some(3)).with_run_details(false) is Running)
  assert_true(Status::Step(Some(3)).with_run_details(true) is Step(Some(3)))
  assert_true(Status::Starting.with_run_details(false) is Starting)
  assert_true(Status::Cancelling.with_run_details(true) is Cancelling)
}

///|
/// Developer mode is off by default. The FPS overlay runs only while both
/// developer mode and its own switch are on, so turning developer mode off
/// hides it without forgetting the switch.
test "developer mode gates the FPS overlay" {
  let dispatch = test_dispatch()
  let model = test_model()
  assert_false(model.developer_mode)
  assert_false(model.fps_overlay_visible())
  let (_, developer) = update(dispatch, DeveloperModeChanged(true), model)
  assert_true(developer.developer_mode)
  assert_false(developer.fps_overlay_visible())
  let (_, overlay) = update(dispatch, FpsOverlayChanged(true), developer)
  assert_true(overlay.fps_overlay_visible())
  let (_, hidden) = update(dispatch, DeveloperModeChanged(false), overlay)
  assert_false(hidden.fps_overlay_visible())
  assert_true(hidden.fps_overlay_enabled)
  let (_, restored) = update(dispatch, DeveloperModeChanged(true), hidden)
  assert_true(restored.fps_overlay_visible())
}
