///|
/// A day, in milliseconds: the window a daily cap counts over.
let day_ms : Double = 86400000.0

///|
/// How the conversation answered its scheduled turns, as the last session
/// listing read its event log.
#derive(Eq, Debug)
pub(all) enum ScheduledAnswer {
  /// Given; the offer turn that asks the conversation has not run yet.
  Waiting
  /// The offer turn is running: the conversation is deciding.
  Asking
  /// The conversation asked for a turn at most this many minutes apart.
  Every(Int64)
  /// The conversation declined, or ended its offer turn without answering.
  Declined
  /// Not given, or the host has not read the event log yet.
  Unknown
}

///|
/// When the next scheduled turn may start, at the earliest.
#derive(Eq, Debug)
pub(all) enum NextStart {
  /// Nothing holds it back: it starts at the host's next check, if the
  /// conversation has been quiet for its interval.
  Due
  /// Not before this time, in milliseconds since the epoch.
  At(Double)
}

///|
/// What the card shows of a conversation's scheduled turns under `plan`.
#derive(Eq, Debug)
pub(all) struct ScheduledStatus {
  answer : ScheduledAnswer
  /// A scheduled turn runs now.
  running : Bool
  /// Scheduled turns started in the last 24 hours.
  last_day : Int32
  /// When the last one started, in milliseconds since the epoch.
  last_ms : Double?
  /// `None` while the conversation has not asked for turns.
  next : NextStart?
}

///|
/// Fold the listed `state` into what the card shows, at `now_ms`. The
/// conversation's own interval is kept to the plan's: the host never starts
/// turns closer together than the plan allows, nor more of them in a day.
/// Activity of the conversation's own also holds a turn back; the listing
/// does not carry it, so `next` is the earliest the host may start one.
pub fn scheduled_status(
  state : @protocol.ScheduledTurnState?,
  plan : @protocol.ScheduledTurnPlan,
  now_ms : Double,
) -> ScheduledStatus {
  guard state is Some(state) else {
    return {
      answer: Unknown,
      running: false,
      last_day: 0,
      last_ms: None,
      next: None,
    }
  }
  let answer : ScheduledAnswer = match state.answer {
    "offered" => Waiting
    "offer_running" => Asking
    "every" =>
      match state.every_ms {
        Some(ms) => Every((ms / 60000.0).to_int64())
        None => Unknown
      }
    "declined" => Declined
    _ => Unknown
  }
  let window = state.starts.filter(at => at > now_ms - day_ms && at <= now_ms)
  let mut last_ms : Double? = None
  for at in state.starts {
    if last_ms is Some(last) && last >= at {
      continue
    }
    last_ms = Some(at)
  }
  let next = match answer {
    Every(_) if !state.running => {
      let plan_ms = plan.every_minutes.to_double() * 60000.0
      let every_ms = match state.every_ms {
        Some(ms) if ms > plan_ms => ms
        _ => plan_ms
      }
      let mut until = match last_ms {
        Some(last) => last + every_ms
        None => now_ms
      }
      if window.length() >= plan.daily_cap {
        let mut oldest = window[0]
        for at in window {
          if at < oldest {
            oldest = at
          }
        }
        if oldest + day_ms > until {
          until = oldest + day_ms
        }
      }
      Some(if until > now_ms { At(until) } else { Due })
    }
    _ => None
  }
  { answer, running: state.running, last_day: window.length(), last_ms, next, }
}

///|
/// A span of time as the card says it, to the minute; days past two days.
fn span_text(locale : @i18n.Locale, ms : Double) -> String {
  let minutes = (ms / 60000.0).to_int()
  let (unit_h, unit_m, unit_d) = match locale {
    English => (" h", " min", " d")
    Spanish => (" h", " min", " d")
    SimplifiedChinese => (" 小时", " 分钟", " 天")
    TraditionalChinese => (" 小時", " 分鐘", " 天")
    Japanese => (" 時間", " 分", " 日")
  }
  if minutes < 1 {
    "<1\{unit_m}"
  } else if minutes < 60 {
    "\{minutes}\{unit_m}"
  } else if minutes < 48 * 60 {
    let hours = minutes / 60
    let rest = minutes % 60
    if rest == 0 {
      "\{hours}\{unit_h}"
    } else {
      "\{hours}\{unit_h} \{rest}\{unit_m}"
    }
  } else {
    "\{minutes / (24 * 60)}\{unit_d}"
  }
}

