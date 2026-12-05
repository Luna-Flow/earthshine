///|
test "legacy variables map to their Earthshine names" {
  assert_eq(
    @product.current_env_name("OPENSEEK_MODEL"),
    Some("EARTHSHINE_MODEL"),
  )
  assert_eq(
    @product.current_env_name("SEEKMOON_STATE_DIR"),
    Some("EARTHSHINE_STATE_DIR"),
  )
  assert_eq(@product.current_env_name("EARTHSHINE_MODEL"), None)
  assert_eq(@product.current_env_name("OPENSEEK_"), None)
  assert_eq(@product.current_env_name("HOME"), None)
}

///|
test "a legacy variable is a fallback only when the new name is unset" {
  let vars : Map[String, String] = {
    "OPENSEEK_MODEL": "legacy-model",
    "OPENSEEK_MAX_STEPS": "4",
    "EARTHSHINE_MAX_STEPS": "9",
    "SEEKMOON_STATE_DIR": "/state",
    "SEEKMOON_MODEL": "other",
    "PATH": "/bin",
  }
  let fallbacks = @product.legacy_env_fallbacks(vars)
  fallbacks.sort()
  assert_eq(fallbacks, [
    ("EARTHSHINE_MODEL", "legacy-model"),
    ("EARTHSHINE_STATE_DIR", "/state"),
  ])
}

///|
test "adopting legacy variables sets new names and clears old ones" {
  @sys.set_env_var("OPENSEEK_PRODUCT_TEST_ONLY", "old")
  @sys.set_env_var("OPENSEEK_PRODUCT_TEST_KEPT", "old")
  @sys.set_env_var("EARTHSHINE_PRODUCT_TEST_KEPT", "new")
  defer {
    @sys.unset_env_var("EARTHSHINE_PRODUCT_TEST_ONLY")
    @sys.unset_env_var("EARTHSHINE_PRODUCT_TEST_KEPT")
  }
  @product.adopt_legacy_env()
  assert_eq(@sys.get_env_var("EARTHSHINE_PRODUCT_TEST_ONLY"), Some("old"))
  assert_eq(@sys.get_env_var("EARTHSHINE_PRODUCT_TEST_KEPT"), Some("new"))
  assert_eq(@sys.get_env_var("OPENSEEK_PRODUCT_TEST_ONLY"), None)
  assert_eq(@sys.get_env_var("OPENSEEK_PRODUCT_TEST_KEPT"), None)
}

///|
async test "the user directory moves from .openseek to .earthshine" {
  let home = @fs.tmpdir(prefix="earthshine-product-move-")
  defer @fs.remove(home, recursive=true)
  @fs.mkdir(home + "/.openseek/skills", recursive=true)
  @fs.write_text(home + "/.openseek/settings.json", "{}")
  assert_eq(@product.prepare_user_dir(home), Moved)
  // The old path stays usable through a link to the new directory.
  assert_true(@fs.kind(home + "/.openseek", follow_symlink=false) is SymLink)
  assert_eq(@fs.read_text(home + "/.openseek/settings.json"), "{}")
  assert_true(@fs.exists(home + "/.earthshine/skills"))
  assert_eq(@fs.read_text(home + "/.earthshine/settings.json"), "{}")
  assert_eq(@product.user_dir(home), home + "/.earthshine")
  // A second start finds the new directory and leaves it alone.
  assert_eq(@product.prepare_user_dir(home), Unneeded)
}

///|
/// Lay out what a first start of the desktop creates in `dir`: the default
/// workspace registry, its lock, and library-installed skills.
async fn write_fresh_user_dir(dir : String, workspace : String) -> Unit {
  @fs.mkdir(dir + "/skills/.staging", recursive=true)
  @fs.mkdir(dir + "/skills/.lock", recursive=true)
  @fs.mkdir(dir + "/skills/moonbitlang-typst", recursive=true)
  @fs.write_text(
    dir + "/skills/moonbitlang-typst/.mooncakes.json",
    "{\"module\":\"moonbitlang/typst\"}",
  )
  @fs.write_text(dir + "/skills/moonbitlang-typst/SKILL.md", "typst")
  @fs.write_text(
    dir + "/workspaces.json",
    ({ "workspaces": [workspace], "initialized": true } : Json).stringify(),
  )
  @fs.write_text(dir + "/workspaces.json.lock", "")
}

