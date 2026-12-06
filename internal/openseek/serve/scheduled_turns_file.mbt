// The host's scheduled turns file (`--scheduled-turns-file`): whether the
// host allows scheduled turns, each given session's plan, the host's daily
// total over every session, and the ledger every engine of the host records
// its scheduled starts in. The engine reads it again before every check.

///|
/// What the host's file gives this session: its limits, and the host's daily
/// total kept in `ledger`.
priv struct ScheduledTurnsGrant {
  limits : @session.ScheduledTurnLimits
  daily_total : Int32
  ledger : String?
}

///|
/// Read what `json` gives `session`. `None` when the host does not allow
/// scheduled turns or the session has no plan; a malformed file gives
/// nothing, like a missing one.
fn scheduled_turns_grant(
  json : Json,
  session : String,
  clock_ms~ : Int32?,
) -> ScheduledTurnsGrant? {
  guard json
    is {
      "allowed": True,
      "daily_total": Number(total, ..),
      "sessions": Object(sessions),
      ..
    } &&
    sessions.get(session)
    is Some(
      { "every_minutes": Number(every, ..), "daily_cap": Number(cap, ..), .. },
    ) &&
    every >= 1.0 &&
    cap >= 1.0 &&
    total >= 1.0 else {
    return None
  }
  let every_ms = match clock_ms {
    Some(ms) => ms.to_int64()
    None => every.to_int64() * 60_000L
  }
  Some({
    limits: @session.ScheduledTurnLimits::for_plan(
      every={ ms: every_ms, },
      daily_cap=cap.to_int(),
    ),
    daily_total: total.to_int(),
    ledger: match json {
      { "ledger": String(path), .. } if !path.is_blank() => Some(path)
      _ => None
    },
  })
}

///|
/// Read the host's file for `session`; an unreadable one gives nothing.
async fn read_scheduled_turns_grant(
  path : String,
  session : String,
  clock_ms~ : Int32?,
) -> ScheduledTurnsGrant? {
  let text = @core_fs.read_text(path) catch { _ => return None }
  let json = @json.parse(text) catch { _ => return None }
  scheduled_turns_grant(json, session, clock_ms~)
}

///|
const LedgerDay : Int64 = 86_400_000L

///|
/// The ledger is rewritten with only the last day's starts once it holds
/// more lines than this.
const LedgerPruneLines : Int32 = 1000

///|
/// The starts the ledger holds, in unix milliseconds.
async fn ledger_starts(path : String) -> Array[Int64] {
  let text = @core_fs.read_text(path) catch { _ => return [] }
  text
  .split("\n")
  .filter_map(line => {
    let line = line.trim()
    if line.is_empty() {
      None
    } else {
      try @core_string.parse_int64(line) catch {
        _ => None
      } noraise {
        ms => Some(ms)
      }
    }
  })
  .collect()
}

///|
/// Whether the host's daily total leaves room for one more scheduled turn at
/// `now`, by `starts`.
fn ledger_allows(
  starts : Array[Int64],
  daily_total : Int32,
  now : Int64,
) -> Bool {
  starts.filter(ms => ms > now - LedgerDay && ms <= now).length() < daily_total
}

///|
/// Record a scheduled start at `now` in the ledger, and drop the starts
/// older than a day once it has grown long.
async fn ledger_record(
  path : String,
  starts : Array[Int64],
  now : Int64,
) -> Unit {
  if starts.length() >= LedgerPruneLines {
    let kept = starts.filter(ms => ms > now - LedgerDay)
    kept.push(now)
    let text = StringBuilder()
    for ms in kept {
      text.write_string("\{ms}\n")
    }
    @core_fs.write_text(path, text.to_string())
  } else {
    @core_fs.write_text(path, "\{now}\n", append=true, create_mode=OpenOrCreate)
  }
}
