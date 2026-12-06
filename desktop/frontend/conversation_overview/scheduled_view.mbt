///|
/// The scheduled turns section's input: whether the host allows them, the
/// conversation's own plan, where its turns stand, and the commands that
/// change them.
pub(all) struct ScheduledTurns {
  /// Whether the host allows scheduled turns; the conversation's switch
  /// shows only while it does.
  allowed : Bool
  /// The conversation's plan; `None` while its scheduled turns are off.
  plan : @protocol.ScheduledTurnPlan?
  /// How many may start on the host in a day, over every conversation.
  daily_total : Int32
  /// The host's settings loaded and no save is in flight.
  ready : Bool
  /// Give the conversation scheduled turns under a plan, or take them back.
  set_plan : (@protocol.ScheduledTurnPlan?) -> @cmd.Cmd
  /// Show the settings where the host allows them.
  open_settings : @cmd.Cmd
  /// Where the conversation's scheduled turns stood at the last session
  /// listing; `None` before one read them.
  state : @protocol.ScheduledTurnState?
  /// Now, in milliseconds since the epoch, for the last and next turn.
  now_ms : Double
  /// The interval's unit menu, drawn by the owner of the open menu: the
  /// unit shown and what choosing another does.
  unit_select : (EveryUnit, (EveryUnit) -> @cmd.Cmd) -> @html.Html
}

///|
/// The unit the interval is typed in.
#derive(Eq, Debug)
pub(all) enum EveryUnit {
  Minutes
  Hours
  Days
  Weeks
  /// Thirty days.
  Months
}

///|
/// The units, in the order the menu lists them.
pub let every_units : Array[EveryUnit] = [Minutes, Hours, Days, Weeks, Months]

///|
/// How many minutes one of `self` is.
pub fn EveryUnit::minutes(self : EveryUnit) -> Int32 {
  match self {
    Minutes => 1
    Hours => 60
    Days => 1440
    Weeks => 10080
    Months => 43200
  }
}

///|
/// The menu value of `self`.
pub fn EveryUnit::value(self : EveryUnit) -> String {
  match self {
    Minutes => "minutes"
    Hours => "hours"
    Days => "days"
    Weeks => "weeks"
    Months => "months"
  }
}

///|
/// The unit a menu value names; `None` for any other text.
pub fn EveryUnit::parse(value : String) -> EveryUnit? {
  for unit in every_units {
    if unit.value() == value {
      return Some(unit)
    }
  }
  None
}

///|
/// An interval in minutes as the section shows it: a count of the largest
/// unit that divides it evenly.
pub fn every_in_unit(minutes : Int32) -> (Int32, EveryUnit) {
  let minutes = if minutes < 1 { 1 } else { minutes }
  for unit in [Months, Weeks, Days, Hours] {
    if minutes % unit.minutes() == 0 {
      return (minutes / unit.minutes(), unit)
    }
  }
  (minutes, Minutes)
}

///|
/// `count` of `unit` as minutes, kept within what a plan allows, so a value
/// past either end is taken as that end rather than ignored.
pub fn every_minutes(count : Int32, unit : EveryUnit) -> Int32 {
  let most = @protocol.MaxScheduledTurnEveryMinutes
  // Bound the count first: a large count times a month would overflow.
  let count = count.clamp(min=1, max=most)
  (count * unit.minutes()).clamp(
    min=@protocol.MinScheduledTurnEveryMinutes,
    max=most,
  )
}

///|
/// A daily cap typed, kept within what a plan allows.
pub fn clamp_daily_cap(cap : Int32) -> Int32 {
  cap.clamp(min=1, max=@protocol.MaxScheduledTurnDailyCap)
}

///|
/// A whole number typed in a field; `None` for anything else.
pub fn parse_count(text : String) -> Int32? {
  let value = @string.parse_int(text.trim()) catch { _ => return None }
  Some(value)
}

///|
/// The scheduled turns section: whether this conversation has them, how
/// often and how many a day the person allows, and where they stand. One
/// short line each; what a line means is in its tooltip.
fn scheduled_section(
  locale : @i18n.Locale,
  state : State,
  scheduled : ScheduledTurns,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  let summary = match (scheduled.allowed, scheduled.plan) {
    (false, _) => text(locale, ScheduledNotAllowed)
    (true, None) => text(locale, ScheduledOff)
    (true, Some(plan)) =>
      if scheduled.state is Some({ running: true, .. }) {
        "\{text(locale, ScheduledRunning)} · \{plan_text(locale, plan)}"
      } else {
        plan_text(locale, plan)
      }
  }
  card(locale, ScheduledTurns, state, emit, summary~, () => {
    guard scheduled.allowed else {
      return [
        line(
          @icons.icon_clockface,
          text(locale, ScheduledNotAllowed),
          title=text(locale, ScheduledAllowHint),
          [
            @html.button(
              class="conv-overview-link",
              type_="button",
              on_click=scheduled.open_settings,
              text(locale, ScheduledOpenSettings),
            ),
          ],
        ),
      ]
    }
    let on = scheduled.plan is Some(_)
    let switch_label = text(locale, ScheduledThisConversation)
    [
      line(
        @icons.icon_clockface,
        switch_label,
        title=text(locale, ScheduledOffHint),
        [
          @ui.switch_control(
            enabled=on,
            label=switch_label,
            disabled=!scheduled.ready,
            on_click=(scheduled.set_plan)(
              if on {
                None
              } else {
                Some(@protocol.default_scheduled_turn_plan)
              },
            ),
          ),
        ],
      ),
      ..match scheduled.plan {
        None => []
        Some(plan) => plan_lines(locale, scheduled, plan)
      },
    ]
  })
}

