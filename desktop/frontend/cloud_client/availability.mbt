// What the account's relay provides beyond sign-in, devices and push. The
// Earthshine relay (`relay/`) provides neither, so the frontend hides their
// entry points. Flip a switch only together with a relay that serves it.

///|
/// Off for the Earthshine relay. Only tests of the retained Cloud code turn
/// it on, for their own duration (`set_cloud_available`).
let cloud_switch : Ref[Bool] = Ref(false)

///|
/// Whether the relay provides Cloud: chat and history, the Cloud skill
/// library, account preferences and Cloud connectors. Without it no Cloud
/// request leaves the page, so the account's token is never sent to
/// `cloud_origin`.
pub fn cloud_available() -> Bool {
  cloud_switch.val
}

///|
/// For tests of the retained Cloud code only: no relay this frontend ships
/// with provides Cloud.
pub fn set_cloud_available(available : Bool) -> Unit {
  cloud_switch.val = available
}

///|
/// Whether the relay publishes shares: conversation and file Share links and
/// the upload grants a remote client passes to its host. Local Download stays
/// available either way.
pub const SharingAvailable : Bool = false
