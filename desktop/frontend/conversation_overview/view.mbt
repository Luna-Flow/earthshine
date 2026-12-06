///|
/// The pull requests and branches the conversation works on: a one-line
/// summary for the folded card and the rows for the unfolded one, drawn by
/// the package that owns the attached list. The rows are drawn only while the
/// card is open.
pub(all) struct Changes {
  summary : String
  rows : () -> Array[@html.Html]
}

///|
/// A side panel the background tasks card can show: whether it is on screen,
/// and the command that shows it, or hides it when it is.
pub(all) struct PanelLink {
  shown : Bool
  toggle : @cmd.Cmd
}

///|
/// The background tasks card's input: what runs, and the panels that list it
/// in full.
pub(all) struct Background {
  tasks : BackgroundTasks
  /// Now, in milliseconds since the epoch, for the commands' elapsed time.
  now_ms : Double
  jobs : PanelLink
  workflows : PanelLink
}

///|
/// The scheduled turns card's input: whether the host allows them, the
/// conversation's own plan, and the commands that change them.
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
}

///|
/// Hours as the card shows them: whole hours bare, the rest to one decimal.
fn hours_text(minutes : Int32) -> String {
  if minutes % 60 == 0 {
    (minutes / 60).to_string()
  } else {
    let tenths = (minutes * 10 + 30) / 60
    "\{tenths / 10}.\{tenths % 10}"
  }
}

///|
/// The spacing typed in hours, as minutes; `None` for text that is no
/// number or a value outside what a plan allows.
pub fn parse_every_hours(text : String) -> Int32? {
  let hours = @string.parse_double(text.trim()) catch { _ => return None }
  let minutes = (hours * 60.0).round().to_int()
  guard minutes >= @protocol.MinScheduledTurnEveryMinutes &&
    minutes <= @protocol.MaxScheduledTurnEveryMinutes else {
    return None
  }
  Some(minutes)
}

///|
/// The daily count typed, `None` outside what a plan allows.
pub fn parse_daily_cap(text : String) -> Int32? {
  let cap = @string.parse_int(text.trim()) catch { _ => return None }
  guard cap >= 1 && cap <= @protocol.MaxScheduledTurnDailyCap else {
    return None
  }
  Some(cap)
}

///|
/// The scheduled turns card: whether this conversation has them, and how
/// often and how many a day the person allows it. The session may still
/// choose fewer, or decline.
fn scheduled_card(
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
        @html.p(class="conv-overview-row-sub", text(locale, ScheduledAllowHint)),
        @html.button(
          class="conv-overview-link",
          type_="button",
          on_click=scheduled.open_settings,
          text(locale, ScheduledOpenSettings),
        ),
      ]
    }
    let on = scheduled.plan is Some(_)
    let label = text(locale, ScheduledThisConversation)
    [
      @html.div(class="conv-overview-setting", [
        @html.span(class="conv-overview-setting-label", label),
        @ui.switch_control(
          enabled=on,
          label~,
          disabled=!scheduled.ready,
          on_click=(scheduled.set_plan)(
            if on {
              None
            } else {
              Some(@protocol.default_scheduled_turn_plan)
            },
          ),
        ),
      ]),
      ..match scheduled.plan {
        None =>
          [
            @html.p(
              class="conv-overview-row-sub",
              text(locale, ScheduledOffHint),
            ),
          ]
        Some(plan) => {
          let status = scheduled_status(scheduled.state, plan, scheduled.now_ms)
          let every_label = text(locale, ScheduledEveryHours)
          let cap_label = text(locale, ScheduledDailyCap)
          [
            @html.div(
              class="conv-overview-status",
              [
                @html.p(
                  class="conv-overview-status-answer",
                  answer_text(locale, status.answer),
                ),
                ..status_lines(locale, status, plan, scheduled.now_ms).map(line => {
                  @html.p(class="conv-overview-row-sub", line)
                }),
              ],
            ),
            @html.label(class="conv-overview-setting", [
              @html.span(class="conv-overview-setting-label", every_label),
              @html.input(
                class="conv-overview-number field-surface",
                // Text, not a number field: hours take halves, which a
                // number field's whole-number step would mark invalid.
                input_type=Text,
                inputmode="decimal",
                value=hours_text(plan.every_minutes),
                on_change=@cmd.Emit(text => {
                  match parse_every_hours(text) {
                    Some(every_minutes) if every_minutes != plan.every_minutes =>
                      (scheduled.set_plan)(Some({ ..plan, every_minutes, }))
                    _ => @cmd.none
                  }
                }),
                attrs=@html.Attrs::build()
                  .aria_label(every_label)
                  .disabled(!scheduled.ready),
              ),
            ]),
            @html.label(class="conv-overview-setting", [
              @html.span(class="conv-overview-setting-label", cap_label),
              @html.input(
                class="conv-overview-number field-surface",
                input_type=Number,
                min=1,
                max=@protocol.MaxScheduledTurnDailyCap,
                value=plan.daily_cap.to_string(),
                on_change=@cmd.Emit(text => {
                  match parse_daily_cap(text) {
                    Some(daily_cap) if daily_cap != plan.daily_cap =>
                      (scheduled.set_plan)(Some({ ..plan, daily_cap, }))
                    _ => @cmd.none
                  }
                }),
                attrs=@html.Attrs::build()
                  .aria_label(cap_label)
                  .disabled(!scheduled.ready),
              ),
            ]),
            @html.p(
              class="conv-overview-row-sub",
              total_hint(locale, scheduled.daily_total),
            ),
          ]
        }
      },
    ]
  })
}

