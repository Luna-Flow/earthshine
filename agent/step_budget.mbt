///|
/// What a bounded turn tells its model about its step limit, and the one way
/// the limit can change while the turn runs: its runner may lower it.
///
/// A turn given one appends a runtime notice at the steps where the model
/// should know how many remain (`step_notice`). A turn without one, like an
/// interactive session's, sees no notices and keeps its limit.
pub struct StepBudget {
  /// The lowest limit the runner has set, if it has set one.
  priv mut cap : Int32?
  /// The step the turn has reached, counted from 0.
  priv mut reached : Int32
  /// The limit the turn was started with, once it has started.
  priv mut ceiling : Int32
  /// Whether the model is still to be told it was asked to finish.
  priv mut asked : Bool
}

///|
/// A budget for a turn that has not started.
pub fn StepBudget::StepBudget() -> StepBudget {
  { cap: None, reached: 0, ceiling: unbounded_max_steps, asked: false, }
}

///|
/// The turn's limit: `max_steps`, or lower if the runner has lowered it.
pub fn StepBudget::limit(self : StepBudget, max_steps : Int32) -> Int32 {
  match self.cap {
    Some(cap) => cap.min(max_steps)
    None => max_steps
  }
}

///|
/// The turn's starter asked it to finish now: lower its limit to at most
/// `grace` steps from the one it is on, counting that one (never raise it),
/// and tell the model at its next step to submit its report with what it
/// has. Returns the steps it has left, counting the current one: fewer than
/// `grace` when its limit was nearer.
pub fn StepBudget::wrap_up(self : StepBudget, grace~ : Int32) -> Int32 {
  let cap = self.reached + grace.max(1)
  let cap = match self.cap {
    Some(lower) => lower.min(cap)
    None => cap
  }
  self.cap = Some(cap)
  self.asked = true
  self.limit(self.ceiling) - self.reached
}

///|
/// What the model is told when its starter asks it to finish with `left`
/// steps, counting the current one.
fn wrap_up_notice(left : Int32) -> String {
  let steps = if left == 1 {
    "This is your last step."
  } else {
    "You have \{left} steps left, counting this one."
  }
  "The agent that started you asks you to finish now. Submit your report with what you have found so far, and say in it what is unfinished. \{steps}"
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
/// Record that the turn, limited to `max_steps`, reached `step`.
fn StepBudget::enter(
  self : StepBudget,
  step : Int32,
  max_steps : Int32,
) -> Unit {
  self.reached = step
  self.ceiling = max_steps
}

///|
/// The notice the turn should see before the model's response at `step`: that
/// it was asked to finish, once, else the scheduled one for its limit.
fn StepBudget::take_notice(
  self : StepBudget,
  step : Int32,
  max_steps : Int32,
) -> String? {
  let limit = self.limit(max_steps)
  if self.asked && step < limit {
    self.asked = false
    return Some(wrap_up_notice(limit - step))
  }
  step_notice(step, limit)
}
