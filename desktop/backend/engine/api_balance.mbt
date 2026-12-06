// The `settings.balance` query: ask the selected provider what the configured
// credential can still spend.

///|
const DeepseekBalanceUrl : String = "https://api.deepseek.com/user/balance"

///|
const OpenRouterKeyUrl : String = "https://openrouter.ai/api/v1/key"

///|
const ApiBalanceTimeoutMs : Int32 = 15_000

///|
priv enum BalanceTarget {
  DeepseekBalance(key~ : String)
  OpenRouterBalance(key~ : String)
}

///|
priv suberror MalformedBalance

///|
/// Ask the selected provider for the configured credential's remaining
/// balance.
pub async fn api_balance(manager : EngineManager) -> @protocol.ApiBalanceReply {
  let settings = manager.settings_snapshot()
  let target : BalanceTarget? = match settings.provider {
    Deepseek =>
      match settings.provider_config(Deepseek).api_key {
        Some(key) => Some(DeepseekBalance(key~))
        None => @env.get("DEEPSEEK").map(key => DeepseekBalance(key~))
      }
    OpenRouter =>
      settings.provider_config(OpenRouter).api_key.map(key => {
        OpenRouterBalance(key~)
      })
    Glm | Custom => None
  }
  guard target is Some(target) else { return BalanceUnsupported }
  query_balance(target)
}

///|
async fn query_balance(target : BalanceTarget) -> @protocol.ApiBalanceReply {
  let (name, url, token) = match target {
    DeepseekBalance(key~) => ("DeepSeek", DeepseekBalanceUrl, key)
    OpenRouterBalance(key~) => ("OpenRouter", OpenRouterKeyUrl, key)
  }
  let answer = @async.with_timeout_opt(ApiBalanceTimeoutMs, () => {
    let (response, data) = @http.get(url, headers={
      "Authorization": "Bearer \{token}",
      "Accept": "application/json",
    })
    (response, data.text())
  }) catch {
    error => return BalanceFailed("\{name} is unreachable: \{error}")
  }
  guard answer is Some((response, body)) else {
    return BalanceFailed(
      "\{name} is unreachable: no answer within \{ApiBalanceTimeoutMs / 1000}s",
    )
  }
  guard response.code == 200 else {
    return BalanceFailed("\{name} answered HTTP \{response.code}")
  }
  try {
    let json = @json.parse(body)
    match target {
      DeepseekBalance(..) => BalanceReported(parse_deepseek_balance(json))
      OpenRouterBalance(..) =>
        match parse_openrouter_balance(json) {
          Some(balance) => BalanceReported(balance)
          None => BalanceUnsupported
        }
    }
  } catch {
    _ => BalanceFailed("\{name} answered an unexpected balance format")
  }
}

///|
/// `GET /user/balance`: `is_available` plus one entry per currency, whose
/// amounts are decimal strings.
fn parse_deepseek_balance(
  json : Json,
) -> @protocol.ApiBalance raise MalformedBalance {
  guard json
    is {
      "is_available": True
      | False as available,
      "balance_infos": Array(infos),
      ..
    } else {
    raise MalformedBalance
  }
  let amounts : Array[@protocol.ApiBalanceAmount] = []
  for info in infos {
    guard info
      is { "currency": String(currency), "total_balance": String(total), .. } else {
      raise MalformedBalance
    }
    let amount = @string.parse_double(total) catch {
      _ => raise MalformedBalance
    }
    amounts.push({ currency, amount, })
  }
  { available: available is True, amounts, }
}

///|
/// `GET /api/v1/key`: `limit_remaining` is what the key may still spend in
/// USD, or null when the key has no cap — then the remaining spend is the
/// account's credit, which an inference key cannot read.
fn parse_openrouter_balance(
  json : Json,
) -> @protocol.ApiBalance? raise MalformedBalance {
  guard json is { "data": Object(data), .. } else { raise MalformedBalance }
  match data.get("limit_remaining") {
    None | Some(Null) => None
    Some(Number(remaining, ..)) =>
      Some({
        available: remaining > 0.0,
        amounts: [{ currency: "USD", amount: remaining, }],
      })
    Some(_) => raise MalformedBalance
  }
}