///|
/// The lines of a conversation that has scheduled turns: its plan's two
/// controls, then where its turns stand.
fn plan_lines(
  locale : @i18n.Locale,
  scheduled : ScheduledTurns,
  plan : @protocol.ScheduledTurnPlan,
) -> Array[@html.Html] {
  let (count, unit) = every_in_unit(plan.every_minutes)
  let every_label = text(locale, ScheduledEvery)
  let cap_label = text(locale, ScheduledDailyCap)
  let set_every = (minutes : Int32) => {
    if minutes == plan.every_minutes {
      @cmd.none
    } else {
      (scheduled.set_plan)(Some({ ..plan, every_minutes: minutes, }))
    }
  }
  let status = scheduled_status(scheduled.state, plan, scheduled.now_ms)
  let now = scheduled.now_ms
  let next_hint = match status.next {
    Some(Due) => Some(text(locale, ScheduledDueHint))
    _ => None
  }
  [
    line(
      @icons.icon_sync,
      every_label,
      title=text(locale, ScheduledEveryHint),
      [
        @html.input(
          class="conv-overview-number field-surface",
          input_type=Number,
          min=1,
          value=count.to_string(),
          on_change=@cmd.Emit(typed => {
            match parse_count(typed) {
              Some(count) => set_every(every_minutes(count, unit))
              None => @cmd.none
            }
          }),
          attrs=@html.Attrs::build()
            .aria_label(every_label)
            .disabled(!scheduled.ready),
        ),
        (scheduled.unit_select)(unit, unit => {
          set_every(every_minutes(count, unit))
        }),
      ],
    ),
    line(
      @icons.icon_target,
      cap_label,
      title=total_hint(locale, scheduled.daily_total),
      [
        @html.input(
          class="conv-overview-number field-surface",
          input_type=Number,
          min=1,
          max=@protocol.MaxScheduledTurnDailyCap,
          value=plan.daily_cap.to_string(),
          on_change=@cmd.Emit(typed => {
            match parse_count(typed).map(clamp_daily_cap) {
              Some(daily_cap) if daily_cap != plan.daily_cap =>
                (scheduled.set_plan)(Some({ ..plan, daily_cap, }))
              _ => @cmd.none
            }
          }),
          attrs=@html.Attrs::build()
            .aria_label(cap_label)
            .disabled(!scheduled.ready),
        ),
      ],
    ),
    line(
      @icons.icon_comment,
      text(locale, ScheduledAnswerLabel),
      title=answer_text(locale, status.answer),
      [value_text(answer_short(locale, status.answer))],
    ),
    line(@icons.icon_watch, text(locale, ScheduledLastLabel), [
      value_text(
        match status.last_ms {
          Some(last) => ago_text(locale, span_text(locale, now - last))
          None => "—"
        },
      ),
    ]),
    line(@icons.icon_pulse, text(locale, ScheduledDayLabel), [
      value_text("\{status.last_day} / \{plan.daily_cap}"),
    ]),
    line(@icons.icon_play, text(locale, ScheduledNextLabel), title?=next_hint, [
      value_text(
        if status.running {
          text(locale, ScheduledRunning)
        } else {
          match status.next {
            Some(Due) => text(locale, ScheduledDue)
            Some(At(at)) => in_text(locale, span_text(locale, at - now))
            None => "—"
          }
        },
      ),
    ]),
  ]
}

///|
/// One line of a section: an icon, a label taking the room, and what ends
/// the line (a control or a value) at its own width.
fn line(
  image : () -> @html.Html,
  label : String,
  title? : String,
  end : Array[@html.Html],
) -> @html.Html {
  @html.div(class="conv-overview-line", title?, [
    @icons.icon(image),
    @html.span(class="conv-overview-line-label", label),
    @html.div(class="conv-overview-line-end", end),
  ])
}

///|
fn value_text(value : String) -> @html.Html {
  @html.span(class="conv-overview-line-value", value)
}
