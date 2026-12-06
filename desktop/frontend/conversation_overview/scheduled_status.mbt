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
/// One text in each built-in language.
fn pick(
  locale : @i18n.Locale,
  en : String,
  es : String,
  zh : String,
  zht : String,
  ja : String,
) -> String {
  match locale {
    English => en
    Spanish => es
    SimplifiedChinese => zh
    TraditionalChinese => zht
    Japanese => ja
  }
}

///|
/// A unit, as the interval's menu names it.
pub fn unit_label(locale : @i18n.Locale, unit : EveryUnit) -> String {
  match unit {
    Minutes => pick(locale, "minutes", "minutos", "分钟", "分鐘", "分")
    Hours => pick(locale, "hours", "horas", "小时", "小時", "時間")
    Days => pick(locale, "days", "días", "天", "天", "日")
    Weeks => pick(locale, "weeks", "semanas", "周", "週", "週間")
    Months => pick(locale, "months", "meses", "个月", "個月", "か月")
  }
}

///|
/// An interval in minutes, as "every so long".
fn every_text(locale : @i18n.Locale, minutes : Int32) -> String {
  let (n, unit) = every_in_unit(minutes)
  match (locale, unit) {
    (English, Minutes) => "Every \{n} min"
    (English, Hours) => "Every \{n} h"
    (English, Days) => "Every \{n} d"
    (English, Weeks) => "Every \{n} wk"
    (English, Months) => "Every \{n} mo"
    (Spanish, Minutes) => "Cada \{n} min"
    (Spanish, Hours) => "Cada \{n} h"
    (Spanish, Days) => "Cada \{n} d"
    (Spanish, Weeks) => "Cada \{n} sem"
    (Spanish, Months) => "Cada \{n} mes"
    (Japanese, _) => "\{n} \{unit_label(locale, unit)}ごと"
    (SimplifiedChinese, _) | (TraditionalChinese, _) =>
      "每 \{n} \{unit_label(locale, unit)}"
  }
}

///|
/// A span past, as "so long ago".
fn ago_text(locale : @i18n.Locale, span : String) -> String {
  pick(
    locale,
    "\{span} ago",
    "hace \{span}",
    "\{span}前",
    "\{span}前",
    "\{span}前",
  )
}

///|
/// A span to come, as "in so long".
fn in_text(locale : @i18n.Locale, span : String) -> String {
  pick(
    locale,
    "in \{span}",
    "en \{span}",
    "\{span}后",
    "\{span}後",
    "\{span}後",
  )
}

///|
/// The conversation's answer, in a word or two.
fn answer_short(locale : @i18n.Locale, answer : ScheduledAnswer) -> String {
  match answer {
    Waiting | Unknown =>
      pick(
        locale, "Not asked yet", "Sin preguntar", "待询问", "待詢問", "未確認",
      )
    Asking =>
      pick(
        locale, "Deciding", "Decidiendo", "考虑中", "考慮中", "検討中",
      )
    Every(minutes) => every_text(locale, minutes.to_int())
    Declined =>
      pick(locale, "Declined", "Rechazó", "已拒绝", "已拒絕", "辞退")
  }
}

///|
/// The conversation's answer, in full, for its line's tooltip.
fn answer_text(locale : @i18n.Locale, answer : ScheduledAnswer) -> String {
  match answer {
    Waiting | Unknown =>
      pick(
        locale, "The next scheduled turn asks the conversation how often it wants them.",
        "El próximo turno programado pregunta a la conversación con qué frecuencia los quiere.",
        "下一个定时回合会问对话想要多久一次。", "下一個定時回合會問對話想要多久一次。",
        "次の定期ターンで、どのくらいの頻度で欲しいかを会話に尋ねます。",
      )
    Asking =>
      pick(
        locale, "The conversation is deciding in its offer turn.", "La conversación está decidiendo en su turno de oferta.",
        "对话正在询问回合里决定。", "對話正在詢問回合裡決定。",
        "会話は確認ターンの中で決めています。",
      )
    Every(minutes) => {
      let every = every_text(locale, minutes.to_int())
      pick(
        locale,
        "The conversation chose: \{every}, within your plan.",
        "La conversación eligió: \{every}, dentro de tu plan.",
        "对话在你的设置内选择了：\{every}。",
        "對話在你的設定內選擇了：\{every}。",
        "会話はあなたの設定の範囲で選びました：\{every}。",
      )
    }
    Declined =>
      pick(
        locale, "The conversation declined. Turn it off and on to ask again.", "La conversación los rechazó. Apágalo y enciéndelo para preguntar de nuevo.",
        "对话拒绝了。关掉再打开可以重新询问。", "對話拒絕了。關掉再打開可以重新詢問。",
        "会話は断りました。オフにしてから再びオンにすると、もう一度尋ねます。",
      )
  }
}
