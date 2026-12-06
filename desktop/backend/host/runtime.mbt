///|
/// Per-user runtime directory for the host's own state (launch logs, the LSP
/// traffic log, sessions). It lives here instead of inside the .app bundle: a
/// signed bundle is read-only by convention (and may be mounted read-only under
/// app translocation), and writing next to the binary also breaks when a
/// repackage replaces the bundle under a running instance. Picked by compile-
/// time platform, not by probing which directories happen to exist: a stray
/// `~/Library/Application Support` (left by some unrelated app, or by an
/// earlier build of this very check) must never steer Windows or Linux onto
/// the macOS path. Uses each platform's own per-user app-data convention:
/// `~/Library/Application Support/Earthshine` on macOS,
/// `%LOCALAPPDATA%\Earthshine` on Windows, and `$XDG_DATA_HOME/Earthshine`
/// (falling back to `~/.local/share/Earthshine`) elsewhere. A bundle whose name
/// marks it as a development build (`EarthshineDev.app`, `Earthshine-dev.app`)
/// keeps `Earthshine-dev` instead, so a locally packaged app can run beside an
/// installed release without the two sharing one settings file.
/// `EARTHSHINE_STATE_DIR` overrides the whole decision with an absolute
/// directory. An unbundled Moon host instead keeps state under the detected
/// checkout's `desktop/target/dev-state`.
fn app_runtime_dir(executable : String) -> RuntimeDir? {
  if @development.Layout::detect(executable) is Some(layout) {
    let state : @pathx.Path = layout.state_dir()
    return Some(Fixed(state))
  }
  if @env.get("EARTHSHINE_STATE_DIR") is Some(dir) {
    guard !dir.is_blank() else { return None }
    let path : @pathx.Path = Path(dir)
    return Some(Fixed(path.normalize()))
  }
  guard platform_app_data_dir() is Some(app_data) else { return None }
  let (current, legacy) = state_dir_names(executable)
  Some(
    AppData(
      current=app_data.join(current).normalize(),
      legacy=app_data.join(legacy).normalize(),
    ),
  )
}

///|
/// Where the runtime directory comes from: a path used as given, or the
/// per-user app-data directory together with the directory earlier releases
/// used there.
priv enum RuntimeDir {
  Fixed(@pathx.Path)
  AppData(current~ : @pathx.Path, legacy~ : @pathx.Path)
}

///|
/// The state directory one bundle owns. The bundle's own name is the only
/// difference the runtime can see between a release and a locally packaged
/// build of the same app, and those two must not share a settings file: a
/// newer schema written by one makes the other refuse to save. (The user
/// settings themselves live in the per-user directory, and are kept apart
/// there by this directory's name; see `@engine.user_settings_path`.)
/// Returns the current directory name and the one earlier releases used, which
/// `prepared_runtime_dir` moves to the current name on first start.
fn state_dir_names(executable : String) -> (String, String) {
  // The debug package the build makes is `EarthshineDev.app`; a release bundle
  // copied aside for local verification is usually `Earthshine-dev.app`. Keep
  // recognizing legacy `MoonBit365*.app` and `SeekMoon*.app` bundles. The
  // Windows installer moves a colliding program away from this stable data
  // root: stored workspace paths, Git worktrees and Codex rollout paths can all
  // be absolute.
  if executable.contains("EarthshineDev.app") ||
    executable.contains("Earthshine-dev.app") ||
    executable.contains("Earthshine Dev.app") ||
    executable.contains("MoonBit365Dev.app") ||
    executable.contains("MoonBit365-dev.app") ||
    executable.contains("MoonBit365 Dev.app") ||
    executable.contains("SeekMoonDev.app") ||
    executable.contains("SeekMoon-dev.app") ||
    executable.contains("SeekMoon Dev.app") {
    ("Earthshine-dev", "SeekMoon-dev")
  } else {
    ("Earthshine", "SeekMoon")
  }
}

///|
/// The current platform's per-user application-data directory, the parent
/// this app's own `Earthshine` state directory lives under.
fn platform_app_data_dir() -> @pathx.Path? {
  if @async.platform is MacOS {
    guard @home.dir() is Some(home) else { return None }
    return Some(home.join("Library").join("Application Support"))
  }
  if @async.platform is Windows {
    if @env.get("LOCALAPPDATA") is Some(local_app_data) {
      return Some(local_app_data)
    }
    guard @home.dir() is Some(home) else { return None }
    return Some(home.join("AppData").join("Local"))
  }
  if @env.get("XDG_DATA_HOME") is Some(xdg_data_home) {
    return Some(xdg_data_home)
  }
  guard @home.dir() is Some(home) else { return None }
  Some(home.join(".local").join("share"))
}

///|
/// The runtime directory, created on demand. `None` when it cannot be
/// determined or created; callers then fall back to runtime defaults.
/// On the first start after the rename, the app-data directory of an earlier
/// release (`SeekMoon`, `SeekMoon-dev`) moves to its Earthshine name; when that
/// rename fails the host keeps using the old directory and logs why; when
/// both directories exist it keeps the new one and logs the conflict.
pub async fn prepared_runtime_dir(executable : String) -> @pathx.Path? {
  guard app_runtime_dir(executable) is Some(source) else { return None }
  let dir = match source {
    Fixed(dir) => dir
    AppData(current~, legacy~) =>
      match
        @product.migrate_dir(
          legacy.to_string(),
          current.to_string(),
          link_legacy=true,
        ) {
        Failed(message) => {
          if @xlog.warn() is Some(event) {
            event
            ..write_object_begin()
            ..write_object_field("event", "runtime_dir_migration_failed")
            ..write_object_field("from", legacy.to_string())
            ..write_object_field("to", current.to_string())
            ..write_object_field("message", message)
            .write_object_end()
          }
          legacy
        }
        Conflict(message) => {
          // Both directories hold data: keep the current one and say why
          // the legacy one was not moved.
          if @xlog.warn() is Some(event) {
            event
            ..write_object_begin()
            ..write_object_field("event", "runtime_dir_migration_conflict")
            ..write_object_field("from", legacy.to_string())
            ..write_object_field("to", current.to_string())
            ..write_object_field("message", message)
            .write_object_end()
          }
          current
        }
        Unneeded | Moved | MovedAside(_) => current
      }
  }
  let exists = (@fs.kind(dir.to_string()) is Directory) catch {
    @os_error.OsError(NotFound, ..) => false
    error => raise error
  }
  if !exists {
    @fs.mkdir(dir.to_string(), recursive=true) catch {
      _ => return None
    }
  }
  Some(dir)
}