///|
/// The conversation's answer, as the card says it.
fn answer_text(locale : @i18n.Locale, answer : ScheduledAnswer) -> String {
  match (locale, answer) {
    (English, Waiting) =>
      "Waiting to ask the conversation: its next scheduled turn asks how often it wants them."
    (Spanish, Waiting) =>
      "Pendiente de preguntar a la conversación: su próximo turno programado le pregunta con qué frecuencia los quiere."
    (SimplifiedChinese, Waiting) =>
      "等待询问对话：下一个定时回合会问它想要多久一次。"
    (TraditionalChinese, Waiting) =>
      "等待詢問對話：下一個定時回合會問它想要多久一次。"
    (Japanese, Waiting) =>
      "会話への確認待ち：次の定期ターンで、どのくらいの頻度で欲しいかを尋ねます。"
    (English, Asking) => "Asking the conversation now."
    (Spanish, Asking) => "Preguntando a la conversación ahora."
    (SimplifiedChinese, Asking) => "正在询问对话。"
    (TraditionalChinese, Asking) => "正在詢問對話。"
    (Japanese, Asking) => "会話に確認しています。"
    (English, Every(minutes)) =>
      "The conversation asked for one every \{hours_text(minutes.to_int())} h."
    (Spanish, Every(minutes)) =>
      "La conversación pidió uno cada \{hours_text(minutes.to_int())} h."
    (SimplifiedChinese, Every(minutes)) =>
      "对话选择每 \{hours_text(minutes.to_int())} 小时一次。"
    (TraditionalChinese, Every(minutes)) =>
      "對話選擇每 \{hours_text(minutes.to_int())} 小時一次。"
    (Japanese, Every(minutes)) =>
      "会話は \{hours_text(minutes.to_int())} 時間ごとを選びました。"
    (English, Declined) =>
      "The conversation declined. Turn the switch off and on to ask again."
    (Spanish, Declined) =>
      "La conversación los rechazó. Apaga y vuelve a encender el interruptor para preguntar de nuevo."
    (SimplifiedChinese, Declined) =>
      "对话拒绝了。关掉再打开开关可以重新询问。"
    (TraditionalChinese, Declined) =>
      "對話拒絕了。關掉再打開開關可以重新詢問。"
    (Japanese, Declined) =>
      "会話は断りました。スイッチをオフにしてから再びオンにすると、もう一度尋ねます。"
    (English, Unknown) =>
      "The conversation has not been asked yet; it is asked once its host checks."
    (Spanish, Unknown) =>
      "Aún no se ha preguntado a la conversación; se le pregunta cuando el equipo lo compruebe."
    (SimplifiedChinese, Unknown) =>
      "还没有询问对话；主机下次检查时会询问。"
    (TraditionalChinese, Unknown) =>
      "還沒有詢問對話；主機下次檢查時會詢問。"
    (Japanese, Unknown) =>
      "まだ会話に尋ねていません。ホストが次に確認するときに尋ねます。"
  }
}

///|
/// The status rows' lines, in order: running, last, the day's count, next.
fn status_lines(
  locale : @i18n.Locale,
  status : ScheduledStatus,
  plan : @protocol.ScheduledTurnPlan,
  now_ms : Double,
) -> Array[String] {
  let lines : Array[String] = []
  if status.running {
    lines.push(
      match locale {
        English => "A scheduled turn is running."
        Spanish => "Hay un turno programado en curso."
        SimplifiedChinese => "定时回合进行中。"
        TraditionalChinese => "定時回合進行中。"
        Japanese => "定期ターンを実行中です。"
      },
    )
  }
  match status.last_ms {
    Some(last) => {
      let ago = span_text(locale, now_ms - last)
      lines.push(
        match locale {
          English => "Last: \{ago} ago"
          Spanish => "Último: hace \{ago}"
          SimplifiedChinese => "上次：\{ago}前"
          TraditionalChinese => "上次：\{ago}前"
          Japanese => "前回：\{ago}前"
        },
      )
    }
    None =>
      lines.push(
        match locale {
          English => "None has run yet."
          Spanish => "Todavía no se ha ejecutado ninguno."
          SimplifiedChinese => "还没有运行过。"
          TraditionalChinese => "還沒有執行過。"
          Japanese => "まだ実行されていません。"
        },
      )
  }
  let count = status.last_day
  let cap = plan.daily_cap
  lines.push(
    match locale {
      English => "Last 24 hours: \{count} of \{cap}"
      Spanish => "Últimas 24 horas: \{count} de \{cap}"
      SimplifiedChinese => "过去 24 小时：\{count} / \{cap} 次"
      TraditionalChinese => "過去 24 小時：\{count} / \{cap} 次"
      Japanese => "過去 24 時間：\{count} / \{cap} 回"
    },
  )
  match status.next {
    Some(Due) =>
      lines.push(
        match locale {
          English =>
            "Next: at the host's next check, once the conversation has been quiet long enough"
          Spanish =>
            "Siguiente: en la próxima comprobación del equipo, cuando la conversación lleve suficiente tiempo en silencio"
          SimplifiedChinese =>
            "下次：主机下次检查时，且对话已安静足够久"
          TraditionalChinese =>
            "下次：主機下次檢查時，且對話已安靜足夠久"
          Japanese =>
            "次回：ホストの次の確認時（会話が十分に静かになっていれば）"
        },
      )
    Some(At(at)) => {
      let wait = span_text(locale, at - now_ms)
      lines.push(
        match locale {
          English => "Next: in \{wait} at the earliest"
          Spanish => "Siguiente: dentro de \{wait} como pronto"
          SimplifiedChinese => "下次：最早 \{wait}后"
          TraditionalChinese => "下次：最早 \{wait}後"
          Japanese => "次回：早くても \{wait}後"
        },
      )
    }
    None => ()
  }
  lines
}
