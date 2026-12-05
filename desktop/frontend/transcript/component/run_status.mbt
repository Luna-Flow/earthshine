///|
fn run_status_dots(stage : @transcript.RunStage) -> @html.Html {
  let dots = match stage {
    Thinking | Compacting | Retrying(..) => "transcript-run-dots working"
    AwaitingApproval | AwaitingAnswer => "transcript-run-dots paused"
    Starting | Working | Stopping => "transcript-run-dots"
  }
  @html.div(
    class=dots,
    attrs=@html.Attrs::build().aria_hidden("true"),
    Array::makei(4, _ => @html.span("")),
  )
}

///|
fn run_status_row(
  locale : @i18n.Locale,
  run : @transcript.RunHeartbeat,
) -> @html.Html {
  @html.div(
    class=if run.stage is Retrying(..) {
      "transcript-run-status retrying"
    } else {
      "transcript-run-status"
    },
    [
      run_status_dots(run.stage),
      @html.span(class="transcript-run-label", run_status_text(locale, run)),
    ],
  )
}

///|
/// What the live run is doing, in words. While it works, the caption of its
/// latest tool call stands in for the stage. No elapsed time, token count or
/// step number is shown: the person's view carries no performance figures.
fn run_status_text(
  locale : @i18n.Locale,
  run : @transcript.RunHeartbeat,
  working_caption? : String,
) -> String {
  match (run.stage, working_caption) {
    (Working | Thinking, Some(caption)) => caption
    _ => run_stage_label(locale, run.stage)
  }
}

///|
fn run_stage_label(
  locale : @i18n.Locale,
  stage : @transcript.RunStage,
) -> String {
  match (locale, stage) {
    (_, Thinking) => ui(locale, ThinkingLabel)
    (English, Starting) => "Starting…"
    (Spanish, Starting) => "Iniciando…"
    (SimplifiedChinese, Starting) => "正在启动…"
    (TraditionalChinese, Starting) => "正在啟動…"
    (Japanese, Starting) => "起動中…"
    (English, Compacting) => "Compacting context…"
    (Spanish, Compacting) => "Compactando el contexto…"
    (SimplifiedChinese, Compacting) => "正在压缩上下文…"
    (TraditionalChinese, Compacting) => "正在壓縮上下文…"
    (Japanese, Compacting) => "コンテキストを圧縮中…"
    (English, AwaitingApproval) => "Waiting for your approval…"
    (Spanish, AwaitingApproval) => "Esperando tu aprobación…"
    (SimplifiedChinese, AwaitingApproval) => "等待你审批…"
    (TraditionalChinese, AwaitingApproval) => "等待你審批…"
    (Japanese, AwaitingApproval) => "承認を待っています…"
    (English, AwaitingAnswer) => "Waiting for your answer…"
    (Spanish, AwaitingAnswer) => "Esperando tu respuesta…"
    (SimplifiedChinese, AwaitingAnswer) => "等待你回答…"
    (TraditionalChinese, AwaitingAnswer) => "等待你回答…"
    (Japanese, AwaitingAnswer) => "回答を待っています…"
    (English, Retrying(attempt~, max_attempts~, reason~)) =>
      "Retrying · attempt \{attempt}/\{max_attempts} · \{reason}"
    (Spanish, Retrying(attempt~, max_attempts~, reason~)) =>
      "Reintentando · intento \{attempt}/\{max_attempts} · \{reason}"
    (SimplifiedChinese, Retrying(attempt~, max_attempts~, reason~)) =>
      "正在重试 · 第 \{attempt}/\{max_attempts} 次 · \{reason}"
    (TraditionalChinese, Retrying(attempt~, max_attempts~, reason~)) =>
      "正在重試 · 第 \{attempt}/\{max_attempts} 次 · \{reason}"
    (Japanese, Retrying(attempt~, max_attempts~, reason~)) =>
      "再試行中 · \{attempt}/\{max_attempts} 回目 · \{reason}"
    (English, Working) => "Working…"
    (Spanish, Working) => "Trabajando…"
    (SimplifiedChinese, Working) => "正在处理…"
    (TraditionalChinese, Working) => "正在處理…"
    (Japanese, Working) => "処理中…"
    (English, Stopping) => "Stopping…"
    (Spanish, Stopping) => "Deteniendo…"
    (SimplifiedChinese, Stopping) => "正在停止…"
    (TraditionalChinese, Stopping) => "正在停止…"
    (Japanese, Stopping) => "停止中…"
  }
}
