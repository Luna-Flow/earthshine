///|
/// What a bounded turn tells its model about its step limit.
///
/// A turn given one appends a runtime notice at the steps where the model
/// should know how many remain (`step_notice`). A turn without one, like an
/// interactive session's, sees no notices.
pub struct StepBudget {
  /// The step the turn has reached, counted from 0.
  priv mut reached : Int32
}

///|
/// A budget for a turn that has not started.
pub fn StepBudget::StepBudget() -> StepBudget {
  { reached: 0, }
}

///|
/// The step the turn has reached, counted from 0: the number of model
/// responses it made before the one it is making.
pub fn StepBudget::reached(self : StepBudget) -> Int32 {
  self.reached
}

///|
/// The notice for step `step` (from 0) of a turn limited to `limit` steps, or
/// `None` when this step needs none. The model is told its limit at the
/// first step, and how many steps remain at half of a long limit, at 10, at
/// 3, and at the last step. An unbounded turn gets none.
pub fn step_notice(step : Int32, limit : Int32) -> String? {
  guard limit < unbounded_max_steps && step < limit else { return None }
  let left = limit - step
  if left == 1 {
    return Some(
      "This is your last step. Submit your report now with what you have.",
    )
  }
  if step == 0 {
    return Some(
      "Step limit: you have \{limit} steps for this task. One step is one response of yours; notices tell you how many remain as the limit nears.",
    )
  }
  if left == 3 || left == 10 {
    return Some(
      "\{left} of your \{limit} steps remain. Submit your report before they run out.",
    )
  }
  if limit >= 40 && left == limit / 2 {
    return Some("\{left} of your \{limit} steps remain.")
  }
  None
}

///|
/// Record that the turn reached `step`.
fn StepBudget::enter(self : StepBudget, step : Int32) -> Unit {
  self.reached = step
}

///|
/// The notice the turn should see before the model's response at `step`.
fn StepBudget::take_notice(
  self : StepBudget,
  step : Int32,
  max_steps : Int32,
) -> String? {
  ignore(self)
  step_notice(step, max_steps)
}
