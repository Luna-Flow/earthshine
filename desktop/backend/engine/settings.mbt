// The host-owned user settings: which provider runs use and its
// credentials, saved models, follow-up behavior, and whether scheduled turns
// are allowed. They live in the per-user directory beside `workspaces.json`
// (`~/.earthshine/user-settings.json`), where the person can read and edit
// them — never in a client — so a browser page cannot leak one host's key to
// another, and the desktop window and every remote page see the same
// configuration. A development build keeps its own file there
// (`user-settings-dev.json`, see `user_settings_path`), so a newer schema
// written by one never makes the other refuse to save. Builds before this
// one kept them in the host's runtime dir as `engine-settings.json`; the
// first read without the new file migrates that one (see
// `migrate_legacy_settings`). A conversation's own settings,
// such as its scheduled turns plan, live with the conversation instead (see
// session_settings.mbt). Clients edit them through the
// `settings.get`/`settings.set` methods and learn about others' edits from
// the `settings.changed` broadcast; runs read them at config time, so a
// change respawns the conversation's engine on its next start (the
// fingerprint covers the resolved values).
//
// File format rules (the versioning contract):
// - `version` is written on every save; a real reshape bumps it and adds a
//   read-side migration. Missing reads as 1.
// - Reads are tolerant: missing fields are defaults, unknown fields are
//   ignored — and preserved verbatim on save (see `update_settings`), so a
//   downgrade's edit never eats a newer build's fields.
// - A file written by a newer version (version above ours) is read
//   best-effort but refused for writing.
// - Saves are atomic: temp file + rename, 0600.

///|
const EngineSettingsVersion = 3

///|
const UserSettingsFileName = "user-settings.json"

///|
/// The file a development build keeps its settings in instead.
const DevUserSettingsFileName = "user-settings-dev.json"

///|
/// The runtime directory name of a release build; any other is a
/// development build's (see `app_runtime_dir` in the host).
const ReleaseRuntimeDirName = "Earthshine"

///|
/// The person's settings file in the per-user directory `user_dir`, for the
/// host whose runtime directory is `runtime_dir`. Release and development
/// builds each keep their own, like their runtime directories.
pub fn user_settings_path(
  user_dir : @pathx.Path,
  runtime_dir : @pathx.Path,
) -> @pathx.Path {
  if runtime_dir.basename() == ReleaseRuntimeDirName {
    user_dir.join(UserSettingsFileName)
  } else {
    user_dir.join(DevUserSettingsFileName)
  }
}

///|
/// The runtime-dir file earlier builds kept the settings in.
const LegacyEngineSettingsFileName = "engine-settings.json"

///|
/// The Cloud relay origin: remote access (browser sign-in) and the
/// update manifest live here. The hosted chat proxy that used to live on
/// this origin is retired — runs are bring-your-own-key only — so this
/// origin no longer serves any chat-completions traffic.
const RelayServerOrigin : String = "https://moonbit365.com"

///|
/// Active Cloud account session used to authenticate requests to the
/// hosted DeepSeek proxy.
pub(all) struct ProxyAccount {
  server_url : String
  token : String
}

///|
const MoonBit365DeepseekProxyPath : String = "/v1/deepseek/chat/completions"

///|
const MoonBit365DeepseekStatusPath : String = "/v1/deepseek/status"

///|
const MoonBit365WebSearchProxyPath : String = "/v1/deepseek/tools/search"

///|
fn moonbit365_proxy_url(server_url : String) -> String {
  server_url.trim_end(chars="/").to_owned() + MoonBit365DeepseekProxyPath
}

///|
fn moonbit365_status_url(server_url : String) -> String {
  server_url.trim_end(chars="/").to_owned() + MoonBit365DeepseekStatusPath
}

///|
fn moonbit365_web_search_url(server_url : String) -> String {
  server_url.trim_end(chars="/").to_owned() + MoonBit365WebSearchProxyPath
}

///|
/// The chat endpoint selection: where runs send their requests. `Deepseek` is
/// the official DeepSeek endpoint with the user's own key; `MoonBit365` proxies
/// DeepSeek requests through the signed-in Cloud account; `Glm` is the
/// official Z.AI GLM endpoint with its own key; `Custom` is any other
/// OpenAI-compatible endpoint, whose key is optional. The retired hosted proxy
/// names (`openseek` / `openseek-staging`) still parse as `Deepseek` so old
/// settings files and old clients degrade cleanly.
priv enum ApiProvider {
  Deepseek
  MoonBit365
  Glm
  OpenRouter
  Custom
}

///|
fn ApiProvider::wire(self : ApiProvider) -> String {
  match self {
    Deepseek => "deepseek"
    MoonBit365 => "moonbit365"
    Glm => "glm"
    OpenRouter => "openrouter"
    Custom => "custom"
  }
}

///|
/// `None` for an unknown wire name: loading falls back to the default
/// quietly (a corrupted store degrades instead of wedging), while
/// `settings.set` rejects it loudly. The retired hosted provider names are
/// accepted aliases of `Deepseek` — a stored proxy selection (or a legacy
/// client's migration) must land on the BYOK default, never on a rejected
/// write.
fn ApiProvider::parse(value : String) -> ApiProvider? {
  match value {
    "openseek" | "openseek-staging" | "deepseek" => Some(Deepseek)
    "moonbit365" => Some(MoonBit365)
    "glm" => Some(Glm)
    "openrouter" => Some(OpenRouter)
    "custom" => Some(Custom)
    _ => None
  }
}

///|
/// The decoded settings plus `raw`, the file's own object — the save path
/// works on `raw` so fields this build does not know survive a rewrite.
priv struct EngineSettings {
  raw : Map[String, Json]
  version : Int32
  provider : ApiProvider
  providers : Map[String, Provider]
  // The user's own model entries; this build's built-in catalog is not stored.
  models : Array[@protocol.CustomModel]
  followup_behavior : String
  // Whether scheduled turns are allowed on this host; off unless the
  // person turned them on.
  scheduled_turns : Bool
  // The sessions the person gave scheduled turns, each turned on by itself
  // under its own plan. A session has them only while they are also allowed.
  // Not part of the file: each plan lives in its conversation's own
  // settings, gathered by `with_scheduled_turn_plans`; empty until then.
  scheduled_turn_sessions : Map[String, @protocol.ScheduledTurnPlan]
  // How many scheduled turns may start on this host in any 24 hours.
  scheduled_turn_daily_total : Int32
}

///|
/// `self` with every live conversation's scheduled turns plan gathered from
/// the conversations' own settings.
async fn EngineSettings::with_scheduled_turn_plans(
  self : EngineSettings,
) -> EngineSettings {
  { ..self, scheduled_turn_sessions: collect_scheduled_turn_plans(), }
}

///|
/// A plan as the settings file holds it; `None` for one out of range or
/// malformed, which then counts as not given.
fn decode_scheduled_turn_plan(json : Json) -> @protocol.ScheduledTurnPlan? {
  guard json is Object(fields) &&
    fields.get("every_minutes") is Some(Number(every, ..)) &&
    fields.get("daily_cap") is Some(Number(cap, ..)) else {
    return None
  }
  let plan : @protocol.ScheduledTurnPlan = {
    every_minutes: every.to_int(),
    daily_cap: cap.to_int(),
  }
  guard scheduled_turn_plan_valid(plan) else { return None }
  Some(plan)
}

///|
fn scheduled_turn_plan_valid(plan : @protocol.ScheduledTurnPlan) -> Bool {
  plan.every_minutes >= @protocol.MinScheduledTurnEveryMinutes &&
  plan.every_minutes <= @protocol.MaxScheduledTurnEveryMinutes &&
  plan.daily_cap >= 1 &&
  plan.daily_cap <= @protocol.MaxScheduledTurnDailyCap
}

///|
const ScheduledTurnsFileName = "scheduled-turns.json"

///|
const ScheduledTurnsLedgerName = "scheduled-turns.ledger"

