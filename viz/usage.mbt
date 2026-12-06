// ---- token usage -------------------------------------------------------------
//
// Each provider response records its token counts on the first durable
// `Assistant` event it produced (`AssistantMessage::usage`). The log records
// prompt, completion and total tokens, and the prompt's cache hit and miss
// split. It does not record reasoning tokens apart from the completion, nor
// which model served the step; the view says so rather than estimating.

///|
/// Token counts summed over any number of provider responses. Sums use
/// `Int64` because a long session can pass the `Int32` range.
priv struct UsageTotals {
  mut prompt : Int64
  mut cached : Int64
  mut output : Int64
  mut total : Int64
  /// Responses that recorded usage.
  mut recorded : Int32
}

///|
fn UsageTotals::new() -> UsageTotals {
  { prompt: 0L, cached: 0L, output: 0L, total: 0L, recorded: 0, }
}

///|
fn UsageTotals::add(
  self : UsageTotals,
  usage : @agent_session.TokenUsage,
) -> Unit {
  self.prompt += usage.prompt_tokens.to_int64()
  self.cached += usage.prompt_cache_hit_tokens.to_int64()
  self.output += usage.completion_tokens.to_int64()
  self.total += usage.total_tokens.to_int64()
  self.recorded += 1
}

///|
/// Prompt tokens the provider did not serve from its cache. Derived from the
/// prompt and the hit count, so the chart's two input segments always add up
/// to the prompt even when a provider leaves the miss count at zero.
fn UsageTotals::uncached(self : UsageTotals) -> Int64 {
  let rest = self.prompt - self.cached
  if rest > 0L {
    rest
  } else {
    0L
  }
}

///|
/// One agent step (a non-replay `Assistant` event) and the usage it recorded.
priv struct StepUsage {
  /// 1-based position among the session's agent steps.
  step : Int32
  seq : Int32
  /// 1-based turn number, as the raw log numbers turns.
  turn : Int32
  tool_calls : Int32
  usage : @agent_session.TokenUsage?
}

///|
/// One turn's steps and their summed usage.
priv struct TurnUsage {
  number : Int32
  preview : String
  duration : String?
  steps : Int32
  totals : UsageTotals
}

///|
/// Every agent step in log order, numbered and assigned to its turn.
fn step_usages(session : @agent_session.Session) -> Array[StepUsage] {
  let steps : Array[StepUsage] = []
  for index, turn in group_turns(session.events()) {
    for event in turn {
      guard event.item() is Assistant(message) && !message.is_replay() else {
        continue
      }
      steps.push({
        step: steps.length() + 1,
        seq: event.sequence(),
        turn: index + 1,
        tool_calls: message.tool_calls().length(),
        usage: message.usage(),
      })
    }
  }
  steps
}

///|
/// Per-turn sums, one entry per turn including turns with no agent step.
fn turn_usages(session : @agent_session.Session) -> Array[TurnUsage] {
  [
    for index, turn in group_turns(session.events()) => {
      let totals = UsageTotals::new()
      let mut steps = 0
      for event in turn {
        guard event.item() is Assistant(message) && !message.is_replay() else {
          continue
        }
        steps += 1
        if message.usage() is Some(usage) {
          totals.add(usage)
        }
      }
      {
        number: index + 1,
        preview: turn_preview(turn),
        duration: turn_duration_label(turn),
        steps,
        totals,
      }
    }
  ]
}

///|
/// Usage summed over a slice of events, for a turn header.
fn events_usage(events : Array[@agent_session.SessionEvent]) -> UsageTotals {
  let totals = UsageTotals::new()
  for event in events {
    if event.item() is Assistant(message) &&
      !message.is_replay() &&
      message.usage() is Some(usage) {
      totals.add(usage)
    }
  }
  totals
}

///|
/// The total tokens the session's provider responses recorded, or `None`
/// when no step in the log recorded usage (logs written before usage was
/// stored, or a session with no agent step yet).
pub fn session_total_tokens(session : @agent_session.Session) -> Int64? {
  let totals = events_usage(session.events().iter().collect())
  if totals.recorded == 0 {
    None
  } else {
    Some(totals.total)
  }
}

// ---- number formatting -------------------------------------------------------

