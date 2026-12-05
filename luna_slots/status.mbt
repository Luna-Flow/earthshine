///|
/// An endpoint as it stands: its limiter, what is held and waiting, and its
/// ledger's balance.
#derive(Eq, Debug)
pub(all) struct EndpointStatus {
  endpoint : String
  limit : Int32
  ceiling : Int32
  slots_in_use : Int32
  slots_waiting : Int32
  place_room : Int32
  places_in_use : Int32
  places_waiting : Int32
  balance : @resource.SlotBalance
}

///|
/// The ledger's remainder against what is held now, slots then places;
/// `(0, 0)` when the accounting balances.
pub fn EndpointStatus::remainder(self : EndpointStatus) -> (Int32, Int32) {
  self.balance.remainder(
    slots_in_use=self.slots_in_use,
    places_in_use=self.places_in_use,
  )
}

///|
pub impl ToJson for EndpointStatus with fn to_json(self) {
  let (slots, places) = self.remainder()
  {
    "endpoint": Json(self.endpoint),
    "limit": Json(self.limit),
    "ceiling": Json(self.ceiling),
    "slots_in_use": Json(self.slots_in_use),
    "slots_waiting": Json(self.slots_waiting),
    "place_room": Json(self.place_room),
    "places_in_use": Json(self.places_in_use),
    "places_waiting": Json(self.places_waiting),
    "ledger": {
      "acquired": Json(self.balance.acquired),
      "released": Json(self.balance.released),
      "reclaimed": Json(self.balance.reclaimed),
      "admitted": Json(self.balance.admitted),
      "left": Json(self.balance.left),
      "places_reclaimed": Json(self.balance.places_reclaimed),
      "slot_remainder": Json(slots),
      "place_remainder": Json(places),
    },
  }
}

///|
/// The events of the ledger at `path`. A line that cannot be read, such as
/// one cut short by a crash, is skipped.
async fn read_ledger(path : String) -> Array[@resource.SlotEvent] {
  let lines = @fs.read_lines(path) catch { _ => return [] }
  let events = []
  for line in lines {
    let json = @json.parse(line) catch { _ => continue }
    let event : @resource.SlotEvent = match json {
      { "event": "acquired", .. } => Acquired
      { "event": "released", .. } => Released
      { "event": "reclaimed", .. } => Reclaimed
      { "event": "admitted", .. } => Admitted
      { "event": "left", .. } => Left
      { "event": "place_reclaimed", .. } => PlaceReclaimed
      _ => continue
    }
    events.push(event)
  }
  events
}

///|
/// How the endpoint stands now. Slots and places that dead holders left are
/// reclaimed first, so the balance compares like with like.
pub async fn Endpoint::status(self : Endpoint) -> EndpointStatus {
  self.locked(() => {
    let state = self.read_state()
    let slots_in_use = self.count(Slot)
    let places_in_use = self.count(Place)
    let slots_waiting = self.waiters(Slot, except="").length()
    let places_waiting = self.waiters(Place, except="").length()
    {
      endpoint: self.key,
      limit: state.limit,
      ceiling: self.settings.params.ceiling,
      slots_in_use,
      slots_waiting,
      place_room: place_room(state.limit, self.settings.factor),
      places_in_use,
      places_waiting,
      balance: @resource.SlotBalance::of(
        read_ledger(self.dir + "/ledger.jsonl"),
      ),
    }
  })
}

///|
/// Every endpoint under `settings.root`, by name.
pub async fn statuses(settings : SlotSettings) -> Array[EndpointStatus] {
  let names = @fs.readdir(settings.root, sort=true) catch { _ => return [] }
  let out = []
  for name in names {
    let dir = "\{settings.root}/\{name}"
    guard @fs.exists(dir + "/state.lock") || @fs.exists(dir + "/waiting") else {
      continue
    }
    let endpoint : Endpoint = { key: name, dir, settings, }
    out.push(endpoint.status())
  }
  out
}
