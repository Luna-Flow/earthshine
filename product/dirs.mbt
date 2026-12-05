///|
/// The per-user directory under the home directory (`~/.earthshine`).
pub const UserDirName : String = ".earthshine"

///|
/// The per-user directory earlier releases used (`~/.openseek`).
pub const LegacyUserDirName : String = ".openseek"

///|
/// The directory a workspace keeps its sessions and memory in.
pub const ProjectDirName : String = ".earthshine"

///|
/// The workspace directory earlier releases used.
pub const LegacyProjectDirName : String = ".openseek"

///|
/// The outcome of moving a directory from its legacy name to its current one.
#derive(Debug, Eq)
pub(all) enum DirMigration {
  /// There was nothing to move: the legacy directory is absent, or it is the
  /// link an earlier migration left behind.
  Unneeded
  /// The legacy directory now lives at the current path. Per-user directories
  /// also leave a symbolic link at the legacy path outside Windows, so
  /// absolute paths that earlier releases recorded (session roots, Codex
  /// rollouts, registered workspaces) keep resolving.
  Moved
  /// The current directory held only what a first start creates. It was
  /// renamed to this path, and then the legacy directory moved as in `Moved`.
  MovedAside(String)
  /// Both directories hold data. Neither is changed: the current one stays in
  /// use and the legacy one is left for the user. The string explains this
  /// for a warning.
  Conflict(String)
  /// The rename failed with this message; the legacy directory is unchanged.
  Failed(String)
}

///|
/// Move `legacy` to `current` with one rename when `legacy` is a real
/// directory (not the link an earlier migration left) and `current` does not
/// exist. Never merges or overwrites.
///
/// When both exist and `disposable(current)` says `current` only holds what a
/// first start creates, `current` is renamed to `<current>.fresh-<ms>` first,
/// and the legacy directory moves in its place. This repairs a start that
/// created the new directory before migrating. Otherwise both stay as they
/// are and the result is `Conflict`.
///
/// With `link_legacy`, a best-effort symbolic link at `legacy` then points to
/// `current` (not on Windows, where links need extra privileges).
pub async fn migrate_dir(
  legacy : String,
  current : String,
  link_legacy~ : Bool = false,
  disposable? : async (String) -> Bool,
) -> DirMigration {
  let legacy_kind = Some(@fs.kind(legacy, follow_symlink=false)) catch {
    _ => None
  }
  guard legacy_kind is Some(Directory) else { return Unneeded }
  let has_current = @fs.exists(current) catch { _ => true }
  let mut aside = None
  if has_current {
    let fresh = match disposable {
      Some(check) => check(current)
      None => false
    }
    guard fresh else {
      return Conflict(
        "both \{legacy} and \{current} exist; using \{current} and leaving \{legacy} untouched. Move what you need from \{legacy} into \{current}, then remove \{legacy}.",
      )
    }
    let target = current + ".fresh-" + @sys.now().to_string()
    @fs.rename(current, target, replace=false) catch {
      error => return Failed("\{error}")
    }
    aside = Some(target)
  }
  @fs.rename(legacy, current, replace=false) catch {
    error => {
      // Put the set-aside directory back so the state is as we found it.
      if aside is Some(target) {
        @fs.rename(target, current, replace=false) catch {
          _ => ()
        }
      }
      return Failed("\{error}")
    }
  }
  if link_legacy && !(@async.platform is Windows) {
    @fs.symlink(target=current, legacy) catch {
      _ => ()
    }
  }
  match aside {
    Some(target) => MovedAside(target)
    None => Moved
  }
}

///|
/// The name of the workspace a first start attaches by default
/// (`<Documents>/Earthshine`).
const DefaultWorkspaceName : String = "Earthshine"