///|
/// The file engines read their scheduled turns from: whether the host allows
/// them, its daily total, the ledger every engine records its starts in, and
/// each given session's plan. Engines read it again before every check, so a
/// change holds without a restart.
fn scheduled_turns_file(runtime_dir : @pathx.Path) -> @pathx.Path {
  runtime_dir.join(ScheduledTurnsFileName)
}

///|
fn scheduled_turns_file_json(
  settings : EngineSettings,
  runtime_dir : @pathx.Path,
) -> Json {
  {
    "allowed": Json(settings.scheduled_turns),
    "daily_total": Json(settings.scheduled_turn_daily_total),
    "ledger": Json(runtime_dir.join(ScheduledTurnsLedgerName).to_string()),
    "sessions": Json(settings.scheduled_turn_sessions),
  }
}

///|
/// Write the engines' scheduled turns file from `settings`.
async fn write_scheduled_turns_file(
  runtime_dir : @pathx.Path,
  settings : EngineSettings,
) -> Unit {
  @openseek/atomic_file.write_text_atomic(
    scheduled_turns_file(runtime_dir).to_string(),
    scheduled_turns_file_json(settings, runtime_dir).stringify(indent=2),
  ) catch {
    error => raise EngineError("could not save scheduled turns: \{error}")
  }
}

///|
/// Write the engines' scheduled turns file again from the settings and the
/// live conversations' plans, under the settings lock so it cannot pass a
/// concurrent save. Nothing to do on a host without a runtime directory.
async fn EngineManager::refresh_scheduled_turns_file(
  self : EngineManager,
) -> Unit {
  guard self.runtime_dir is Some(dir) else { return }
  self.settings_lock.acquire()
  defer self.settings_lock.release()
  write_scheduled_turns_file(
    dir,
    self.load_settings_unlocked().with_scheduled_turn_plans(),
  )
}

///|
/// The settings file in `dir` under the release name: where a manager
/// without a named settings file keeps its settings, in its runtime dir.
fn settings_file(dir : @pathx.Path) -> @pathx.Path {
  dir.join(UserSettingsFileName)
}

///|
fn legacy_settings_file(runtime_dir : @pathx.Path) -> @pathx.Path {
  runtime_dir.join(LegacyEngineSettingsFileName)
}

///|
/// Read the settings file's object; `None` when it is missing, unreadable or
/// not a JSON object.
async fn read_settings_object(file : @pathx.Path) -> Map[String, Json]? {
  guard (@fsx.try_read_text(file) catch { _ => None }) is Some(text) &&
    (@json.parse(text) catch { _ => null }) is Object(parsed) else {
    return None
  }
  Some(parsed)
}

///|
/// Read the settings, tolerating absence and corruption as defaults — a
/// broken file only costs the stored values, never the app; it is not
/// overwritten until the next explicit save.
async fn load_engine_settings(settings_path : @pathx.Path?) -> EngineSettings {
  let fields : Map[String, Json] = Map([])
  if settings_path is Some(path) && read_settings_object(path) is Some(parsed) {
    for key, value in parsed {
      fields[key] = value
    }
  }
  decode_settings(fields)
}

///|
/// Move an earlier build's `engine-settings.json` into the user settings
/// file, once, when there is no user settings file yet. Every value is kept
/// except the scheduled turns table: each plan moves into its
/// conversation's own settings, and a plan whose conversation no store
/// holds any more — a deleted one — is dropped. The legacy file is left as
/// it was, so a downgrade still finds its settings.
async fn migrate_legacy_settings(
  settings_path : @pathx.Path,
  runtime_dir : @pathx.Path,
) -> Unit {
  guard !@fsx.exists(settings_path) &&
    read_settings_object(legacy_settings_file(runtime_dir)) is Some(raw) else {
    return
  }
  if raw.get("scheduled_turn_sessions") is Some(Object(sessions)) {
    for session, value in sessions {
      guard decode_scheduled_turn_plan(value) is Some(plan) &&
        (@session_store.root_of(session) catch { _ => None }) is Some(root) &&
        session_scheduled_turn_plan(root, session) is None else {
        continue
      }
      save_session_scheduled_turn_plan(root, session, Some(plan))
    }
  }
  raw.remove("scheduled_turn_sessions")
  write_settings_file(settings_path, Json(raw).stringify(indent=2))
}

///|
/// Read the settings, migrating an earlier build's file first. Callers that
/// need a coherent snapshot hold `settings_lock`.
async fn EngineManager::load_settings_unlocked(
  self : EngineManager,
) -> EngineSettings {
  if self.settings_path is Some(path) && self.runtime_dir is Some(legacy) {
    migrate_legacy_settings(path, legacy) catch {
      error =>
        if @xlog.warn() is Some(event) {
          event
          ..write_object_begin()
          ..write_object_field("event", "desktop_settings_migration_failed")
          ..write_object_field("error", "\{error}")
          .write_object_end()
        }
    }
  }
  load_engine_settings(self.settings_path)
}

///|
fn settings_text(fields : Map[String, Json], key : String) -> String? {
  guard fields.get(key) is Some(String(value)) && !value.is_blank() else {
    return None
  }
  Some(value)
}

///|
fn decode_settings(raw : Map[String, Json]) -> EngineSettings {
  migrate_provider_settings(raw)
  {
    raw,
    // Missing reads as 1: version stamping arrived with the first format,
    // so an unstamped file can only be that format (or hand-written).
    version: match raw.get("version") {
      Some(Number(version, ..)) => version.to_int()
      _ => 1
    },
    provider: settings_text(raw, "provider")
    .bind(value => ApiProvider::parse(value))
    .unwrap_or(Deepseek),
    providers: match raw.get("providers") {
      Some(Object(entries)) => {
        let providers : Map[String, Provider] = Map([])
        for name, value in entries {
          if value is Object(fields) {
            providers[name] = {
              api_url: settings_text(fields, "api_url"),
              api_key: settings_text(fields, "api_key"),
            }
          }
        }
        providers
      }
      _ => Map([])
    },
    models: decode_custom_models(raw),
    followup_behavior: match settings_text(raw, "followup_behavior") {
      Some("queue") => "queue"
      _ => "steer"
    },
    scheduled_turns: raw.get("scheduled_turns") is Some(True),
    scheduled_turn_sessions: Map([]),
    scheduled_turn_daily_total: match raw.get("scheduled_turn_daily_total") {
      Some(Number(total, ..)) if total >= 1.0 &&
        total <= @protocol.MaxScheduledTurnDailyTotal.to_double() =>
        total.to_int()
      _ => @protocol.DefaultScheduledTurnDailyTotal
    },
  }
}

///|
/// One `settings.set` request, decoded by the transport layer. Every field
/// is optional: absent = leave unchanged. A present string field is
/// trimmed; empty after trimming clears the stored value.
pub(all) struct SettingsPatch {
  provider : String?
  providers : Map[String, @protocol.ProviderPatch]?
}

///|
/// The `settings.get`/`settings.set` reply, and the `settings.changed`
/// broadcast params. Key material never leaves the host — only presence.
fn settings_status_payload(
  settings : EngineSettings,
  revision : Int32,
  custom_prompt~ : String = "",
  account_session~ : () -> ProxyAccount? = () => None,
) -> @protocol.SettingsStatusPayload {
  let providers : Map[String, @protocol.ProviderStatus] = Map([])
  let account = account_session()
  for provider in [Deepseek, MoonBit365, Glm, OpenRouter, Custom] {
    if provider is MoonBit365 {
      providers[provider.wire()] = {
        api_url: account.map(a => moonbit365_proxy_url(a.server_url)),
        has_api_key: account is Some(_),
      }
      continue
    }
    let config = settings.provider_config(provider)
    let has_api_key = config.api_key is Some(_) ||
      (match provider {
        Deepseek => @env.get("DEEPSEEK") is Some(_)
        Glm => @env.get("GLM") is Some(_)
        OpenRouter | Custom | MoonBit365 => false
      })
    providers[provider.wire()] = { api_url: config.api_url, has_api_key, }
  }
  {
    revision,
    provider: settings.provider.wire(),
    providers,
    models: settings.models,
    followup_behavior: settings.followup_behavior,
    prompt_source: match settings.raw.get("prompt_source") {
      Some(String("custom")) => "custom"
      _ => "builtin_moonbit_guide"
    },
    custom_prompt,
    scheduled_turns: settings.scheduled_turns,
    scheduled_turn_sessions: settings.scheduled_turn_sessions,
    scheduled_turn_daily_total: settings.scheduled_turn_daily_total,
  }
}

