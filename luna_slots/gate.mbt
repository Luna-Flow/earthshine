///|
/// Model slots for every request of this process, as the model client takes
/// them (`@client.install_request_slots`). `process` names this process
/// among the machine's slot holders and must be unique to it; each request
/// holds as `<process>.<n>`. Requests of this process wait in line with
/// every other process's by `priority`, then by when they began to wait.
pub fn request_slots(
  settings : SlotSettings,
  process~ : String,
  priority~ : @vocab.Priority = @vocab.Priority::default(),
) -> @client.RequestSlots {
  let endpoints : Map[String, Endpoint] = Map([])
  let mut next = 0
  {
    acquire: async fn(url, on_wait) {
      let endpoint = match endpoints.get(url) {
        Some(endpoint) => endpoint
        None => {
          let endpoint = Endpoint::open(settings, url)
          endpoints[url] = endpoint
          endpoint
        }
      }
      next += 1
      let held = endpoint.acquire("\{process}.\{next}", priority~, on_wait=waited => {
        on_wait({
          endpoint: waited.endpoint,
          limit: waited.limit,
          in_use: waited.in_use,
          ahead: waited.ahead,
        })
      })
      {
        release: async fn(outcome) {
          held.release(
            match outcome {
              Succeeded => Some(Ok)
              TooMany => Some(TooMany)
              Failed => Some(Other)
              Abandoned => None
            },
          )
        },
      }
    },
  }
}
