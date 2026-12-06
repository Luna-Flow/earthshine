// Feature-owned UI messages; all built-in languages are exhaustive.

///|
priv enum UiMessage {
  Overview
  ShowOverview
  HideOverview
  ChangesTitle
  BackgroundTasksTitle
  OpenJobs
  HideJobs
  OpenWorkflows
  HideWorkflows
  ScheduledTitle
  ScheduledNotAllowed
  ScheduledOff
  ScheduledAllowHint
  ScheduledOpenSettings
  ScheduledThisConversation
  ScheduledOffHint
  ScheduledEveryHours
  ScheduledDailyCap
  ScheduledRunning
}

///|
fn text(locale : @i18n.Locale, message : UiMessage) -> String {
  match (locale, message) {
    (English, Overview) => "Overview"
    (Spanish, Overview) => "Resumen"
    (SimplifiedChinese, Overview) => "概览"
    (TraditionalChinese, Overview) => "概覽"
    (Japanese, Overview) => "概要"
    (English, ShowOverview) => "Show overview"
    (Spanish, ShowOverview) => "Mostrar resumen"
    (SimplifiedChinese, ShowOverview) => "显示概览"
    (TraditionalChinese, ShowOverview) => "顯示概覽"
    (Japanese, ShowOverview) => "概要を表示"
    (English, HideOverview) => "Hide overview"
    (Spanish, HideOverview) => "Ocultar resumen"
    (SimplifiedChinese, HideOverview) => "隐藏概览"
    (TraditionalChinese, HideOverview) => "隱藏概覽"
    (Japanese, HideOverview) => "概要を隠す"
    (English, ChangesTitle) => "Changes"
    (Spanish, ChangesTitle) => "Cambios"
    (SimplifiedChinese, ChangesTitle) => "更改"
    (TraditionalChinese, ChangesTitle) => "變更"
    (Japanese, ChangesTitle) => "変更"
    (English, BackgroundTasksTitle) => "Background tasks"
    (Spanish, BackgroundTasksTitle) => "Tareas en segundo plano"
    (SimplifiedChinese, BackgroundTasksTitle) => "后台任务"
    (TraditionalChinese, BackgroundTasksTitle) => "背景任務"
    (Japanese, BackgroundTasksTitle) => "バックグラウンドタスク"
    (English, OpenJobs) => "Open Jobs"
    (Spanish, OpenJobs) => "Abrir Trabajos"
    (SimplifiedChinese, OpenJobs) => "打开后台任务"
    (TraditionalChinese, OpenJobs) => "開啟背景任務"
    (Japanese, OpenJobs) => "バックグラウンドジョブを開く"
    (English, HideJobs) => "Hide Jobs"
    (Spanish, HideJobs) => "Ocultar Trabajos"
    (SimplifiedChinese, HideJobs) => "隐藏后台任务"
    (TraditionalChinese, HideJobs) => "隱藏背景任務"
    (Japanese, HideJobs) => "バックグラウンドジョブを隠す"
    (English, HideWorkflows) => "Hide Workflows"
    (Spanish, HideWorkflows) => "Ocultar Flujos de trabajo"
    (SimplifiedChinese, HideWorkflows) => "隐藏工作流"
    (TraditionalChinese, HideWorkflows) => "隱藏工作流"
    (Japanese, HideWorkflows) => "ワークフローを隠す"
    (English, ScheduledTitle) => "Scheduled turns"
    (Spanish, ScheduledTitle) => "Turnos programados"
    (SimplifiedChinese, ScheduledTitle) => "定时回合"
    (TraditionalChinese, ScheduledTitle) => "定時回合"
    (Japanese, ScheduledTitle) => "定期ターン"
    (English, ScheduledNotAllowed) => "Not allowed"
    (Spanish, ScheduledNotAllowed) => "No permitidos"
    (SimplifiedChinese, ScheduledNotAllowed) => "未允许"
    (TraditionalChinese, ScheduledNotAllowed) => "未允許"
    (Japanese, ScheduledNotAllowed) => "未許可"
    (English, ScheduledOff) => "Off"
    (Spanish, ScheduledOff) => "Desactivados"
    (SimplifiedChinese, ScheduledOff) => "未开启"
    (TraditionalChinese, ScheduledOff) => "未開啟"
    (Japanese, ScheduledOff) => "オフ"
    (English, ScheduledAllowHint) =>
      "This computer does not allow scheduled turns. Allow them in Settings, then turn them on for this conversation here."
    (Spanish, ScheduledAllowHint) =>
      "Este equipo no permite turnos programados. Permítelos en Ajustes y actívalos aquí para esta conversación."
    (SimplifiedChinese, ScheduledAllowHint) =>
      "这台电脑还没有允许定时回合。先在设置中允许，再在这里为这个对话开启。"
    (TraditionalChinese, ScheduledAllowHint) =>
      "這台電腦還沒有允許定時回合。先在設定中允許，再在這裡為這個對話開啟。"
    (Japanese, ScheduledAllowHint) =>
      "このコンピューターでは定期ターンが許可されていません。設定で許可してから、ここでこの会話に対してオンにしてください。"
    (English, ScheduledOpenSettings) => "Open Settings"
    (Spanish, ScheduledOpenSettings) => "Abrir Ajustes"
    (SimplifiedChinese, ScheduledOpenSettings) => "打开设置"
    (TraditionalChinese, ScheduledOpenSettings) => "開啟設定"
    (Japanese, ScheduledOpenSettings) => "設定を開く"
    (English, ScheduledThisConversation) => "For this conversation"
    (Spanish, ScheduledThisConversation) => "Para esta conversación"
    (SimplifiedChinese, ScheduledThisConversation) => "为这个对话开启"
    (TraditionalChinese, ScheduledThisConversation) => "為這個對話開啟"
    (Japanese, ScheduledThisConversation) => "この会話でオン"
    (English, ScheduledOffHint) =>
      "With scheduled turns, the conversation gets time of its own to work without a new message. Each one uses tokens."
    (Spanish, ScheduledOffHint) =>
      "Con turnos programados, la conversación tiene tiempo propio para trabajar sin un mensaje nuevo. Cada uno consume tokens."
    (SimplifiedChinese, ScheduledOffHint) =>
      "开启后，这个对话会在没有新消息时也拥有自己的时间来工作。每次定时回合都会消耗 Token。"
    (TraditionalChinese, ScheduledOffHint) =>
      "開啟後，這個對話會在沒有新訊息時也擁有自己的時間來工作。每次定時回合都會消耗 Token。"
    (Japanese, ScheduledOffHint) =>
      "オンにすると、新しいメッセージがなくてもこの会話が自分の時間で作業します。1 回ごとにトークンを消費します。"
    (English, ScheduledEveryHours) => "At least hours apart"
    (Spanish, ScheduledEveryHours) => "Mínimo de horas entre turnos"
    (SimplifiedChinese, ScheduledEveryHours) => "最短间隔（小时）"
    (TraditionalChinese, ScheduledEveryHours) => "最短間隔（小時）"
    (Japanese, ScheduledEveryHours) => "最短間隔（時間）"
    (English, ScheduledDailyCap) => "At most per day"
    (Spanish, ScheduledDailyCap) => "Máximo por día"
    (SimplifiedChinese, ScheduledDailyCap) => "每天最多（次）"
    (TraditionalChinese, ScheduledDailyCap) => "每天最多（次）"
    (Japanese, ScheduledDailyCap) => "1 日の上限（回）"
    (English, ScheduledRunning) => "Running"
    (Spanish, ScheduledRunning) => "En curso"
    (SimplifiedChinese, ScheduledRunning) => "进行中"
    (TraditionalChinese, ScheduledRunning) => "進行中"
    (Japanese, ScheduledRunning) => "実行中"
    (English, OpenWorkflows) => "Open Workflows"
    (Spanish, OpenWorkflows) => "Abrir Flujos de trabajo"
    (SimplifiedChinese, OpenWorkflows) => "打开工作流"
    (TraditionalChinese, OpenWorkflows) => "開啟工作流"
    (Japanese, OpenWorkflows) => "ワークフローを開く"
  }
}