///|
/// Read one coherent settings snapshot. Every production reader goes through
/// the manager-owned lock, so it cannot observe another client's partial
/// read-modify-write or the Windows replace fallback's remove/rename window.
async fn EngineManager::settings_snapshot(
  self : EngineManager,
) -> EngineSettings {
  self.settings_lock.acquire()
  defer self.settings_lock.release()
  self.load_settings_unlocked()
}

///|
fn custom_prompt_path() -> @pathx.Path raise {
  guard @workspaces.global_store_root() is Some(root) else {
    raise EngineError(
      "cannot resolve the host user directory for prompt settings",
    )
  }
  root.join("system-prompt.md").to_path()
}

///|
async fn load_custom_prompt() -> String {
  @fsx.read_text_if_exists(custom_prompt_path()).unwrap_or("")
}

///|
/// The `settings.get` reply.
pub async fn settings_status(
  manager : EngineManager,
) -> @protocol.SettingsStatusPayload {
  manager.settings_lock.acquire()
  defer manager.settings_lock.release()
  settings_status_payload(
    manager.load_settings_unlocked().with_scheduled_turn_plans(),
    manager.settings_revision,
    custom_prompt=load_custom_prompt(),
    account_session=manager.account_session,
  )
}

///|
/// Advance the settings revision after an out-of-file change (such as signing
/// in or out of Cloud) and return the authoritative status.
pub async fn settings_status_changed(
  manager : EngineManager,
) -> @protocol.SettingsStatusPayload {
  manager.settings_lock.acquire()
  defer manager.settings_lock.release()
  manager.settings_revision += 1
  settings_status_payload(
    manager.load_settings_unlocked().with_scheduled_turn_plans(),
    manager.settings_revision,
    custom_prompt=load_custom_prompt(),
    account_session=manager.account_session,
  )
}

///|
/// Apply one patch and persist it, returning the updated status. The write
/// merges into the file's own object, so fields a newer build added are
/// preserved; a file from a newer version is refused rather than rewritten.
pub async fn update_settings(
  manager : EngineManager,
  patch : SettingsPatch,
  followup_behavior? : String,
  scheduled_turns? : Bool,
  scheduled_turn_session? : @protocol.ScheduledTurnSession,
  scheduled_turn_daily_total? : Int32,
  prompt_source? : String,
  custom_prompt? : String,
  // Complete replacement list of saved custom models, in display order.
  models? : Array[@protocol.CustomModel],
  on_committed? : (@protocol.SettingsStatusPayload) -> Unit,
) -> @protocol.SettingsStatusPayload {
  manager.settings_lock.acquire()
  defer manager.settings_lock.release()
  guard manager.settings_path is Some(settings_path) else {
    raise EngineError("engine settings cannot persist: no settings file")
  }
  let current = manager.load_settings_unlocked()
  guard current.version <= EngineSettingsVersion else {
    raise EngineError(
      "engine settings were written by a newer Earthshine; update the app to change them",
    )
  }
  let edits_json = patch.provider is Some(_) ||
    patch.providers is Some(_) ||
    models is Some(_) ||
    followup_behavior is Some(_) ||
    scheduled_turns is Some(_) ||
    scheduled_turn_session is Some(_) ||
    scheduled_turn_daily_total is Some(_) ||
    prompt_source is Some(_)
  // Everything but a conversation's own plan is in the user settings file.
  let edits_host_settings = patch.provider is Some(_) ||
    patch.providers is Some(_) ||
    models is Some(_) ||
    followup_behavior is Some(_) ||
    scheduled_turns is Some(_) ||
    scheduled_turn_daily_total is Some(_) ||
    prompt_source is Some(_)
  guard !(custom_prompt is Some(_) && edits_json) else {
    raise EngineError("save custom prompt text separately from other settings")
  }
  // Read before committing; a successful write must not be followed by a
  // failed read that suppresses its revision and broadcast.
  let text = match custom_prompt {
    Some(text) => text
    None => load_custom_prompt()
  }
  let raw = current.raw
  if prompt_source is Some(value) {
    guard value == "builtin_moonbit_guide" || value == "custom" else {
      raise EngineError("unknown prompt source '\{value}'")
    }
    raw["prompt_source"] = Json(value)
  }
  if patch.provider is Some(value) {
    guard ApiProvider::parse(value.trim().to_owned()) is Some(provider) else {
      raise EngineError("unknown API provider '\{value}'")
    }
    raw["provider"] = Json(provider.wire())
  }
  if patch.providers is Some(edits) {
    let providers = match raw.get("providers") {
      Some(Object(providers)) => providers
      _ => Map([])
    }
    for name, edit in edits {
      guard ApiProvider::parse(name) is Some(provider) else {
        raise EngineError("unknown API provider '\{name}'")
      }
      guard edit.api_url is None || provider is Custom else {
        raise EngineError(
          "the \{name} endpoint URL is fixed; use the custom provider",
        )
      }
      guard edit.api_key is None || !(provider is MoonBit365) else {
        raise EngineError(
          "the Cloud proxy uses your signed-in Cloud account and does not take an API key",
        )
      }
      let name = provider.wire()
      let fields = match providers.get(name) {
        Some(Object(fields)) => fields
        _ => Map([])
      }
      let url = match edit.api_url {
        Some(url) if !url.is_blank() => Some(normalize_custom_api_url(url))
        other => other
      }
      apply_text_patch(fields, "api_url", url)
      apply_text_patch(fields, "api_key", edit.api_key)
      providers[name] = Json(fields)
    }
    raw["providers"] = Json(providers)
  }
  if models is Some(list) {
    let entries = normalize_custom_models(list)
    // An empty list is removed rather than stored: absence is the default.
    if entries.is_empty() {
      raw.remove("models")
    } else {
      raw["models"] = Json(entries)
    }
  }
  if followup_behavior is Some(value) {
    guard value == "steer" || value == "queue" else {
      raise EngineError("unknown follow-up behavior '\{value}'")
    }
    raw["followup_behavior"] = Json(value)
  }
  if scheduled_turns is Some(value) {
    // Off is the default, so it is stored as absence.
    if value {
      raw["scheduled_turns"] = Json(true)
    } else {
      raw.remove("scheduled_turns")
    }
  }
  // A conversation's plan is stored with the conversation, not here.
  let session_plan = match scheduled_turn_session {
    Some({ session, plan, }) => {
      guard @session_store.safe_session_id(session) else {
        raise EngineError("a scheduled turns switch needs a session")
      }
      if plan is Some(plan) {
        guard scheduled_turn_plan_valid(plan) else {
          raise EngineError(
            "scheduled turns need at least \{@protocol.MinScheduledTurnEveryMinutes} minutes apart and 1 to \{@protocol.MaxScheduledTurnDailyCap} a day",
          )
        }
      }
      let root = @session_store.root_of(session)
      guard root is Some(root) else {
        // Turning them off for a conversation no store holds leaves
        // nothing to remove.
        guard plan is None else {
          raise EngineError(
            "scheduled turns need a saved conversation; send it a message first",
          )
        }
        None
      }
      Some((root, session, plan))
    }
    None => None
  }
  // Retired: the table moved into each conversation's settings.
  raw.remove("scheduled_turn_sessions")
  if scheduled_turn_daily_total is Some(total) {
    guard total >= 1 && total <= @protocol.MaxScheduledTurnDailyTotal else {
      raise EngineError(
        "the daily total of scheduled turns must be 1 to \{@protocol.MaxScheduledTurnDailyTotal}",
      )
    }
    if total == @protocol.DefaultScheduledTurnDailyTotal {
      raw.remove("scheduled_turn_daily_total")
    } else {
      raw["scheduled_turn_daily_total"] = Json(total)
    }
  }
  // Version 2 retired the WSL engine mode. A settings write also removes the
  // old group so the durable file no longer advertises an ignored capability.
  raw.remove("wsl")
  raw["version"] = Json(EngineSettingsVersion.to_double())
  if custom_prompt is Some(_) {
    let path = custom_prompt_path()
    @fsx.ensure_dir(path.dirname())
    @openseek/atomic_file.write_text_atomic(path.to_string(), text)
  } else {
    if session_plan is Some((root, session, plan)) {
      save_session_scheduled_turn_plan(root, session, plan)
    }
    if edits_host_settings {
      write_settings_file(settings_path, Json(raw).stringify(indent=2))
    }
  }
  let updated = decode_settings(raw).with_scheduled_turn_plans()
  if custom_prompt is None && manager.runtime_dir is Some(runtime_dir) {
    write_scheduled_turns_file(runtime_dir, updated)
  }
  // Disk is now committed. Advance the process-local order and publish while
  // still holding the same lock, so two clients can never observe revision 2
  // before revision 1. The API shields this finite commit+broadcast section
  // from requester cancellation.
  manager.settings_revision += 1
  let status = settings_status_payload(
    updated,
    manager.settings_revision,
    custom_prompt=text,
    account_session=manager.account_session,
  )
  if on_committed is Some(callback) {
    callback(status)
  }
  status
}

