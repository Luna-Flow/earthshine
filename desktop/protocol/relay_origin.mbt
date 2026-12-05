///|
/// The origin of the Earthshine relay (`relay/` in this repository): account
/// sign-in, the device list, the remote-access tunnel, Web Push and the
/// hosted browser console. Every Desktop, frontend and console-proxy use of
/// the relay derives from this constant; it must equal the deployed Worker's
/// origin and `PUBLIC_ORIGIN` in `relay/wrangler.jsonc`.
pub const RelayOrigin : String = "https://earthshine-relay.luna-flow.workers.dev"
