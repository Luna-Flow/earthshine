///|
fn blank(s : String) -> Bool {
  s.trim().is_empty()
}

///|
/// Checks a report against the rules that keep reports honest: a summary, a
/// partial outcome that lists what is unfinished, a completed one that lists
/// nothing unfinished, a declined one that names its constraint, and a basis
/// for every estimate. Length is never checked; there is no limit.
pub fn Report::check(self : Report) -> Unit raise TaskError {
  if blank(self.summary) {
    raise BadReport(reason=EmptySummary)
  }
  match self.outcome {
    Partial =>
      if self.unfinished.is_empty() {
        raise BadReport(reason=PartialWithoutUnfinished)
      }
    Completed =>
      if !self.unfinished.is_empty() {
        raise BadReport(
          reason=CompletedWithUnfinished(count=self.unfinished.length()),
        )
      }
    Declined(constraint~, ..) =>
      if blank(constraint) {
        raise BadReport(reason=DeclinedWithoutConstraint)
      }
    NeedsRescope(..) => ()
  }
  for e in self.estimated {
    if blank(e.basis) {
      raise BadReport(reason=EstimateWithoutBasis(what=e.what))
    }
  }
}