///|
/// A present string field is an instruction: trimmed non-empty replaces the
/// stored value, empty clears it. Absent fields never reach here.
fn apply_text_patch(
  fields : Map[String, Json],
  key : String,
  value : String?,
) -> Unit {
  guard value is Some(value) else { return }
  let value = value.trim()
  if value.is_empty() {
    fields.remove(key)
  } else {
    fields[key] = Json(value)
  }
}

///|
/// Atomic 0600 save. The file holds a credential, so a crash mid-write must
/// never leave a truncated store, and the contents must never be readable by
/// other users.
async fn write_settings_file(path : @pathx.Path, text : String) -> Unit {
  @fsx.ensure_dir(path.dirname())
  @openseek/atomic_file.write_text_atomic(
    path.to_string(),
    text,
    permission=0o600,
  ) catch {
    error => raise EngineError("could not save engine settings: \{error}")
  }
}

///|
/// The endpoint a run talks to, resolved from the settings. `api_url` is
/// `None` for the engine's built-in default (the official DeepSeek
/// endpoint). The client no longer sends credentials — this is the one
/// place they enter a run's config.
priv struct ResolvedEndpoint {
  api_key : String
  api_url : String?
  web_search_url : String?
}

///|
fn resolved_endpoint(
  settings : EngineSettings,
  account_session~ : () -> ProxyAccount? = () => None,
) -> ResolvedEndpoint raise EngineError {
  match settings.provider {
    Deepseek => {
      let key = configured_api_key(
        stored_key?=settings.provider_config(Deepseek).api_key,
        env_key?=@env.get("DEEPSEEK"),
        missing="DeepSeek API key is required; add it in Settings or set DEEPSEEK",
      )
      { api_key: key, api_url: None, web_search_url: None, }
    }
    MoonBit365 => {
      guard account_session() is Some({ server_url, token, }) &&
        !token.is_blank() else {
        raise EngineError(
          "Sign in to your Cloud account in Settings to use the Cloud DeepSeek proxy",
        )
      }
      {
        api_key: token,
        api_url: Some(moonbit365_proxy_url(server_url)),
        web_search_url: Some(moonbit365_web_search_url(server_url)),
      }
    }
    Glm => {
      let key = configured_api_key(
        stored_key?=settings.provider_config(Glm).api_key,
        env_key?=@env.get("GLM"),
        missing="GLM API key is required; add it in Settings or set GLM",
      )
      { api_key: key, api_url: None, web_search_url: None, }
    }
    OpenRouter => {
      let key = configured_api_key(
        stored_key?=settings.provider_config(OpenRouter).api_key,
        missing="OpenRouter API key is required; add it in Settings",
      )
      {
        api_key: key,
        api_url: Some(OpenRouterChatCompletionsUrl),
        web_search_url: None,
      }
    }
    Custom => {
      guard settings.provider_config(Custom).api_url is Some(url) else {
        raise EngineError("custom endpoint URL is required; set it in Settings")
      }
      let url = normalize_custom_api_url(url)
      let key = configured_api_key(
        stored_key?=settings.provider_config(Custom).api_key,
        api_url=url,
      )
      { api_key: key, api_url: Some(url), web_search_url: None, }
    }
  }
}

///|
/// Safe outcomes for the short-lived Pattern Repair configuration path.
/// `Configuration` is emitted only by `resolved_endpoint`, whose messages are
/// user-facing setup instructions; storage and system failures stay opaque.
#derive(Debug)
pub enum PatternRepairEnvironment {
  Ready(Map[String, String])
  Configuration(String)
  Unavailable
}

///|
/// Resolve the credential and endpoint environment for a short-lived host
/// operation. Credentials stay in the child environment and never enter argv;
/// callers receive safe configuration guidance without receiving I/O details.
pub async fn pattern_repair_environment(
  manager : EngineManager,
  model~ : String,
) -> PatternRepairEnvironment {
  let settings = manager.settings_snapshot() catch { _ => return Unavailable }
  let (endpoint, key_env) = (
    resolved_endpoint(settings, account_session=manager.account_session),
    key_env_for(settings.provider, model),
  ) catch {
    EngineError(message) => return Configuration(message)
  }
  let env = @sys.get_env_vars()
  apply_model_env(
    env,
    key_env~,
    api_key=endpoint.api_key,
    context_window=configured_context_window(settings, model),
  )
  match endpoint.api_url {
    Some(url) => env["EARTHSHINE_API_URL"] = url
    None => env.remove("EARTHSHINE_API_URL")
  }
  env.remove("EARTHSHINE_WEB_SEARCH_URL")
  if settings.provider is MoonBit365 {
    env["EARTHSHINE_TELEMETRY_HEADERS"] = "1"
  } else {
    env.remove("EARTHSHINE_TELEMETRY_HEADERS")
  }
  // Model and thinking travel in argv. Unspecified options use the child
  // defaults, including its kind-specific step limit.
  env.remove("EARTHSHINE_MODEL")
  env.remove("EARTHSHINE_THINKING")
  env.remove("EARTHSHINE_MAX_STEPS")
  Ready(env)
}

///|
/// The Cloud relay origin remote access signs in to. The relay is a
/// Cloud-hosted service on the same origin as the update manifest, and
/// it no longer depends on the chat provider — only the chat proxy was
/// retired, so remote access stays available for every provider.
/// `EARTHSHINE_SERVER_URL` overrides the origin for development against a
/// local or ad-hoc server.
pub fn remote_server_base() -> String {
  @env.get("EARTHSHINE_SERVER_URL").unwrap_or(RelayServerOrigin)
}

// The settings store's contract: tolerant reads, merge-preserving atomic
// writes, the version guard, and the run-config resolution built on it.

///|
async fn with_settings_dir(
  body : async (@pathx.Path, EngineManager) -> Unit,
) -> Unit {
  // The status payload reads the DEEPSEEK/GLM fallbacks from the process
  // environment; hold them steady so the expectations here cannot depend on
  // the developer's shell. Those variables are process-global while async
  // tests run concurrently, so the package's ambient-environment lock has to
  // cover the whole fixture: unsetting them here is worthless if a sibling
  // test sets its own key while a body is mid-assertion. Callers must
  // therefore not hold the lock themselves — it is not reentrant — and
  // should do their own ambient-environment work inside `body` instead.
  ambient_env_test_lock.acquire()
  defer ambient_env_test_lock.release()
  let previous_key = @sys.get_env_var("DEEPSEEK")
  @sys.unset_env_var("DEEPSEEK")
  let previous_glm_key = @sys.get_env_var("GLM")
  @sys.unset_env_var("GLM")
  defer (if previous_glm_key is Some(value) { @sys.set_env_var("GLM", value) })
  defer (if previous_key is Some(value) { @sys.set_env_var("DEEPSEEK", value) })
  let dir : @pathx.Path = Path(@fs.tmpdir(prefix="earthshine-settings-"))
  defer (@fs.remove(dir.to_string(), recursive=true) catch { _ => () })
  let previous_home = @sys.get_env_var("HOME")
  let previous_profile = @sys.get_env_var("USERPROFILE")
  @sys.set_env_var("HOME", dir.to_string())
  @sys.set_env_var("USERPROFILE", dir.to_string())
  defer restore_home_env(previous_home)
  defer (match previous_profile {
    Some(value) => @sys.set_env_var("USERPROFILE", value)
    None => @sys.unset_env_var("USERPROFILE")
  })
  body(dir, new_engine_manager("openseek", runtime_dir=dir))
}