///|
async test "an existing .earthshine with data wins and .openseek stays untouched" {
  let home = @fs.tmpdir(prefix="earthshine-product-both-")
  defer @fs.remove(home, recursive=true)
  @fs.mkdir(home + "/.openseek", recursive=true)
  @fs.write_text(home + "/.openseek/auth.json", "old")
  write_fresh_user_dir(home + "/.earthshine", home + "/Documents/Earthshine")
  @fs.mkdir(home + "/.earthshine/sessions/s1", recursive=true)
  let outcome = @product.prepare_user_dir(home)
  guard outcome is Conflict(message) else {
    fail("expected a conflict, got \{@debug.render(Repr(outcome))}")
  }
  assert_true(message.contains(home + "/.openseek"))
  assert_true(@fs.kind(home + "/.openseek", follow_symlink=false) is Directory)
  assert_eq(@fs.read_text(home + "/.openseek/auth.json"), "old")
  assert_true(@fs.exists(home + "/.earthshine/sessions/s1"))
  assert_eq(@product.user_dir(home), home + "/.earthshine")
}

///|
async test "a .earthshine holding only first-start defaults is set aside for .openseek" {
  let home = @fs.tmpdir(prefix="earthshine-product-fresh-aside-")
  defer @fs.remove(home, recursive=true)
  @fs.mkdir(home + "/.openseek/oauth", recursive=true)
  @fs.write_text(
    home + "/.openseek/workspaces.json",
    ({ "workspaces": ["/a", "/b"], "initialized": true } : Json).stringify(),
  )
  write_fresh_user_dir(home + "/.earthshine", home + "/Documents/Earthshine")
  let outcome = @product.prepare_user_dir(home)
  guard outcome is MovedAside(aside) else {
    fail(
      "expected the fresh directory to be set aside, got \{@debug.render(Repr(outcome))}",
    )
  }
  assert_true(aside.has_prefix(home + "/.earthshine.fresh-"))
  assert_true(@fs.exists(aside + "/workspaces.json"))
  assert_true(@fs.exists(aside + "/skills/moonbitlang-typst/SKILL.md"))
  // The user's data is now under the new name, reachable from the old one.
  assert_true(@fs.exists(home + "/.earthshine/oauth"))
  assert_true(
    @fs.read_text(home + "/.earthshine/workspaces.json").contains("/b"),
  )
  // The default workspace held no sessions, so it is not carried over.
  assert_false(
    @fs.read_text(home + "/.earthshine/workspaces.json").contains("Earthshine"),
  )
  assert_true(@fs.kind(home + "/.openseek", follow_symlink=false) is SymLink)
  assert_eq(@product.user_dir(home), home + "/.earthshine")
  // The link left behind is not migrated again.
  assert_eq(@product.prepare_user_dir(home), Unneeded)
}

///|
async test "only first-start contents count as a fresh user directory" {
  let root = @fs.tmpdir(prefix="earthshine-product-fresh-check-")
  defer @fs.remove(root, recursive=true)
  let fresh = root + "/fresh"
  write_fresh_user_dir(fresh, "C:\\Users\\u\\Documents\\Earthshine\\")
  assert_true(@product.is_fresh_user_dir(fresh))
  let empty = root + "/empty"
  @fs.mkdir(empty)
  assert_true(@product.is_fresh_user_dir(empty))
  assert_false(@product.is_fresh_user_dir(root + "/missing"))
  // A second workspace was attached by the user.
  let attached = root + "/attached"
  write_fresh_user_dir(attached, "/home/u/Documents/Earthshine")
  @fs.write_text(
    attached + "/workspaces.json",
    (
      {
        "workspaces": ["/home/u/Documents/Earthshine", "/src/app"],
        "initialized": true,
      } : Json).stringify(),
  )
  assert_false(@product.is_fresh_user_dir(attached))
  // A workspace other than the default one.
  let other = root + "/other"
  write_fresh_user_dir(other, "/src/app")
  assert_false(@product.is_fresh_user_dir(other))
  // A skill the user put there by hand has no library sidecar.
  let manual = root + "/manual"
  write_fresh_user_dir(manual, "/home/u/Documents/Earthshine")
  @fs.mkdir(manual + "/skills/mine", recursive=true)
  assert_false(@product.is_fresh_user_dir(manual))
  // Any other entry, such as settings or credentials.
  let configured = root + "/configured"
  write_fresh_user_dir(configured, "/home/u/Documents/Earthshine")
  @fs.write_text(configured + "/engine-settings.json", "{}")
  assert_false(@product.is_fresh_user_dir(configured))
  // An unreadable registry is not assumed to be a default one.
  let broken = root + "/broken"
  write_fresh_user_dir(broken, "/home/u/Documents/Earthshine")
  @fs.write_text(broken + "/workspaces.json", "{")
  assert_false(@product.is_fresh_user_dir(broken))
}