///|
/// A token count as the viewer labels it in compact places: `812`, `24.2k`,
/// `1.2M`.
pub fn compact_token_count(n : Int64) -> String {
  compact_tokens(n)
}

///|
/// An integer with thousands separators: `1234567` → `1,234,567`.
fn group_digits(n : Int64) -> String {
  let negative = n < 0L
  let digits = (if negative { -n } else { n }).to_string()
  let builder = StringBuilder()
  if negative {
    builder.write_char('-')
  }
  let length = digits.length()
  for index, ch in digits.to_array() {
    if index > 0 && (length - index) % 3 == 0 {
      builder.write_char(',')
    }
    builder.write_char(ch)
  }
  builder.to_string()
}

///|
/// A token count in at most four significant figures: `812`, `24.2k`,
/// `1.25M`. Rounds down so a label never claims more than was recorded.
fn compact_tokens(n : Int64) -> String {
  if n < 1000L {
    n.to_string()
  } else if n < 1_000_000L {
    scaled(n, 1000L, "k")
  } else {
    scaled(n, 1_000_000L, "M")
  }
}

///|
/// `n / unit` with one decimal under 100 units and none above, then `suffix`.
fn scaled(n : Int64, unit : Int64, suffix : String) -> String {
  let whole = n / unit
  if whole >= 100L {
    "\{whole}\{suffix}"
  } else {
    let tenths = n * 10L / unit % 10L
    "\{whole}.\{tenths}\{suffix}"
  }
}

///|
/// `part / whole` as a percentage with one decimal, or `—` for an empty whole.
fn percent_label(part : Int64, whole : Int64) -> String {
  guard whole > 0L else { return "—" }
  let tenths = part * 1000L / whole
  "\{tenths / 10L}.\{tenths % 10L}%"
}

///|
/// `part / whole` as a CSS percentage for a bar segment, to two decimals.
fn css_percent(part : Int64, whole : Int64) -> String {
  guard whole > 0L else { return "0%" }
  let hundredths = part * 10000L / whole
  "\{hundredths / 100L}.\{(hundredths % 100L).to_string().pad_start(2, '0')}%"
}

// ---- per-step usage on cards -------------------------------------------------

///|
/// The usage footer of an assistant card: every count the log recorded for
/// the response, with the cached share of the prompt drawn as a meter.
fn step_usage_view(usage : @agent_session.TokenUsage?) -> @html.Html {
  guard usage is Some(usage) else { return @html.nothing }
  let prompt = usage.prompt_tokens.to_int64()
  let cached = usage.prompt_cache_hit_tokens.to_int64()
  let item = (key : String, value : String, title : String) => {
    @html.span(class="usage-item", title~) <| [
      @html.span(class="usage-key") <| key,
      @html.span(class="usage-value") <| value,
    ]
  }
  @html.div(
    class="step-usage",
    attrs=@html.Attrs::build().aria_label("Token usage for this step"),
  ) <| [
    item("Input", group_digits(prompt), "Prompt tokens sent with this request"),
    @html.span(
      class="usage-meter",
      title="Cached share of the input: \{percent_label(cached, prompt)}",
    ) <| [
      @html.span(
        class="usage-meter-fill",
        style=["width: \{css_percent(cached, prompt)}"],
      ) <| "",
    ],
    item(
      "Cached",
      "\{group_digits(cached)} · \{percent_label(cached, prompt)}",
      "Prompt tokens served from the provider's cache",
    ),
    item(
      "Uncached",
      group_digits(usage.prompt_cache_miss_tokens.to_int64()),
      "Prompt tokens the provider reported as cache misses",
    ),
    item(
      "Output",
      group_digits(usage.completion_tokens.to_int64()),
      "Completion tokens, including any reasoning",
    ),
    item(
      "Total",
      group_digits(usage.total_tokens.to_int64()),
      "Total tokens the provider billed for this response",
    ),
  ]
}

///|
/// The turn header's token note, or `""` when no step in the turn recorded
/// usage.
fn turn_usage_label(turn : Array[@agent_session.SessionEvent]) -> String {
  let totals = events_usage(turn)
  if totals.recorded == 0 {
    ""
  } else {
    " · \{compact_tokens(totals.total)} tokens"
  }
}