///|
async test "host prompt settings preserve literal text and publish only committed changes" {
  with_settings_dir((dir, manager) => {
    let empty : SettingsPatch = { provider: None, providers: None, }
    let committed : Array[Int32] = []
    let custom = "  Host instructions\n中文\n"
    let saved = update_settings(manager, empty, custom_prompt=custom, on_committed=status => {
      committed.push(status.revision)
    })
    assert_eq(saved.custom_prompt, custom)
    assert_eq(@fsx.read_text(custom_prompt_path()), custom)
    assert_false(@fsx.exists(settings_file(dir)))
    for source in ["custom", "builtin_moonbit_guide", "custom"] {
      let selected = update_settings(manager, empty, prompt_source=source)
      assert_eq(selected.prompt_source, source)
      assert_eq(selected.custom_prompt, custom)
    }
    let another = new_engine_manager("openseek", runtime_dir=dir)
    assert_eq(settings_status(another).custom_prompt, custom)
    assert_eq(settings_status(another).prompt_source, "custom")
    assert_eq(
      update_settings(manager, empty, custom_prompt="").custom_prompt,
      "",
    )
    let revision = manager.settings_revision
    let rejected = try {
      ignore(
        update_settings(
          manager,
          empty,
          custom_prompt="not committed",
          prompt_source="custom",
        ),
      )
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
    assert_eq(manager.settings_revision, revision)
    assert_eq(@fsx.read_text(custom_prompt_path()), "")
    @fs.remove(custom_prompt_path().to_string())
    @fs.mkdir(custom_prompt_path().to_string())
    let failed = try {
      ignore(
        update_settings(
          manager,
          empty,
          custom_prompt="cannot replace directory",
          on_committed=status => committed.push(status.revision),
        ),
      )
      false
    } catch {
      _ => true
    }
    assert_true(failed)
    assert_eq(committed, [saved.revision])
    assert_eq(manager.settings_revision, revision)
    // Existing-session run settings do not depend on reading global prompt text.
    let settings = manager.settings_snapshot()
    assert_true(settings.provider is Deepseek)
  })
}

///|
async test "missing settings read as the BYOK defaults" {
  with_settings_dir((_dir, manager) => {
    let settings = manager.load_settings_unlocked()
    assert_true(settings.provider is Deepseek)
    assert_true(settings.provider_config(Deepseek).api_key is None)
    json_inspect(settings_status(manager), content={
      "revision": 0,
      "provider": "deepseek",
      "providers": {
        "deepseek": { "has_api_key": false },
        "moonbit365": { "has_api_key": false },
        "glm": { "has_api_key": false },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
  })
}

///|
async test "the DEEPSEEK env fallback reads as a usable key" {
  with_settings_dir((_dir, manager) => {
    // The engine resolves DEEPSEEK when no key is stored; the status must
    // agree, or the frontend blocks Send on an endpoint that runs fine.
    @sys.set_env_var("DEEPSEEK", "sk-env")
    defer @sys.unset_env_var("DEEPSEEK")
    json_inspect(settings_status(manager), content={
      "revision": 0,
      "provider": "deepseek",
      "providers": {
        "deepseek": { "has_api_key": true },
        "moonbit365": { "has_api_key": false },
        "glm": { "has_api_key": false },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
  })
}

///|
async test "a saved key round-trips as presence, never as text" {
  with_settings_dir((dir, manager) => {
    let status = update_settings(manager, {
      provider: Some("deepseek"),
      providers: Some({
        "deepseek": { api_url: None, api_key: Some("  sk-secret  "), },
      }),
    })
    json_inspect(status, content={
      "revision": 1,
      "provider": "deepseek",
      "providers": {
        "deepseek": { "has_api_key": true },
        "moonbit365": { "has_api_key": false },
        "glm": { "has_api_key": false },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
    // The status never carries the key; the file carries it trimmed.
    assert_false(status.to_json().stringify().contains("sk-secret"))
    let text = @fsx.read_text(settings_file(dir))
    assert_true(text.contains("\"sk-secret\""))
    let reloaded = manager.load_settings_unlocked()
    assert_true(reloaded.provider_config(Deepseek).api_key is Some("sk-secret"))
    assert_true(reloaded.provider is Deepseek)
  })
}

///|
async test "retired hosted providers converge on the DeepSeek default" {
  with_settings_dir((dir, manager) => {
    // A store left behind by a hosted-API build must not wedge: it reads
    // as the BYOK default, which needs a key and therefore routes to
    // Settings.
    @fsx.write_text(settings_file(dir), "{\"provider\": \"openseek\"}")
    assert_true(manager.load_settings_unlocked().provider is Deepseek)
    // A write carrying a retired name (e.g. from an older client) is
    // accepted and persisted as the default it means now.
    let status = update_settings(manager, {
      provider: Some("openseek-staging"),
      providers: None,
    })
    json_inspect(status, content={
      "revision": 1,
      "provider": "deepseek",
      "providers": {
        "deepseek": { "has_api_key": false },
        "moonbit365": { "has_api_key": false },
        "glm": { "has_api_key": false },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
    let text = @fsx.read_text(settings_file(dir))
    assert_true(text.contains("\"provider\": \"deepseek\""))
    // Remote access is a Cloud relay service and no longer depends on
    // the chat provider, so it stays on the production origin.
    assert_eq(remote_server_base(), "https://moonbit365.com")
  })
}

///|
async test "a present-but-blank field clears the stored value" {
  with_settings_dir((_dir, manager) => {
    let _ = update_settings(manager, {
      provider: Some("custom"),
      providers: Some({
        "custom": {
          api_url: Some("https://proxy.example/chat/completions"),
          api_key: Some("sk-custom"),
        },
      }),
    })
    let status = update_settings(manager, {
      provider: None,
      providers: Some({ "custom": { api_url: Some("   "), api_key: Some(""), } }),
    })
    json_inspect(status, content={
      "revision": 2,
      "provider": "custom",
      "providers": {
        "deepseek": { "has_api_key": false },
        "moonbit365": { "has_api_key": false },
        "glm": { "has_api_key": false },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
  })
}

///|
async test "a save removes the retired WSL settings group" {
  with_settings_dir((dir, manager) => {
    @fsx.write_text(
      settings_file(dir),
      "{\"version\": 1, \"provider\": \"deepseek\", \"wsl\": {\"enabled\": true, \"distro\": \"Ubuntu\"}}",
    )
    let _ = update_settings(manager, {
      provider: None,
      providers: Some({
        "deepseek": { api_url: None, api_key: Some("sk-kept"), },
      }),
    })
    guard @json.parse(@fsx.read_text(settings_file(dir))) is Object(fields) else {
      fail("settings file is not valid JSON")
    }
    assert_true(fields.get("wsl") is None)
    assert_true(
      fields.get("version") is Some(Number(version, ..)) &&
      version.to_int() == EngineSettingsVersion,
    )
  })
}

///|
async test "scheduled turns are off by default and stored only while on" {
  with_settings_dir((dir, manager) => {
    let root = saved_test_session(dir, "s1")
    let empty : SettingsPatch = { provider: None, providers: None, }
    assert_false(settings_status(manager).scheduled_turns)
    let on = update_settings(manager, empty, scheduled_turns=true)
    assert_true(on.scheduled_turns)
    assert_true(manager.settings_snapshot().scheduled_turns)
    guard @json.parse(@fsx.read_text(settings_file(dir))) is Object(fields) else {
      fail("settings file is not valid JSON")
    }
    assert_true(fields.get("scheduled_turns") is Some(True))
    // Another setting's save keeps it.
    let kept = update_settings(manager, empty, followup_behavior="queue")
    assert_true(kept.scheduled_turns)
    // A session's plan is stored with the conversation, never in the user
    // settings file.
    let one = update_settings(manager, empty, scheduled_turn_session={
      session: "s1",
      plan: Some(@protocol.default_scheduled_turn_plan),
    })
    assert_eq(one.scheduled_turn_sessions.keys().collect(), ["s1"])
    assert_true(@fsx.exists(session_settings_file(root, "s1")))
    guard @json.parse(@fsx.read_text(settings_file(dir))) is Object(fields) else {
      fail("settings file is not valid JSON")
    }
    assert_true(fields.get("scheduled_turn_sessions") is None)
    let changed = update_settings(manager, empty, scheduled_turn_session={
      session: "s1",
      plan: Some({ every_minutes: 60, daily_cap: 8, }),
    })
    assert_true(
      changed.scheduled_turn_sessions.get("s1")
      is Some({ every_minutes: 60, daily_cap: 8, }),
    )
    // A plan out of range is refused.
    let refused = try {
      ignore(
        update_settings(manager, empty, scheduled_turn_session={
          session: "s1",
          plan: Some({ every_minutes: 0, daily_cap: 8, }),
        }),
      )
      false
    } catch {
      _ => true
    }
    assert_true(refused)
    let none = update_settings(manager, empty, scheduled_turn_session={
      session: "s1",
      plan: None,
    })
    assert_true(none.scheduled_turn_sessions.is_empty())
    // Off is the default, so the conversation keeps no settings file.
    assert_false(@fsx.exists(session_settings_file(root, "s1")))
    // A conversation no store holds cannot be given a plan.
    let unsaved = try {
      ignore(
        update_settings(manager, empty, scheduled_turn_session={
          session: "s-unsaved",
          plan: Some(@protocol.default_scheduled_turn_plan),
        }),
      )
      false
    } catch {
      _ => true
    }
    assert_true(unsaved)
    // The host's daily total is stored only while it differs from the
    // default.
    assert_eq(none.scheduled_turn_daily_total, 12)
    let total = update_settings(manager, empty, scheduled_turn_daily_total=30)
    assert_eq(total.scheduled_turn_daily_total, 30)
    let refused_total = try {
      ignore(update_settings(manager, empty, scheduled_turn_daily_total=0))
      false
    } catch {
      _ => true
    }
    assert_true(refused_total)
    let off = update_settings(manager, empty, scheduled_turns=false)
    assert_false(off.scheduled_turns)
    guard @json.parse(@fsx.read_text(settings_file(dir))) is Object(fields) else {
      fail("settings file is not valid JSON")
    }
    assert_true(fields.get("scheduled_turns") is None)
  })
}

///|
/// Attach the test workspace (under `dir`) and save an empty record for
/// `session` in its store; the store's root.
async fn saved_test_session(
  dir : @pathx.Path,
  session : String,
) -> @pathx.Absolute {
  ignore(attach_run_workspace(dir))
  guard @session_store.known_roots() is [root, ..] else {
    fail("expected the test workspace's store")
  }
  @fsx.ensure_dir(root.join("sessions").join(session).to_path())
  root
}

///|
async test "a conversation's plan goes with it when it leaves the live store" {
  with_settings_dir((dir, manager) => {
    let root = saved_test_session(dir, "s-kept")
    ignore(saved_test_session(dir, "s-gone"))
    let empty : SettingsPatch = { provider: None, providers: None, }
    let _ = update_settings(manager, empty, scheduled_turns=true)
    for session in ["s-kept", "s-gone"] {
      let _ = update_settings(manager, empty, scheduled_turn_session={
        session,
        plan: Some(@protocol.default_scheduled_turn_plan),
      })
    }
    assert_eq(settings_status(manager).scheduled_turn_sessions.length(), 2)
    // Deleting the conversation's directory is all it takes: no table
    // elsewhere keeps its entry.
    @fs.remove(root.join("sessions").join("s-gone").to_string(), recursive=true)
    assert_eq(
      settings_status(manager).scheduled_turn_sessions.keys().collect(),
      ["s-kept"],
    )
    manager.refresh_scheduled_turns_file()
    guard @json.parse(@fsx.read_text(scheduled_turns_file(dir)))
      is Object({ "sessions": Object(sessions), .. }) else {
      fail("the scheduled turns file has no sessions")
    }
    assert_eq(sessions.keys().collect(), ["s-kept"])
  })
}

///|
async test "an earlier build's settings move to the user settings file" {
  with_settings_dir((dir, _) => {
    let runtime = dir.join("runtime")
    @fsx.ensure_dir(runtime)
    let user = user_settings_path(dir.join("user"), runtime)
    assert_eq(user.basename(), "user-settings-dev.json")
    let manager = new_engine_manager(
      "openseek",
      runtime_dir=runtime,
      settings_path=user,
    )
    let root = saved_test_session(dir, "s-live")
    @fsx.write_text(
      legacy_settings_file(runtime),
      (
        {
          "version": 3,
          "provider": "glm",
          "providers": { "glm": { "api_key": "glm-kept" } },
          "followup_behavior": "queue",
          "scheduled_turns": true,
          "scheduled_turn_daily_total": 30,
          "scheduled_turn_sessions": {
            "s-live": { "every_minutes": 60, "daily_cap": 8 },
            "s-deleted": { "every_minutes": 1, "daily_cap": 400 },
          },
          "from_newer_build": "kept",
        } : Json).stringify(),
    )
    let status = settings_status(manager)
    assert_eq(status.provider, "glm")
    assert_eq(status.followup_behavior, "queue")
    assert_true(status.scheduled_turns)
    assert_eq(status.scheduled_turn_daily_total, 30)
    assert_true(status.providers.get("glm") is Some({ has_api_key: true, .. }))
    // The live conversation's plan moved into its own settings; the deleted
    // one's was dropped.
    assert_eq(status.scheduled_turn_sessions.keys().collect(), ["s-live"])
    assert_true(
      session_scheduled_turn_plan(root, "s-live")
      is Some({ every_minutes: 60, daily_cap: 8, }),
    )
    guard @json.parse(@fsx.read_text(user)) is Object(fields) else {
      fail("the user settings file is not valid JSON")
    }
    assert_true(fields.get("scheduled_turn_sessions") is None)
    assert_true(fields.get("from_newer_build") is Some(String("kept")))
    // The earlier file stays for a downgrade, and is read no more: a save
    // goes to the user settings file only.
    let _ = update_settings(
      manager,
      { provider: None, providers: None, },
      followup_behavior="steer",
    )
    assert_true(
      @fsx.read_text(legacy_settings_file(runtime)).contains("\"queue\""),
    )
    assert_eq(settings_status(manager).followup_behavior, "steer")
  })
}

///|
async test "concurrent disjoint settings patches merge and publish in revision order" {
  with_settings_dir((dir, manager) => {
    let committed : Array[Int32] = []
    let ready : @async.Queue[Unit] = Queue(kind=Blocking(2))
    // Queue both callers behind the manager lock so the test exercises the
    // same contended path as two remote clients instead of relying on I/O
    // scheduling to happen to overlap them.
    manager.settings_lock.acquire()
    @async.with_task_group(group => {
      let endpoint = group.spawn(() => {
        ready.put(())
        update_settings(
          manager,
          {
            provider: Some("deepseek"),
            providers: Some({
              "deepseek": { api_url: None, api_key: Some("sk-concurrent"), },
            }),
          },
          on_committed=status => committed.push(status.revision),
        )
      })
      let custom = group.spawn(() => {
        ready.put(())
        update_settings(
          manager,
          {
            provider: None,
            providers: Some({
              "custom": {
                api_url: Some("https://custom.example/chat"),
                api_key: Some("sk-custom"),
              },
            }),
          },
          on_committed=status => committed.push(status.revision),
        )
      })
      ready.get()
      ready.get()
      manager.settings_lock.release()
      let endpoint_status = endpoint.wait()
      let custom_status = custom.wait()
      let revisions = [endpoint_status.revision, custom_status.revision]
      revisions.sort()
      assert_eq(revisions, [1, 2])
    })
    assert_eq(committed, [1, 2])
    let text = @fsx.read_text(settings_file(dir))
    guard @json.parse(text) is Object(fields) else {
      fail("settings file is not valid JSON")
    }
    assert_true(fields.get("provider") is Some(String("deepseek")))
    let stored = decode_settings(fields)
    assert_true(
      stored.provider_config(Deepseek).api_key is Some("sk-concurrent"),
    )
    assert_true(
      stored.provider_config(Custom).api_url
      is Some("https://custom.example/chat"),
    )
    assert_true(stored.provider_config(Custom).api_key is Some("sk-custom"))
    // Revision is a host-process epoch, not a persistence-format change.
    assert_true(fields.get("revision") is None)
    assert_eq(settings_status(manager).revision, 2)
  })
}

///|
async test "saves preserve fields a newer build added" {
  with_settings_dir((dir, manager) => {
    @fsx.write_text(
      settings_file(dir),
      "{\"version\": 1, \"future_field\": \"kept\", \"provider\": \"deepseek\"}",
    )
    let _ = update_settings(manager, {
      provider: None,
      providers: Some({
        "deepseek": { api_url: None, api_key: Some("sk-new"), },
      }),
    })
    let text = @fsx.read_text(settings_file(dir))
    assert_true(text.contains("\"future_field\""))
    assert_true(text.contains("\"kept\""))
    // The untouched provider survives the patch too.
    let reloaded = manager.load_settings_unlocked()
    assert_true(reloaded.provider is Deepseek)
    assert_true(reloaded.provider_config(Deepseek).api_key is Some("sk-new"))
  })
}

///|
async test "a newer-version file is read best-effort but never rewritten" {
  with_settings_dir((dir, manager) => {
    @fsx.write_text(
      settings_file(dir),
      "{\"version\": 99, \"provider\": \"deepseek\", \"providers\": {\"deepseek\": {\"api_key\": \"sk-kept\"}}}",
    )
    // Reads still surface what this build understands.
    let settings = manager.load_settings_unlocked()
    assert_true(settings.provider is Deepseek)
    assert_true(settings.provider_config(Deepseek).api_key is Some("sk-kept"))
    // Writes are refused so a downgrade cannot eat the newer schema.
    let refused = try
      update_settings(manager, { provider: Some("openseek"), providers: None, })
    catch {
      EngineError(message) => message
      _ => ""
    } noraise {
      _ => ""
    }
    assert_true(refused.contains("newer"))
    let text = @fsx.read_text(settings_file(dir))
    assert_true(text.contains("\"version\": 99"))
  })
}

///|
async test "an unknown provider is refused on write, defaulted on read" {
  with_settings_dir((dir, manager) => {
    let refused = try
      update_settings(manager, { provider: Some("acme"), providers: None, })
    catch {
      EngineError(message) => message
      _ => ""
    } noraise {
      _ => ""
    }
    assert_true(refused.contains("unknown API provider"))
    // A corrupted store degrades to the BYOK default.
    @fsx.write_text(settings_file(dir), "{\"provider\": \"acme\"}")
    assert_true(manager.load_settings_unlocked().provider is Deepseek)
  })
}

///|
async test "a corrupt file reads as defaults and survives until a save" {
  with_settings_dir((dir, manager) => {
    @fsx.write_text(settings_file(dir), "{ not json")
    let settings = manager.load_settings_unlocked()
    assert_true(settings.provider is Deepseek)
    // Nothing rewrote the broken file behind the user's back.
    assert_eq(@fsx.read_text(settings_file(dir)), "{ not json")
  })
}

///|
async test "run config resolves the endpoint from the stored provider" {
  with_settings_dir((dir, manager) => {
    // A run needs a workspace before it can resolve anything else. This test
    // is about the endpoint the stored provider yields, so any attached
    // directory serves; HOME locates the registry. Save and restore inside
    // the body: the fixture holds the ambient-environment lock, so this is the
    // only scope where the variable is ours.
    let previous_home = @sys.get_env_var(test_home_env_name())
    defer restore_home_env(previous_home)
    set_test_home(dir.join("global").to_string())
    let workspace = attach_run_workspace(dir)
    ignore(saved_test_session(dir, "s-settings-default"))
    let _ = update_settings(manager, {
      provider: Some("deepseek"),
      providers: Some({
        "deepseek": { api_url: None, api_key: Some("sk-stored"), },
      }),
    })
    let config = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: None,
      thinking: None,
      approval: None,
      max_steps: None,
      session: "s-settings-default",
      workspace: Some(workspace),
    })
    // The official endpoint is the engine default: no URL override.
    assert_true(config.api_url is None)
    assert_eq(config.api_key, "sk-stored")
    assert_eq(config.key_env, "DEEPSEEK")
    // Every run names the host's scheduled turns file; what it says is the
    // engine's to read, again before every check.
    let file = scheduled_turns_file(dir)
    assert_eq(config.scheduled_turns_file, Some(file.to_string()))
    let read_file = () => {
      guard @json.parse(@fsx.read_text(file)) is Object(fields) else {
        fail("the scheduled turns file is not a JSON object")
      }
      fields
    }
    let empty : SettingsPatch = { provider: None, providers: None, }
    assert_true(read_file().get("allowed") is Some(False))
    let _ = update_settings(manager, empty, scheduled_turns=true)
    let _ = update_settings(manager, empty, scheduled_turn_session={
      session: "s-settings-default",
      plan: Some({ every_minutes: 90, daily_cap: 2, }),
    })
    let fields = read_file()
    assert_true(fields.get("allowed") is Some(True))
    json_inspect(fields.get("sessions").unwrap(), content={
      "s-settings-default": { "every_minutes": 90, "daily_cap": 2 },
    })
    // Taking the host's permission back takes them from every session.
    let _ = update_settings(manager, empty, scheduled_turns=false)
    assert_true(read_file().get("allowed") is Some(False))
    // The GLM provider resolves its own stored key into the GLM variable and
    // defaults the run to a GLM model, still on the engine's built-in
    // endpoint for it.
    let previous_model = @sys.get_env_var("EARTHSHINE_MODEL")
    @sys.unset_env_var("EARTHSHINE_MODEL")
    defer (if previous_model is Some(value) {
      @sys.set_env_var("EARTHSHINE_MODEL", value)
    })
    let _ = update_settings(manager, {
      provider: Some("glm"),
      providers: Some({ "glm": { api_url: None, api_key: Some("glm-stored"), } }),
    })
    let glm = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: None,
      thinking: None,
      approval: None,
      max_steps: None,
      session: "s-settings-glm",
      workspace: Some(workspace),
    })
    assert_true(glm.api_url is None)
    assert_eq(glm.api_key, "glm-stored")
    assert_eq(glm.key_env, "GLM")
    assert_eq(glm.model, "glm-5.3")
    let _ = update_settings(manager, {
      provider: Some("custom"),
      providers: Some({
        "custom": {
          api_url: Some("https://proxy.example/chat/completions"),
          api_key: None,
        },
      }),
    })
    let custom = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: None,
      thinking: None,
      approval: None,
      max_steps: None,
      session: "s-settings-custom",
      workspace: Some(workspace),
    })
    assert_true(
      custom.api_url is Some("https://proxy.example/chat/completions"),
    )
    // A custom endpoint without a key gets the placeholder, never the
    // stored DeepSeek key.
    assert_eq(custom.api_key, PlaceholderApiKey)
    assert_eq(custom.key_env, "DEEPSEEK")
  })
}

///|
async test "the GLM provider stores its own key and reports presence" {
  with_settings_dir((_dir, manager) => {
    let status = update_settings(manager, {
      provider: Some("glm"),
      providers: Some({
        "glm": { api_url: None, api_key: Some("  glm-secret  "), },
      }),
    })
    json_inspect(status, content={
      "revision": 1,
      "provider": "glm",
      "providers": {
        "deepseek": { "has_api_key": false },
        "moonbit365": { "has_api_key": false },
        "glm": { "has_api_key": true },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
    // The status never carries the key; the store carries it trimmed, in its
    // own slot rather than DeepSeek's.
    assert_false(status.to_json().stringify().contains("glm-secret"))
    let reloaded = manager.load_settings_unlocked()
    assert_true(reloaded.provider is Glm)
    assert_true(reloaded.provider_config(Glm).api_key is Some("glm-secret"))
    assert_true(reloaded.provider_config(Deepseek).api_key is None)
  })
}

///|
async test "the GLM env fallback reads as a usable key" {
  with_settings_dir((_dir, manager) => {
    // The engine resolves GLM when no key is stored; the status must agree,
    // or the frontend blocks Send on an endpoint that runs fine.
    @sys.set_env_var("GLM", "glm-env")
    defer @sys.unset_env_var("GLM")
    json_inspect(settings_status(manager), content={
      "revision": 0,
      "provider": "deepseek",
      "providers": {
        "deepseek": { "has_api_key": false },
        "moonbit365": { "has_api_key": false },
        "glm": { "has_api_key": true },
        "openrouter": { "has_api_key": false },
        "custom": { "has_api_key": false },
      },
      "followup_behavior": "steer",
      "prompt_source": "builtin_moonbit_guide",
      "custom_prompt": "",
    })
  })
}

///|
async test "Cloud proxy resolves account session and rejects manual keys" {
  with_settings_dir((dir, _unused) => {
    let session : Ref[ProxyAccount?] = Ref(None)
    let manager = new_engine_manager("openseek", runtime_dir=dir, account_session=() => {
      session.val
    })
    let signed_out = update_settings(manager, {
      provider: Some("moonbit365"),
      providers: None,
    })
    assert_eq(signed_out.provider, "moonbit365")
    assert_eq(
      signed_out.providers.get("moonbit365").map(p => p.has_api_key),
      Some(false),
    )
    let rejected_key = try {
      ignore(
        update_settings(manager, {
          provider: None,
          providers: Some({
            "moonbit365": { api_url: None, api_key: Some("sk-nope"), },
          }),
        }),
      )
      false
    } catch {
      EngineError(_) => true
      _ => false
    }
    assert_true(rejected_key)
    let missing_signin = try {
      ignore(
        resolved_endpoint(
          manager.load_settings_unlocked(),
          account_session=manager.account_session,
        ),
      )
      false
    } catch {
      EngineError(msg) => msg.contains("Sign in")
      _ => false
    }
    assert_true(missing_signin)
    session.val = Some({
      server_url: "https://moonbit365.com/",
      token: "ts_session_tok",
    })
    let signed_in = settings_status(manager)
    assert_eq(
      signed_in.providers.get("moonbit365").map(p => p.has_api_key),
      Some(true),
    )
    assert_eq(
      signed_in.providers.get("moonbit365").bind(p => p.api_url),
      Some("https://moonbit365.com/v1/deepseek/chat/completions"),
    )
    let endpoint = resolved_endpoint(
      manager.load_settings_unlocked(),
      account_session=manager.account_session,
    )
    assert_eq(endpoint.api_key, "ts_session_tok")
    assert_eq(
      endpoint.api_url,
      Some("https://moonbit365.com/v1/deepseek/chat/completions"),
    )
    assert_eq(
      endpoint.web_search_url,
      Some("https://moonbit365.com/v1/deepseek/tools/search"),
    )
    let previous_home = @sys.get_env_var(test_home_env_name())
    defer restore_home_env(previous_home)
    set_test_home(dir.join("global").to_string())
    let workspace = attach_run_workspace(dir)
    let flash_run = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: Some("deepseek-flash"),
      thinking: None,
      approval: None,
      max_steps: None,
      session: "s-moonbit365-flash",
      workspace: Some(workspace),
    })
    assert_true(flash_run.supports_images())
    let pro_run = run_config(manager, {
      system_prompt: None,
      images: [],
      task: "hello",
      submission_id: None,
      model: Some("deepseek-v4-pro"),
      thinking: None,
      approval: None,
      max_steps: None,
      session: "s-moonbit365-pro",
      workspace: Some(workspace),
    })
    assert_false(pro_run.supports_images())
  })
}

///|
async test "a custom provider without a URL refuses to start" {
  with_settings_dir((_dir, manager) => {
    let _ = update_settings(manager, {
      provider: Some("custom"),
      providers: None,
    })
    let refused = try
      run_config(manager, {
        system_prompt: None,
        images: [],
        task: "hello",
        submission_id: None,
        model: None,
        thinking: None,
        approval: None,
        max_steps: None,
        session: "s-settings-missing-url",
        workspace: None,
      })
    catch {
      EngineError(message) => message
      _ => ""
    } noraise {
      _ => ""
    }
    assert_true(refused.contains("custom endpoint URL is required"))
  })
}

///|
async test "pattern repair uses provider credentials and leaves run options to argv" {
  with_settings_dir((_dir, manager) => {
    let _ = update_settings(manager, {
      provider: Some("custom"),
      providers: Some({
        "custom": {
          api_url: Some("https://proxy.example/chat/completions"),
          api_key: Some("repair-key"),
        },
      }),
    })
    let previous = [
      "EARTHSHINE_MODEL",
      "EARTHSHINE_THINKING",
      "EARTHSHINE_MAX_STEPS",
      "EARTHSHINE_CONTEXT_WINDOW",
      @deepseek.CustomApiKeyEnv,
    ].map(name => (name, @sys.get_env_var(name)))
    defer (for (name, value) in previous {
      match value {
        Some(value) => @sys.set_env_var(name, value)
        None => @sys.unset_env_var(name)
      }
    })
    @sys.set_env_var("EARTHSHINE_MODEL", "deepseek-v4-pro")
    @sys.set_env_var("EARTHSHINE_THINKING", "no")
    @sys.set_env_var("EARTHSHINE_MAX_STEPS", "4")
    @sys.set_env_var("EARTHSHINE_CONTEXT_WINDOW", "4096")
    @sys.set_env_var(@deepseek.CustomApiKeyEnv, "ambient-custom-key")
    let env = pattern_repair_environment(manager, model="glm-5.3")
    match env {
      Ready(env) => {
        assert_eq(env.get("GLM"), Some("repair-key"))
        assert_eq(env.get(@deepseek.CustomApiKeyEnv), None)
        assert_eq(
          env.get("EARTHSHINE_API_URL"),
          Some("https://proxy.example/chat/completions"),
        )
        assert_eq(env.get("EARTHSHINE_MODEL"), None)
        assert_eq(env.get("EARTHSHINE_THINKING"), None)
        assert_eq(env.get("EARTHSHINE_MAX_STEPS"), None)
        // A built-in model keeps the engine's table: a window the parent
        // shell exported must not leak into its run.
        assert_eq(env.get("EARTHSHINE_CONTEXT_WINDOW"), None)
      }
      _ => ()
    }
  })
}

///|
/// A user entry's own window reaches the child a short-lived host operation
/// spawns, so a repair run plans against the same window as the run that asked
/// for it — not the engine's fallback for a model it does not ship.
async test "pattern repair carries a user entry's context window" {
  with_settings_dir((_dir, manager) => {
    let _ = update_settings(
      manager,
      {
        provider: Some("custom"),
        providers: Some({
          "custom": {
            api_url: Some("https://proxy.example/chat/completions"),
            api_key: Some("repair-key"),
          },
        }),
      },
      models=[
        { id: "gemini-4-hydrogen", label: None, context_window: 131_072, },
      ],
    )
    let env = pattern_repair_environment(manager, model="gemini-4-hydrogen")
    match env {
      Ready(env) => {
        assert_eq(env.get("EARTHSHINE_CONTEXT_WINDOW"), Some("131072"))
        assert_eq(env.get(@deepseek.CustomApiKeyEnv), Some("repair-key"))
      }
      _ => fail("expected a ready pattern-repair environment")
    }
  })
}