///|
/// The titlebar control that shows and hides the overview. One control owns
/// both states, whether the overview is a rail or a panel over the
/// conversation.
pub fn toggle(
  locale~ : @i18n.Locale = English,
  open : Bool,
  on_click : @cmd.Cmd,
) -> @html.Html {
  let label = if open {
    text(locale, HideOverview)
  } else {
    text(locale, ShowOverview)
  }
  @html.button(
    class=if open {
      "panel-toggle conv-overview-toggle active"
    } else {
      "panel-toggle conv-overview-toggle"
    },
    type_="button",
    title=label,
    attrs=@html.Attrs::build().aria_label(label).aria_pressed(open.to_string()),
    on_click~,
    @icons.icon(@icons.icon_preview),
  )
}

///|
/// The overview's cards. The stylesheet places it: a rail beside the
/// conversation when the main pane has room for both, otherwise a panel over
/// the transcript's right edge.
pub fn view(
  locale~ : @i18n.Locale = English,
  state : State,
  changes~ : Changes?,
  background? : Background,
  scheduled? : ScheduledTurns,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  guard changes is Some(_) || background is Some(_) || scheduled is Some(_) else {
    return @html.nothing
  }
  @html.aside(
    class="conv-overview",
    attrs=@html.Attrs::build().aria_label(text(locale, Overview)),
    [
      // With no checkout to describe and nothing attached, there is no card.
      if changes is Some(changes) {
        card(
          locale,
          Changes,
          state,
          emit,
          summary=changes.summary,
          changes.rows,
        )
      } else {
        @html.nothing
      },
      if scheduled is Some(scheduled) {
        scheduled_card(locale, state, scheduled, emit)
      } else {
        @html.nothing
      },
      // Last, so the card coming and going never moves the others.
      if background is Some(background) {
        background_card(locale, state, background, emit)
      } else {
        @html.nothing
      },
    ],
  )
}

///|
/// The background tasks card. Folded, it says how many tasks run; unfolded,
/// what each is. Its button shows the panel that lists them in full, and
/// hides it again like the titlebar's panel toggles: Jobs, unless every
/// running task is a subagent only a workflow knows about.
fn background_card(
  locale : @i18n.Locale,
  state : State,
  background : Background,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  let tasks = background.tasks
  let (link, hide, show) = if tasks.in_jobs {
    (background.jobs, HideJobs, OpenJobs)
  } else {
    (background.workflows, HideWorkflows, OpenWorkflows)
  }
  let label = text(locale, if link.shown { hide } else { show })
  card(
    locale,
    BackgroundTasks,
    state,
    emit,
    summary=running_text(locale, tasks.running()),
    aside=[
      @html.button(
        class=if link.shown {
          "conv-overview-mini active"
        } else {
          "conv-overview-mini"
        },
        type_="button",
        title=label,
        attrs=@html.Attrs::build()
          .aria_label(label)
          .aria_pressed(link.shown.to_string()),
        on_click=link.toggle,
        @icons.icon(@icons.icon_layout_sidebar_right),
      ),
    ],
    () => {
      [
        ..tasks.jobs.map(job => {
          row(@icons.icon_terminal, title=job.command, [
            @html.span(
              class="conv-overview-row-text conv-overview-command",
              job.command,
            ),
            @html.span(
              class="conv-overview-row-sub",
              @labels.duration(
                background.now_ms - job.started_at_ms.to_double(),
              ),
            ),
          ])
        }),
        ..tasks.subagents.map(title => {
          row(@icons.icon_robot, title~, [
            @html.span(class="conv-overview-row-text", title),
          ])
        }),
        if tasks.finished > 0 {
          @html.span(
            class="conv-overview-row-sub",
            finished_text(locale, tasks.finished, tasks.more_finished),
          )
        } else {
          @html.nothing
        },
      ]
    },
  )
}

///|
/// One card: its title folds and unfolds it, the summary stands in for the
/// rows while it is folded, the aside stays visible either way, and the rows
/// come last so folding never moves the title's button.
fn card(
  locale : @i18n.Locale,
  section : Section,
  state : State,
  emit : @cmd.Emit[Msg],
  summary? : String,
  aside~ : Array[@html.Html] = [],
  rows : () -> Array[@html.Html],
) -> @html.Html {
  let open = state.is_open(section)
  let title = match section {
    Changes => text(locale, ChangesTitle)
    BackgroundTasks => text(locale, BackgroundTasksTitle)
    ScheduledTurns => text(locale, ScheduledTitle)
  }
  @html.div(class="conv-overview-card", [
    @html.div(class="conv-overview-card-head", [
      @html.button(
        class=if open {
          "conv-overview-card-title open"
        } else {
          "conv-overview-card-title"
        },
        type_="button",
        attrs=@html.Attrs::build().aria_expanded(open.to_string()),
        on_click=emit(Toggled(section)),
        [@html.span(title), @icons.icon(@icons.icon_chevron_down)],
      ),
      @html.div(
        class="conv-overview-card-aside",
        [
          if !open && summary is Some(summary) {
            @html.span(class="conv-overview-summary", summary)
          } else {
            @html.nothing
          },
          ..aside,
        ],
      ),
    ]),
    if open {
      @html.div(class="conv-overview-card-rows", rows())
    } else {
      @html.nothing
    },
  ])
}

///|
fn row(
  image : () -> @html.Html,
  title? : String,
  children : Array[@html.Html],
) -> @html.Html {
  @html.div(class="conv-overview-row", title?, [@icons.icon(image), ..children])
}
