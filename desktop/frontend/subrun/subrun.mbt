// A sub-run is a child turn the current turn is blocked on. Nothing about it
// is durable: no `session.jsonl` event describes a child's progress, and the
// only thing the record will ever hold is the parent's tool call and, if the
// child finishes normally, its brief. So a lane is status about the run in
// flight, not transcript content — it belongs with the composer's other live
// run state rather than inside the scroller, where it would be a row no
// durable event could ever place.

///|
/// One sub-run in flight: what it was asked and what it is doing right now.
/// Its activity is absent until the child has written a durable record; `run`
/// prevents a lane stranded by a lost finish notification from leaking into a
/// later turn.
#derive(Eq, @debug.Debug)
pub(all) struct Lane {
  id : String
  kind : String
  label : String
  activity : String
  run : String?
}

///|
/// The sub-run dock, above the composer: every child this turn is waiting on.
///
/// The activity comes from the host reading the child's own record, so it
/// appears only once the child has written something — and never at all for a
/// conversation with no durable session. The lane still renders: that a
/// sub-run is running is worth showing even when its activity is not readable.
/// No step count is shown: the person's view carries no performance figures.
///
/// The slot renders even with no lane to show, so the composer's child list
/// keeps a fixed shape while children come and go mid-turn; an empty slot
/// collapses in CSS.
pub fn dock(lanes : Array[Lane]) -> @html.Html {
  @html.div(class="subrun-dock", [ for lane in lanes => lane_view(lane) ])
}

///|
/// What the child is doing right now. Absent until the child has written a
/// durable record the host can read; a lane with nothing readable still says
/// it started rather than rendering an empty row.
fn activity_text(lane : Lane) -> String {
  if lane.activity.is_empty() {
    "starting…"
  } else {
    lane.activity
  }
}

///|
fn lane_view(lane : Lane) -> @html.Html {
  let detail = [@html.span(class="subrun-activity", activity_text(lane))]
  @html.div(
    class="composer-context-row subrun-lane",
    title="\{lane.kind} \{lane.id}: \{lane.label}",
    [
      @html.span(class="subrun-mark", ""),
      @html.span(class="subrun-name", "\{lane.kind} \{lane.id}"),
      @html.span(class="subrun-detail", detail),
    ],
  )
}

///|
/// The lanes belonging to one open run. A lane whose owner is absent or is a
/// previous run is dropped rather than shown under the turn that followed it.
pub fn owned_by(lanes : Array[Lane], run_id : String) -> Array[Lane] {
  lanes.filter(lane => lane.run is Some(owner) && owner == run_id)
}
