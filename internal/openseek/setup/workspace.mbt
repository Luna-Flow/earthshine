///|
/// Resolve the workspace and create a missing final directory when its parent exists.
/// An existing workspace whose store still has the legacy `.openseek` name
/// gets it renamed to `.earthshine` first, so every command reads one store.
pub async fn prepare_workspace_root(
  matches : @argparse.Matches,
  log_created~ : Bool = true,
) -> String {
  let dir_input = match matches {
    { values: { "dir": [dir, ..], .. }, .. } => dir
    _ => fail("missing parsed argument: dir")
  }
  let dir = trim_trailing_path_separators("\{dir_input.trim()}")
  match probe_dir(dir) {
    Exists(root) => {
      let warning = match @product.prepare_project_dir(root) {
        Failed(message) =>
          Some(
            "warning: could not move \{root}/\{@product.LegacyProjectDirName} to \{@product.ProjectDirName}: \{message}\n",
          )
        Conflict(message) => Some("warning: \{message}\n")
        Unneeded | Moved | MovedAside(_) => None
      }
      if warning is Some(text) {
        @stdio.stderr.text.write(text) catch {
          _ => ()
        }
      }
      root
    }
    Absent => {
      @fs.mkdir(dir)
      let root = @fs.realpath(dir)
      if log_created {
        @emit.emit(WorkspaceCreated(dir=root))
      }
      root
    }
  }
}

///|
/// How a `--dir` argument resolves: `Exists(root)` for a directory that is
/// already there (path resolved), or `Absent` for one that is not but whose
/// parent is an existing directory. Fails when the path is a file, when the
/// parent is missing, or when the parent is not a directory.
priv enum DirProbe {
  Exists(String)
  Absent
}

///|
/// Classify a `--dir` argument as a `DirProbe`, raising the shared
/// validation failures on the way.
async fn probe_dir(dir : String) -> DirProbe {
  if dir.is_empty() {
    fail("--dir must not be empty")
  }
  if @fs.exists(dir) {
    if @fs.kind(dir) != Directory {
      fail("--dir is not a directory: \{dir}")
    }
    return Exists(@fs.realpath(dir))
  }
  let parent = @path.Path(dir).dirname().to_string()
  let parent = if parent == "" { "." } else { parent }
  if !@fs.exists(parent) {
    fail("parent directory for --dir does not exist: \{parent}")
  }
  if @fs.kind(parent) != Directory {
    fail("parent path for --dir is not a directory: \{parent}")
  }
  Absent
}

///|
/// Remove trailing path separators while preserving filesystem roots.
fn trim_trailing_path_separators(path : String) -> String {
  let mut result = path[:]
  while !is_path_root(result) && result is [.. rest, '/' | '\\'] {
    result = rest
  }
  result.to_owned()
}

///|
fn is_path_root(path : StringView) -> Bool {
  path is ("/" | "\\" | "//" | "\\\\") || is_windows_drive_root(path)
}

///|
fn is_windows_drive_root(path : StringView) -> Bool {
  path.length() == 3 &&
  path[1] == ':' &&
  (path.has_suffix("/") || path.has_suffix("\\"))
}