// ---- statistics view ---------------------------------------------------------

///|
/// The token statistics of one session: totals, a per-step chart, a per-turn
/// table and, folded, every step. Says plainly when the log recorded no
/// usage, and how many steps are missing it when only some did.
pub fn render_usage(session : @agent_session.Session) -> @html.Html {
  let steps = step_usages(session)
  let totals = UsageTotals::new()
  for step in steps {
    if step.usage is Some(usage) {
      totals.add(usage)
    }
  }
  if steps.is_empty() {
    return @html.div(class="usage-view") <| [
      empty_state("This session has no agent steps yet."),
    ]
  }
  if totals.recorded == 0 {
    return @html.div(class="usage-view") <| [
      empty_state(
        "No step in this log recorded token usage. Logs written before usage was stored, and answers replayed from a checkpoint, carry none.",
      ),
    ]
  }
  @html.div(class="usage-view") <| [
    usage_tiles(steps, totals),
    usage_notes(steps, totals),
    usage_chart(steps),
    usage_turn_table(turn_usages(session)),
    usage_step_table(steps),
  ]
}

///|
fn usage_tiles(steps : Array[StepUsage], totals : UsageTotals) -> @html.Html {
  let mut peak = 0L
  for step in steps {
    if step.usage is Some(usage) && usage.prompt_tokens.to_int64() > peak {
      peak = usage.prompt_tokens.to_int64()
    }
  }
  let tile = (label : String, value : String, detail : String) => {
    @html.div(class="usage-tile") <| [
      @html.div(class="usage-tile-label") <| label,
      @html.div(class="usage-tile-value") <| value,
      @html.div(class="usage-tile-detail") <| detail,
    ]
  }
  @html.div(class="usage-tiles") <| [
    tile(
      "Total tokens",
      compact_tokens(totals.total),
      group_digits(totals.total),
    ),
    tile(
      "Input",
      compact_tokens(totals.prompt),
      "\{group_digits(totals.prompt)} prompt tokens",
    ),
    tile(
      "Cache hit rate",
      percent_label(totals.cached, totals.prompt),
      "\{group_digits(totals.cached)} cached · \{group_digits(totals.uncached())} uncached",
    ),
    tile(
      "Output",
      compact_tokens(totals.output),
      "\{group_digits(totals.output)} completion tokens",
    ),
    tile(
      "Steps with usage",
      "\{totals.recorded}",
      "avg \{compact_tokens(totals.total / totals.recorded.to_int64())} per step · peak input \{compact_tokens(peak)}",
    ),
  ]
}

///|
fn usage_notes(steps : Array[StepUsage], totals : UsageTotals) -> @html.Html {
  let missing = steps.length() - totals.recorded
  @html.div(class="usage-notes") <| [
    ..if missing > 0 {
      [
        @html.p(class="usage-note usage-note-missing") <| "\{missing} of \{steps.length()} step\{plural(steps.length())} recorded no usage (written before usage was stored); they are left out of every figure here.",
      ]
    },
    @html.p(class="usage-note") <| "Output includes reasoning tokens: the log does not record them separately. It also does not record which model served each step.",
  ]
}