///|
/// Whether the per-user directory `dir` holds only what a first start
/// creates: the workspace registry with at most the default workspace, its
/// lock, and skills that the skill library installed (each has a
/// `.mooncakes.json` sidecar, so it can be installed again). Sessions,
/// settings, credentials or any other entry make it worth keeping.
pub async fn is_fresh_user_dir(dir : String) -> Bool {
  let entries = @fs.readdir(dir, include_hidden=true) catch {
    _ => return false
  }
  for name in entries {
    match name {
      "workspaces.json.lock" => continue
      "workspaces.json" => {
        let text = @fs.read_text(dir + "/" + name) catch { _ => return false }
        guard is_fresh_registry(text) else { return false }
      }
      "skills" => if !has_only_library_skills(dir + "/skills") { return false }
      _ => return false
    }
  }
  true
}

///|
fn is_fresh_registry(text : String) -> Bool {
  let json = @json.parse(text) catch { _ => return false }
  guard json is Object(fields) else { return false }
  for key, value in fields {
    match (key, value) {
      ("initialized", True | False) => continue
      ("workspaces", Array(list)) => {
        guard list.length() <= 1 else { return false }
        for workspace in list {
          guard workspace is String(path) &&
            last_segment(path) == DefaultWorkspaceName else {
            return false
          }
        }
      }
      _ => return false
    }
  }
  true
}

///|
fn last_segment(path : String) -> String {
  let normal = path
    .trim_end(chars="/\\")
    .to_owned()
    .replace_all(old="\\", new="/")
  match normal.rev_find("/") {
    Some(index) => normal.unsafe_substring(start=index + 1, end=normal.length())
    None => normal
  }
}

///|
async fn has_only_library_skills(dir : String) -> Bool {
  let entries = @fs.readdir(dir, include_hidden=true) catch {
    _ => return false
  }
  for name in entries {
    // `.lock` and `.staging` are the library's own bookkeeping.
    if name.has_prefix(".") {
      continue
    }
    let sidecar = dir + "/" + name + "/.mooncakes.json"
    let managed = @fs.exists(sidecar) catch { _ => false }
    guard managed else { return false }
  }
  true
}

///|
/// The per-user directory name this process uses. It is the current name
/// unless `prepare_user_dir` could not move the legacy directory.
let active_user_dir_name : Ref[String] = { val: UserDirName, }

///|
/// The name of the per-user directory under the home directory:
/// `UserDirName`, or `LegacyUserDirName` when this process failed to migrate
/// the legacy directory at startup.
pub fn user_dir_name() -> String {
  active_user_dir_name.val
}

///|
/// The per-user directory under `home`: `home/.earthshine`, or
/// `home/.openseek` when this process failed to migrate the legacy directory
/// at startup. Every place that derives the per-user directory goes through
/// this function.
pub fn user_dir(home : String) -> String {
  let base = if home.has_suffix("/") || home.has_suffix("\\") {
    home
  } else {
    home + "/"
  }
  base + active_user_dir_name.val
}

///|
/// Move `home/.openseek` to `home/.earthshine` on the first start of a release
/// that uses the new name. Each entry point calls this once at startup,
/// before anything can create `home/.earthshine`. A `home/.earthshine` that
/// only holds what a first start creates is set aside (`MovedAside`); one
/// with data is kept and the legacy directory left alone (`Conflict`). When
/// the rename fails the process keeps using the legacy directory. The caller
/// reports `MovedAside`, `Conflict` and `Failed`.
pub async fn prepare_user_dir(home : String) -> DirMigration {
  active_user_dir_name.val = UserDirName
  let base = if home.has_suffix("/") || home.has_suffix("\\") {
    home
  } else {
    home + "/"
  }
  let outcome = migrate_dir(
    base + LegacyUserDirName,
    base + UserDirName,
    link_legacy=true,
    disposable=is_fresh_user_dir,
  )
  match outcome {
    Failed(_) => active_user_dir_name.val = LegacyUserDirName
    MovedAside(aside) =>
      carry_over_workspaces(aside, base + UserDirName) catch {
        _ => ()
      }
    _ => ()
  }
  outcome
}