///|
/// How many tasks are running, for the folded card.
fn running_text(locale : @i18n.Locale, count : Int32) -> String {
  match locale {
    English => "\{count} running"
    Spanish => "\{count} en ejecución"
    SimplifiedChinese => "\{count} 个运行中"
    TraditionalChinese => "\{count} 個執行中"
    Japanese => "\{count} 件実行中"
  }
}

///|
/// Includes unsuccessful terminal outcomes; `more` means older tasks were omitted.
fn finished_text(locale : @i18n.Locale, count : Int32, more : Bool) -> String {
  let count = if more { "\{count}+" } else { count.to_string() }
  match locale {
    English => "\{count} finished"
    Spanish => "\{count} finalizadas"
    SimplifiedChinese => "\{count} 项已结束"
    TraditionalChinese => "\{count} 項已結束"
    Japanese => "\{count} 件終了"
  }
}

///|
/// A plan, as the folded card says it.
fn plan_text(
  locale : @i18n.Locale,
  plan : @protocol.ScheduledTurnPlan,
) -> String {
  let hours = hours_text(plan.every_minutes)
  let cap = plan.daily_cap
  match locale {
    English => "Every \{hours} h · up to \{cap}/day"
    Spanish => "Cada \{hours} h · hasta \{cap}/día"
    SimplifiedChinese => "每 \{hours} 小时 · 每天最多 \{cap} 次"
    TraditionalChinese => "每 \{hours} 小時 · 每天最多 \{cap} 次"
    Japanese => "\{hours} 時間ごと · 1 日最大 \{cap} 回"
  }
}

///|
/// What bounds the plan from above, and that the session may choose less.
fn total_hint(locale : @i18n.Locale, total : Int32) -> String {
  match locale {
    English =>
      "The conversation may choose fewer, or decline. This computer starts at most \{total} a day over every conversation; change that in Settings."
    Spanish =>
      "La conversación puede elegir menos o rechazarlos. Este equipo inicia como máximo \{total} al día entre todas las conversaciones; cámbialo en Ajustes."
    SimplifiedChinese =>
      "对话可以选择更少，或者拒绝。这台电脑所有对话合计每天最多 \{total} 次，可在设置中修改。"
    TraditionalChinese =>
      "對話可以選擇更少，或者拒絕。這台電腦所有對話合計每天最多 \{total} 次，可在設定中修改。"
    Japanese =>
      "会話はより少なく選ぶことも、断ることもできます。このコンピューターは全会話で 1 日最大 \{total} 回まで開始します。設定で変更できます。"
  }
}