///|
/// A stacked column per step — cached input, uncached input, output — on one
/// token axis, so a column's height is the step's total. The prompt is resent
/// on every step, so the columns trace the context growing through the
/// session and the cached band shows how much of it the cache absorbed.
fn usage_chart(steps : Array[StepUsage]) -> @html.Html {
  let mut peak = 0L
  for step in steps {
    if step.usage is Some(usage) {
      let height = usage.prompt_tokens.to_int64() +
        usage.completion_tokens.to_int64()
      if height > peak {
        peak = height
      }
    }
  }
  let legend_item = (kind : String, label : String) => {
    @html.span(class="usage-legend-item") <| [
      @html.span(class="usage-swatch usage-\{kind}") <| "",
      @html.text(label),
    ]
  }
  let columns : Array[@html.Html] = [
    for step in steps => {
      match step.usage {
        None =>
          @html.div(
            class="usage-col usage-col-missing",
            title="Step \{step.step} · turn \{step.turn} · no usage recorded",
          ) <| ""
        Some(usage) => {
          let prompt = usage.prompt_tokens.to_int64()
          let cached = usage.prompt_cache_hit_tokens.to_int64()
          let uncached = if prompt > cached { prompt - cached } else { 0L }
          let output = usage.completion_tokens.to_int64()
          let title = "Step \{step.step} · turn \{step.turn}\n" +
            "Cached input \{group_digits(cached)}\n" +
            "Uncached input \{group_digits(uncached)}\n" +
            "Output \{group_digits(output)}\n" +
            "Total \{group_digits(usage.total_tokens.to_int64())}"
          @html.div(class="usage-col", title~) <| [
            @html.div(
              class="usage-stack",
              style=["height: \{css_percent(prompt + output, peak)}"],
            ) <| [
              @html.span(
                class="usage-seg usage-output",
                style=["flex-grow: \{output}"],
              ) <| "",
              @html.span(
                class="usage-seg usage-uncached",
                style=["flex-grow: \{uncached}"],
              ) <| "",
              @html.span(
                class="usage-seg usage-cached",
                style=["flex-grow: \{cached}"],
              ) <| "",
            ],
          ]
        }
      }
    }
  ]
  @html.section(class="usage-section") <| [
    @html.div(class="usage-section-head") <| [
      @html.h2(class="usage-heading") <| "Tokens per step",
      @html.div(class="usage-legend") <| [
        legend_item("cached", "Cached input"),
        legend_item("uncached", "Uncached input"),
        legend_item("output", "Output"),
      ],
    ],
    @html.div(class="usage-chart") <| [
      @html.div(class="usage-axis") <| [
        @html.span(class="usage-axis-max") <| compact_tokens(peak),
        @html.span(class="usage-axis-zero") <| "0",
      ],
      @html.div(
        class="usage-plot",
        attrs=@html.Attrs::build()
          .role("img")
          .aria_label(
            "Stacked columns of cached input, uncached input and output tokens for each of \{steps.length()} steps",
          ),
      ) <| [
        @html.div(
          class="usage-columns",
          style=["min-width: \{steps.length() * 4}px"],
        ) <| columns,
      ],
    ],
    @html.div(class="usage-chart-foot") <| [
      @html.span("step 1"),
      @html.span("step \{steps.length()}"),
    ],
  ]
}

///|
/// The numeric cells every usage table shares, in the header's order.
fn usage_cells(totals : UsageTotals) -> Array[@html.Html] {
  if totals.recorded == 0 {
    return [@html.td(class="num muted", colspan=5) <| "no usage recorded"]
  }
  [
    @html.td(class="num") <| group_digits(totals.prompt),
    @html.td(class="num") <| group_digits(totals.cached),
    @html.td(class="num") <| percent_label(totals.cached, totals.prompt),
    @html.td(class="num") <| group_digits(totals.output),
    @html.td(class="num strong") <| group_digits(totals.total),
  ]
}

///|
fn usage_head_cells() -> Array[@html.Html] {
  [
    @html.th(class="num") <| "Input",
    @html.th(class="num") <| "Cached",
    @html.th(class="num") <| "Hit rate",
    @html.th(class="num") <| "Output",
    @html.th(class="num") <| "Total",
  ]
}

///|
fn usage_turn_table(turns : Array[TurnUsage]) -> @html.Html {
  @html.section(class="usage-section") <| [
    @html.h2(class="usage-heading") <| "By turn",
    @html.div(class="usage-table-wrap") <| [
      @html.table(class="usage-table") <| [
        @html.thead([
          @html.tr(
            [
              @html.th(class="num") <| "Turn",
              @html.th <| "Opened with",
              @html.th(class="num") <| "Steps",
              @html.th(class="num") <| "Time",
              ..usage_head_cells(),
            ],
          ),
        ]),
        @html.tbody(
          [
            for turn in turns => {
              @html.tr(
                [
                  @html.td(class="num") <| "\{turn.number}",
                  @html.td(class="usage-preview", title=turn.preview) <| turn.preview,
                  @html.td(class="num") <| "\{turn.steps}",
                  @html.td(class="num muted") <| turn.duration.unwrap_or(""),
                  ..usage_cells(turn.totals),
                ],
              )
            }
          ],
        ),
      ],
    ],
  ]
}

