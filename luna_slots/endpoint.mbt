///|
/// One endpoint's slots, admission places and limiter state, shared by every
/// engine process on this machine through a directory:
///
/// - `slot-<i>` (`i < ceiling`): a model request in flight holds an exclusive
///   OS file lock (`flock`) on one of them. The kernel drops the lock when
///   the holding process exits or crashes, so a slot is never lost.
///   `slot-<i>.holder` names the holder while it holds; one left behind next
///   to a free slot means its holder ended without giving it back.
/// - `place-<i>`: the same for sessions admitted to run on the endpoint.
/// - `waiting/<kind>-<holder>`: a request or session that is waiting holds a
///   lock on its own file, whose content is its priority and since when it
///   waits. Room that returns goes to them in `@resource.resume_order`.
/// - `state.json`: the limiter's `limit`, `epoch` and `streak`
///   (`@resource.Limiter`), read and written under `state.lock`.
/// - `ledger.jsonl`: every slot and place taken, given back or reclaimed.
///
/// Every decision is taken under the exclusive lock on `state.lock`, so two
/// processes never take the last slot together.
pub struct Endpoint {
  key : String
  dir : String
  settings : SlotSettings
}

///|
/// The endpoint `url` serves, under `settings.root`; its directory is
/// created when missing.
pub async fn Endpoint::open(settings : SlotSettings, url : String) -> Endpoint {
  let key = endpoint_key(url)
  let dir = "\{settings.root}/\{key}"
  @fs.mkdir(dir + "/waiting", recursive=true, allow_existing=true)
  { key, dir, settings, }
}

///|
/// What the limiter keeps between two decisions.
priv struct State {
  limit : Int32
  epoch : Int32
  streak : Int32
}

///|
fn Endpoint::fresh_state(self : Endpoint) -> State {
  let limiter = @resource.Limiter::new(self.settings.params)
  { limit: limiter.limit, epoch: 0, streak: 0, }
}

///|
/// The saved state, or a fresh one when there is none or it cannot be read
/// (a write cut short by a crash leaves the limit where it starts).
async fn Endpoint::read_state(self : Endpoint) -> State {
  let text = @fs.read_text(self.dir + "/state.json") catch {
    _ => return self.fresh_state()
  }
  let json = @json.parse(text) catch { _ => return self.fresh_state() }
  guard json
    is {
      "limit": Number(limit, ..),
      "epoch": Number(epoch, ..),
      "streak": Number(streak, ..),
      ..
    } else {
    return self.fresh_state()
  }
  let restored = @resource.Limiter::restore(
    self.settings.params,
    limit=limit.to_int(),
    epoch=epoch.to_int(),
    streak=streak.to_int(),
  )
  { limit: restored.limit, epoch: restored.epoch, streak: restored.streak, }
}

///|
async fn Endpoint::write_state(self : Endpoint, state : State) -> Unit {
  let json : Json = {
    "limit": Json(state.limit),
    "epoch": Json(state.epoch),
    "streak": Json(state.streak),
  }
  @fs.write_text(
    self.dir + "/state.json",
    json.stringify(),
    create_mode=CreateOrTruncate,
  )
}

///|
/// Run `body` holding the exclusive lock on `state.lock`.
async fn[T] Endpoint::locked(self : Endpoint, body : async () -> T) -> T {
  let file = @fs.open(
    self.dir + "/state.lock",
    mode=ReadWrite,
    create_mode=OpenOrCreate,
  )
  defer file.close()
  file.lock(Exclusive)
  defer file.unlock()
  body()
}

///|
/// Append `event` to the ledger. Called under the state lock only. A slot or
/// place taken records `held`, how many are held with it, and `room`, how
/// many the limit allowed when it was taken.
async fn Endpoint::record(
  self : Endpoint,
  event : @resource.SlotEvent,
  holder : String,
  index : Int32,
  held? : Int32,
  room? : Int32,
) -> Unit {
  let name = match event {
    Acquired => "acquired"
    Released => "released"
    Reclaimed => "reclaimed"
    Admitted => "admitted"
    Left => "left"
    PlaceReclaimed => "place_reclaimed"
  }
  let line : Json = {
    "event": Json(name),
    "holder": Json(holder),
    "index": Json(index),
    "ms": Json::number(@env.now().reinterpret_as_int64().to_double()),
  }
  if (line, held, room) is (Object(fields), Some(held), Some(room)) {
    fields["held"] = Json(held)
    fields["room"] = Json(room)
  }
  @fs.write_text(
    self.dir + "/ledger.jsonl",
    line.stringify() + "\n",
    append=true,
    create_mode=OpenOrCreate,
  )
}

///|
/// The two things an endpoint hands out.
priv enum Kind {
  Slot
  Place
}

///|
fn Kind::prefix(self : Kind) -> String {
  match self {
    Slot => "slot"
    Place => "place"
  }
}

///|
/// How many files of `kind` there are: the ceiling for slots, the most
/// places the factor can allow for places.
fn Endpoint::capacity(self : Endpoint, kind : Kind) -> Int32 {
  match kind {
    Slot => self.settings.params.ceiling
    Place => place_room(self.settings.params.ceiling, self.settings.factor)
  }
}

///|
/// How many sessions may hold a place under `limit`: `limit * factor`,
/// never less than one, so a shrunken limit still lets work go on.
fn place_room(limit : Int32, factor : Double) -> Int32 {
  let room = (limit.to_double() * factor).to_int()
  if room < 1 {
    1
  } else {
    room
  }
}