///|
async test "a project .earthshine that already exists is a conflict" {
  let workspace = @fs.tmpdir(prefix="earthshine-product-project-both-")
  defer @fs.remove(workspace, recursive=true)
  @fs.mkdir(workspace + "/.openseek/sessions/a", recursive=true)
  @fs.mkdir(workspace + "/.earthshine/sessions/b", recursive=true)
  assert_true(@product.prepare_project_dir(workspace) is Conflict(_))
  assert_true(@fs.exists(workspace + "/.openseek/sessions/a"))
  assert_true(@fs.exists(workspace + "/.earthshine/sessions/b"))
}

///|
async test "a fresh home has nothing to migrate" {
  let home = @fs.tmpdir(prefix="earthshine-product-fresh-")
  defer @fs.remove(home, recursive=true)
  assert_eq(@product.prepare_user_dir(home), Unneeded)
  assert_false(@fs.exists(home + "/.earthshine"))
  assert_eq(@product.user_dir(home + "/"), home + "/.earthshine")
}

///|
async test "a failed rename keeps the legacy user directory in use" {
  let home = @fs.tmpdir(prefix="earthshine-product-failed-")
  defer @fs.remove(home, recursive=true)
  @fs.mkdir(home + "/.openseek", recursive=true)
  // A missing parent makes the rename fail without touching the source.
  let outcome = @product.migrate_dir(
    home + "/.openseek",
    home + "/missing/.earthshine",
  )
  assert_true(outcome is Failed(_))
  assert_true(@fs.exists(home + "/.openseek"))
}

///|
async test "a workspace .openseek moves to .earthshine" {
  let workspace = @fs.tmpdir(prefix="earthshine-product-project-")
  defer @fs.remove(workspace, recursive=true)
  @fs.mkdir(workspace + "/.openseek/sessions", recursive=true)
  assert_eq(@product.prepare_project_dir(workspace), Moved)
  assert_true(
    @fs.kind(workspace + "/.earthshine", follow_symlink=false) is Directory,
  )
  assert_false(@fs.exists(workspace + "/.openseek"))
  assert_true(@fs.exists(workspace + "/.earthshine/sessions"))
  assert_eq(@product.prepare_project_dir(workspace), Unneeded)
}

///|
test "child environments carry the legacy spelling of each current variable" {
  let env = {
    "EARTHSHINE_MODEL": "glm",
    "OPENSEEK_MODEL": "stale",
    "EARTHSHINE_": "bare prefix",
    "PATH": "/bin",
  }
  @product.add_legacy_env_names(env)
  assert_eq(env.get("OPENSEEK_MODEL"), Some("glm"))
  assert_eq(env.get("EARTHSHINE_MODEL"), Some("glm"))
  assert_eq(env.get("OPENSEEK_"), None)
  assert_eq(env.get("PATH"), Some("/bin"))
}

///|
async test "a set-aside keeps a workspace that already holds a conversation" {
  let home = @fs.tmpdir(prefix="earthshine-product-carry-over-")
  defer @fs.remove(home, recursive=true)
  let workspace = home + "/Documents/Earthshine"
  @fs.mkdir(home + "/.openseek", recursive=true)
  @fs.write_text(
    home + "/.openseek/workspaces.json",
    ({ "workspaces": ["/a"], "initialized": true } : Json).stringify(),
  )
  write_fresh_user_dir(home + "/.earthshine", workspace)
  // The user talked in the default workspace before the migration ran.
  @fs.mkdir(workspace + "/.earthshine/sessions/desktop-1", recursive=true)
  guard @product.prepare_user_dir(home) is MovedAside(_) else {
    fail("expected the fresh directory to be set aside")
  }
  let registry = @json.parse(
    @fs.read_text(home + "/.earthshine/workspaces.json"),
  )
  assert_eq(registry, {
    "workspaces": ["/a", Json::string(workspace)],
    "initialized": true,
  })
}
