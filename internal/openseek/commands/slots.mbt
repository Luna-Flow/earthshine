///|
/// `earthshine slots`: each endpoint's model slots as this machine shares
/// them (see `@luna_slots`): its current limit, the slots and admission
/// places held and waited for, and whether its ledger balances. `--format
/// json` prints one array of objects.
pub async fn run_slots_command(matches : @argparse.Matches) -> Unit {
  let format = match matches {
    { values: { "format": ["text", ..], .. }, .. } => "text"
    { values: { "format": ["json", ..], .. }, .. } => "json"
    { values: { "format": [other, ..], .. }, .. } =>
      fail("--format must be text or json, not \{other}")
    _ => "text"
  }
  guard @luna_slots.SlotSettings::from_env() is Some(settings) else {
    if format == "json" {
      println("[]")
    } else {
      println("model slots are off")
    }
    return
  }
  let statuses = @luna_slots.statuses(settings)
  if format == "json" {
    println(
      Json::array(statuses.map(status => ToJson::to_json(status))).stringify(),
    )
    return
  }
  if statuses.is_empty() {
    println("no endpoint has been used under \{settings.root}")
  }
  for status in statuses {
    let (slots, places) = status.remainder()
    let ledger = if slots == 0 && places == 0 {
      "balances"
    } else {
      "remainder \{slots} slots, \{places} places"
    }
    println(
      "\{status.endpoint}\tlimit \{status.limit} of \{status.ceiling}\tslots \{status.slots_in_use} in use, \{status.slots_waiting} waiting\tplaces \{status.places_in_use} of \{status.place_room}, \{status.places_waiting} queued\tledger \{ledger}",
    )
  }
}