///|
fn usage_step_table(steps : Array[StepUsage]) -> @html.Html {
  @html.details(class="usage-section usage-steps") <| [
    @html.summary(class="usage-heading") <| "All \{steps.length()} step\{plural(steps.length())}",
    @html.div(class="usage-table-wrap") <| [
      @html.table(class="usage-table") <| [
        @html.thead([
          @html.tr(
            [
              @html.th(class="num") <| "Step",
              @html.th(class="num") <| "Turn",
              @html.th(class="num") <| "Event",
              @html.th(class="num") <| "Tool calls",
              ..usage_head_cells(),
            ],
          ),
        ]),
        @html.tbody(
          [
            for step in steps => {
              let totals = UsageTotals::new()
              if step.usage is Some(usage) {
                totals.add(usage)
              }
              @html.tr(
                [
                  @html.td(class="num") <| "\{step.step}",
                  @html.td(class="num") <| "\{step.turn}",
                  @html.td(class="num muted") <| "#\{step.seq}",
                  @html.td(class="num") <| "\{step.tool_calls}",
                  ..usage_cells(totals),
                ],
              )
            }
          ],
        ),
      ],
    ],
  ]
}

// ---- tests -------------------------------------------------------------------

///|
test "token counts format with separators, compact units and percentages" {
  inspect(group_digits(0L), content="0")
  inspect(group_digits(999L), content="999")
  inspect(group_digits(1000L), content="1,000")
  inspect(group_digits(1234567L), content="1,234,567")
  inspect(compact_tokens(812L), content="812")
  inspect(compact_tokens(24_299L), content="24.2k")
  inspect(compact_tokens(123_456L), content="123k")
  inspect(compact_tokens(1_259_000L), content="1.2M")
  inspect(percent_label(1L, 3L), content="33.3%")
  inspect(percent_label(5L, 0L), content="—")
  inspect(css_percent(1L, 3L), content="33.33%")
  inspect(css_percent(3L, 3L), content="100.00%")
}

///|
test "usage sums per step and per turn, skipping replays and old steps" {
  // Usage reaches a message only from a provider response, so build the
  // messages the way a reader meets them: decoded from the log's JSON.
  let answer = (
    content : String,
    prompt : Int32,
    cached : Int32,
    output : Int32,
  ) => {
    let json : Json = {
      "content": content,
      "tool_calls": [],
      "usage": {
        "prompt_tokens": prompt,
        "completion_tokens": output,
        "total_tokens": prompt + output,
        "prompt_cache_hit_tokens": cached,
        "prompt_cache_miss_tokens": prompt - cached,
      },
    }
    let message : @agent_session.AssistantMessage = @json.from_json(json)
    message
  }
  let session = @agent_session.Session(SessionId("u"), system_prompt="")
    .append(User(UserMessage(Content([Text("first")]))))
    .append(Assistant(answer("a", 1000, 0, 50)))
    // A step from a log written before usage was stored.
    .append(Assistant(AssistantMessage("b")))
    .append(Terminal(Finished("done")))
    .append(User(UserMessage(Content([Text("second")]))))
    .append(Assistant(answer("c", 2000, 1500, 100)))
    // A checkpoint replay re-records an answer and is not a step.
    .append(Assistant(AssistantMessage("c", is_replay=true)))
    .append(Terminal(Finished("done again")))
  let steps = step_usages(session)
  assert_eq(steps.map(step => step.step), [1, 2, 3])
  assert_eq(steps.map(step => step.turn), [1, 1, 2])
  assert_true(steps[1].usage is None)
  let turns = turn_usages(session)
  assert_eq(turns.map(turn => turn.steps), [2, 1])
  assert_eq(turns.map(turn => turn.totals.recorded), [1, 1])
  assert_eq(turns.map(turn => turn.totals.total), [1050L, 2100L])
  assert_eq(turns[1].totals.cached, 1500L)
  assert_eq(turns[1].totals.uncached(), 500L)
  assert_true(session_total_tokens(session) is Some(3150L))
  let empty = @agent_session.Session(SessionId("e"), system_prompt="")
    .append(User(UserMessage(Content([Text("hi")]))))
    .append(Assistant(AssistantMessage("old")))
  assert_true(session_total_tokens(empty) is None)
}
