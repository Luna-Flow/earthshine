// A session's request to its person (`ask`, `decline`, `rescope`) as a card
// in the transcript, in place of the raw tool call: what it asks, and either
// Accept / Decline / Cancel or the answer it got. The answer is read from the
// durable record (`@transcript.answered_requests`), so a request answered from
// another client or the TUI shows as answered here too.

///|
/// One request card's data. Blocks compare by value, so a card re-renders
/// exactly when its own answer arrives.
#derive(Eq)
priv struct RequestView {
  card : @transcript.RequestCard
  answer : @wire.RequestAnswer?
  /// Whether this client may answer: false in a read-only transcript.
  answerable : Bool
}

///|
/// The request cards of one transcript item.
fn Input::request_views(
  self : Input,
  item : @transcript.TranscriptItem,
  answered : Map[String, @wire.RequestAnswer],
) -> Array[RequestView] {
  guard item.kind is Assistant(calls~, ..) else { return [] }
  calls.filter_map(call => {
    call
    .request_card()
    .map(card => {
      card,
      answer: answered.get(card.id),
      answerable: self.source is OpenSeek && !self.archived,
    })
  })
}

///|
fn Input::answered_requests(self : Input) -> Map[String, @wire.RequestAnswer] {
  @transcript.answered_requests(self.items.map(row => row.item))
}

///|
/// The card that stands for `call`, when it raised one of `requests`.
fn request_view_for(
  requests : Array[RequestView],
  call : @transcript.ToolCall,
) -> RequestView? {
  guard call.request_card() is Some(card) else { return None }
  requests.search_by(view => view.card.id == card.id).map(i => requests[i])
}

///|
fn request_kind_label(
  locale : @i18n.Locale,
  kind : @transcript.RequestKind,
) -> String {
  match (kind, locale) {
    (Ask, English) => "Question"
    (Ask, Spanish) => "Pregunta"
    (Ask, SimplifiedChinese) => "问题"
    (Ask, TraditionalChinese) => "問題"
    (Ask, Japanese) => "質問"
    (Decline, English) => "Declined"
    (Decline, Spanish) => "Rechazo"
    (Decline, SimplifiedChinese) => "拒绝"
    (Decline, TraditionalChinese) => "拒絕"
    (Decline, Japanese) => "辞退"
    (Rescope, English) => "Proposed scope"
    (Rescope, Spanish) => "Alcance propuesto"
    (Rescope, SimplifiedChinese) => "建议的范围"
    (Rescope, TraditionalChinese) => "建議的範圍"
    (Rescope, Japanese) => "提案された範囲"
  }
}

///|
fn request_options_label(
  locale : @i18n.Locale,
  kind : @transcript.RequestKind,
) -> String {
  match (kind, locale) {
    (Decline, English) => "Alternatives"
    (Decline, Spanish) => "Alternativas"
    (Decline, SimplifiedChinese) => "可选方案"
    (Decline, TraditionalChinese) => "可選方案"
    (Decline, Japanese) => "代替案"
    (_, English) => "Options"
    (_, Spanish) => "Opciones"
    (_, SimplifiedChinese) => "选项"
    (_, TraditionalChinese) => "選項"
    (_, Japanese) => "選択肢"
  }
}

///|
fn request_answer_action(
  locale : @i18n.Locale,
  answer : @wire.RequestAnswer,
) -> String {
  match (answer, locale) {
    (Accept, English) => "Accept"
    (Accept, Spanish) => "Aceptar"
    (Accept, SimplifiedChinese) => "接受"
    (Accept, TraditionalChinese) => "接受"
    (Accept, Japanese) => "承諾"
    (Decline, English) => "Decline"
    (Decline, Spanish) => "Rechazar"
    (Decline, SimplifiedChinese) => "拒绝"
    (Decline, TraditionalChinese) => "拒絕"
    (Decline, Japanese) => "拒否"
    (Cancel, English) => "Cancel"
    (Cancel, Spanish) => "Cancelar"
    (Cancel, SimplifiedChinese) => "取消"
    (Cancel, TraditionalChinese) => "取消"
    (Cancel, Japanese) => "取り消す"
  }
}

///|
fn request_answer_state(
  locale : @i18n.Locale,
  answer : @wire.RequestAnswer,
) -> String {
  match (answer, locale) {
    (Accept, English) => "You accepted this."
    (Accept, Spanish) => "Lo aceptaste."
    (Accept, SimplifiedChinese) => "你已接受。"
    (Accept, TraditionalChinese) => "你已接受。"
    (Accept, Japanese) => "承諾しました。"
    (Decline, English) => "You declined this."
    (Decline, Spanish) => "Lo rechazaste."
    (Decline, SimplifiedChinese) => "你已拒绝。"
    (Decline, TraditionalChinese) => "你已拒絕。"
    (Decline, Japanese) => "拒否しました。"
    (Cancel, English) => "You cancelled this."
    (Cancel, Spanish) => "Lo cancelaste."
    (Cancel, SimplifiedChinese) => "你已取消。"
    (Cancel, TraditionalChinese) => "你已取消。"
    (Cancel, Japanese) => "取り消しました。"
  }
}

///|
/// The card. `on_answer` sends the person's answer for the request id.
fn request_card_view(
  locale~ : @i18n.Locale = English,
  view : RequestView,
  on_answer : (String, @wire.RequestAnswer) -> @cmd.Cmd,
) -> @html.Html {
  let card = view.card
  let body : Array[@html.Html] = [
    @html.div(class="request-card-kind", request_kind_label(locale, card.kind)),
    @html.div(class="request-card-text", card.text),
  ]
  if !card.options.is_empty() {
    body.push(
      @html.div(
        class="request-card-options-label",
        request_options_label(locale, card.kind),
      ),
    )
    body.push(
      @html.ul(
        class="request-card-options",
        card.options.map(option => @html.li(option)),
      ),
    )
  }
  match view.answer {
    Some(answer) =>
      body.push(
        @html.div(
          class="request-card-state",
          request_answer_state(locale, answer),
        ),
      )
    None =>
      if view.answerable {
        body.push(
          @html.div(
            class="request-card-actions",
            [
              @wire.RequestAnswer::Accept,
              @wire.RequestAnswer::Decline,
              @wire.RequestAnswer::Cancel,
            ].map(answer => {
              @html.button(
                class=if answer is Accept {
                  "composer-approval-action request-card-action request-card-accept"
                } else {
                  "composer-approval-action request-card-action"
                },
                type_="button",
                on_click=on_answer(card.id, answer),
                request_answer_action(locale, answer),
              )
            }),
          ),
        )
      }
  }
  @html.div(class="request-card", body)
}