///|
/// Whether some open file description holds a lock on `path`. A free file
/// with a holder note beside it was left by a holder that ended without
/// giving it back: the note is removed and `reclaimed` is recorded.
async fn Endpoint::held(self : Endpoint, kind : Kind, index : Int32) -> Bool {
  let path = "\{self.dir}/\{kind.prefix()}-\{index}"
  let file = @fs.open(path, mode=ReadWrite, create_mode=OpenOrCreate)
  defer file.close()
  let free = file.try_lock(Exclusive)
  guard free else { return true }
  defer file.unlock()
  let note = path + ".holder"
  if @fs.exists(note) {
    let holder = @fs.read_text(note) catch { _ => "" }
    @fs.remove(note, allow_missing=true)
    self.record(
      match kind {
        Slot => Reclaimed
        Place => PlaceReclaimed
      },
      holder,
      index,
    )
  }
  false
}

///|
/// How many of `kind` are held now. Reclaims what dead holders left.
async fn Endpoint::count(self : Endpoint, kind : Kind) -> Int32 {
  let mut held = 0
  for index in 0..<self.capacity(kind) {
    if self.held(kind, index) {
      held += 1
    }
  }
  held
}

///|
/// Take a free one of `kind` for `holder`, keeping its file open and
/// locked; with it `held` are held, of the `room` the limit allows. `None`
/// when every one is held.
async fn Endpoint::take(
  self : Endpoint,
  kind : Kind,
  holder : String,
  held~ : Int32,
  room~ : Int32,
) -> (Int32, @fs.File)? {
  for index in 0..<self.capacity(kind) {
    let path = "\{self.dir}/\{kind.prefix()}-\{index}"
    let file = @fs.open(path, mode=ReadWrite, create_mode=OpenOrCreate)
    let got = {
      errdefer file.close()
      file.try_lock(Exclusive)
    }
    if !got {
      file.close()
      continue
    }
    // A note left by a holder that ended without giving this one back.
    let note = path + ".holder"
    if @fs.exists(note) {
      let previous = @fs.read_text(note) catch { _ => "" }
      self.record(
        match kind {
          Slot => Reclaimed
          Place => PlaceReclaimed
        },
        previous,
        index,
      )
    }
    @fs.write_text(note, holder, create_mode=CreateOrTruncate)
    self.record(
      match kind {
        Slot => Acquired
        Place => Admitted
      },
      holder,
      index,
      held~,
      room~,
    )
    return Some((index, file))
  }
  None
}

///|
/// Give back `kind` number `index`, held through `file`, which the caller
/// closes. Under the state lock.
async fn Endpoint::give_back(
  self : Endpoint,
  kind : Kind,
  holder : String,
  index : Int32,
  file : @fs.File,
) -> Unit {
  @fs.remove("\{self.dir}/\{kind.prefix()}-\{index}.holder", allow_missing=true)
  self.record(
    match kind {
      Slot => Released
      Place => Left
    },
    holder,
    index,
  )
  file.unlock()
}

///|
/// Who waits for `kind`, as `resume_order` sees them: the live waiters'
/// files, read under the state lock. A file nobody holds a lock on belongs to
/// a waiter that ended, and is removed. `holder`'s own file is left out.
async fn Endpoint::waiters(
  self : Endpoint,
  kind : Kind,
  except~ : String,
) -> Array[@resource.SuspendedSession] {
  let prefix = kind.prefix() + "-"
  let names = @fs.readdir(self.dir + "/waiting") catch { _ => [] }
  let waiting = []
  for name in names {
    guard name.strip_prefix(prefix) is Some(holder) else { continue }
    let holder = holder.to_owned()
    guard holder != except else { continue }
    let path = "\{self.dir}/waiting/\{name}"
    let file = @fs.open(path, mode=ReadWrite, create_mode=OpenOrCreate) catch {
      _ => continue
    }
    let dead = file.try_lock(Exclusive) catch { _ => false }
    if dead {
      file.unlock()
      file.close()
      @fs.remove(path, allow_missing=true)
      continue
    }
    file.close()
    let text = @fs.read_text(path) catch { _ => "" }
    // An entry still being written goes last.
    let parsed = @json.parse(text) catch { _ => Json::null() }
    let (rank, since) = match parsed {
      { "rank": Number(rank, ..), "since": Number(since, ..), .. } =>
        (rank.to_int(), since.to_int64())
      _ => (@vocab.Priority::default().rank, 9223372036854775807L)
    }
    let entry : @resource.SuspendedSession = {
      id: { value: holder, },
      priority: { rank, },
      suspended_at: { ms: since, },
    }
    waiting.push(entry)
  }
  waiting
}

///|
/// A waiter's own entry in `waiting/`, held while it waits.
priv struct Waiting {
  path : String
  file : @fs.File
}

///|
/// Enter `holder` among the waiters for `kind`. Under the state lock.
async fn Endpoint::enter_waiting(
  self : Endpoint,
  kind : Kind,
  holder : String,
  priority : @vocab.Priority,
  since : Int64,
) -> Waiting {
  let path = "\{self.dir}/waiting/\{kind.prefix()}-\{holder}"
  let file = @fs.open(path, mode=ReadWrite, create_mode=CreateOrTruncate)
  file.lock(Exclusive)
  let entry : Json = {
    "rank": Json(priority.rank),
    "since": Json::number(since.to_double()),
  }
  {
    errdefer {
      file.unlock()
      file.close()
    }
    file.write(@utf8.encode(entry.stringify()))
  }
  { path, file, }
}

///|
/// Leave the waiters. Under the state lock.
async fn Waiting::leave(self : Waiting) -> Unit {
  @fs.remove(self.path, allow_missing=true)
  self.file.unlock()
  self.file.close()
}