///|
/// After a set-aside, add to the registry in `current` each workspace that
/// the set-aside registry in `aside` lists and that already holds sessions.
/// The first start attaches the default workspace and the user can talk in
/// it before the migration runs; without this the conversation stays on disk
/// but disappears from the sidebar. A workspace without sessions is left out,
/// so a set-aside never adds an empty default workspace.
async fn carry_over_workspaces(aside : String, current : String) -> Unit {
  let registry = current + "/workspaces.json"
  let set_aside = @json.parse(@fs.read_text(aside + "/workspaces.json"))
  guard set_aside is Object({ "workspaces": Array(candidates), .. }) else {
    return
  }
  let used = []
  for candidate in candidates {
    guard candidate is String(path) else { continue }
    if has_sessions(path) {
      used.push(path)
    }
  }
  guard !used.is_empty() else { return }
  let text = @fs.read_text(registry) catch { _ => "{}" }
  guard @json.parse(text) is Object(fields) else { return }
  let listed = match fields.get("workspaces") {
    Some(Array(list)) => list
    _ => []
  }
  for path in used {
    if !listed.contains(Json::string(path)) {
      listed.push(Json::string(path))
    }
  }
  fields["workspaces"] = Json::array(listed)
  @fs.write_text(registry, Json::object(fields).stringify(indent=2))
}

///|
/// Whether `workspace` has at least one session in its project directory.
async fn has_sessions(workspace : String) -> Bool {
  let base = if workspace.has_suffix("/") || workspace.has_suffix("\\") {
    workspace
  } else {
    workspace + "/"
  }
  let entries = @fs.readdir(base + ProjectDirName + "/sessions") catch {
    _ => return false
  }
  entries.iter().any(name => !name.has_prefix("."))
}

///|
/// Move a workspace's `.openseek` directory to `.earthshine` when the
/// workspace has no `.earthshine` yet. Hosts call this before they use a
/// workspace's store. No link is left behind: a link would show up in
/// `git status` where the old `.openseek/` exclude matches directories only.
/// A failure leaves the legacy directory in place and the workspace starts a
/// fresh `.earthshine`; the caller reports the message.
pub async fn prepare_project_dir(workspace : String) -> DirMigration {
  let base = if workspace.has_suffix("/") || workspace.has_suffix("\\") {
    workspace
  } else {
    workspace + "/"
  }
  migrate_dir(base + LegacyProjectDirName, base + ProjectDirName)
}

///|
/// The user's home directory: `USERPROFILE` on Windows when it is set,
/// otherwise `HOME`. Blank values count as unset.
pub fn home_dir() -> String? {
  let nonblank = (name : String) => {
    match @sys.get_env_var(name) {
      Some(value) if !value.is_blank() => Some(value)
      _ => None
    }
  }
  if @async.platform is Windows && nonblank("USERPROFILE") is Some(profile) {
    return Some(profile)
  }
  nonblank("HOME")
}

///|
/// Startup for every Earthshine entry point: read legacy `OPENSEEK_*`
/// variables under their new names, then move `~/.openseek` to
/// `~/.earthshine`. A failed move is reported on stderr and the process keeps
/// using `~/.openseek`.
pub async fn start() -> Unit {
  adopt_legacy_env()
  guard home_dir() is Some(home) else { return }
  let warning = match prepare_user_dir(home) {
    Unneeded | Moved => return
    MovedAside(aside) =>
      "note: \{home}/\{UserDirName} only held first-start defaults; moved it to \{aside} and moved \{home}/\{LegacyUserDirName} into its place\n"
    Conflict(message) => "warning: \{message}\n"
    Failed(message) =>
      "warning: could not move \{home}/\{LegacyUserDirName} to \{home}/\{UserDirName}; still using \{LegacyUserDirName}: \{message}\n"
  }
  @stdio.stderr.text.write(warning) catch {
    _ => ()
  }
}
