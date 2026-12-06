///|
test "DeepSeek balance reports every currency and availability" {
  let balance = parse_deepseek_balance({
    "is_available": true,
    "balance_infos": [
      {
        "currency": "CNY",
        "total_balance": "110.00",
        "granted_balance": "10.00",
        "topped_up_balance": "100.00",
      },
    ],
  })
  assert_eq(balance, {
    available: true,
    amounts: [{ currency: "CNY", amount: 110.0, }],
  })
}

///|
test "DeepSeek reports an exhausted account as unavailable" {
  let balance = parse_deepseek_balance({
    "is_available": false,
    "balance_infos": [{ "currency": "USD", "total_balance": "0.00" }],
  })
  assert_eq(balance, {
    available: false,
    amounts: [{ currency: "USD", amount: 0.0, }],
  })
}

///|
test "malformed DeepSeek balance fails instead of reading as zero" {
  let result = Ok(
    parse_deepseek_balance({
      "is_available": true,
      "balance_infos": [{ "currency": "CNY", "total_balance": "n/a" }],
    }),
  ) catch {
    error => Err(error)
  }
  assert_true(result is Err(MalformedBalance))
}

///|
test "OpenRouter reports remaining cap or None when uncapped" {
  let capped = parse_openrouter_balance({
    "data": {
      "label": "k",
      "limit": 10.0,
      "usage": 7.5,
      "limit_remaining": 2.5,
    },
  })
  assert_eq(
    capped,
    Some({ available: true, amounts: [{ currency: "USD", amount: 2.5, }], }),
  )
  let uncapped = parse_openrouter_balance({
    "data": {
      "label": "k",
      "limit": null,
      "usage": 7.5,
      "limit_remaining": null,
    },
  })
  assert_eq(uncapped, None)
}
