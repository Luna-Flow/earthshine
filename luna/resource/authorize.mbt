///|
/// A command the vocabulary allows. An empty `subcommands` allows any
/// subcommand; otherwise the first argument after the program must be listed.
#derive(Eq, Debug)
pub(all) struct CommandSpec {
  program : String
  subcommands : Array[String]
  writes : Bool
  network : Bool
  class : JobClass?
  width : Int32?
  estimate : @vocab.Span
}

///|
/// The commands sessions may run without asking.
#derive(Eq, Debug)
pub(all) struct Vocabulary {
  commands : Array[CommandSpec]
}

///|
/// What a session's calls are confined to.
#derive(Eq, Debug)
pub(all) struct Scope {
  worktree : String
  network : Bool
  read_only : Bool
}

///|
/// The result of authorizing one call to `run`.
#derive(Eq, Debug)
pub(all) enum Authorization {
  Allowed(spec~ : CommandSpec)
  /// Never run silently: a person is asked.
  AskPerson(reason~ : AskReason)
  Refused(RunRefusal)
}

///|
/// Why a person is asked.
#derive(Eq, Debug)
pub(all) enum AskReason {
  /// The program, or its subcommand, is not in the vocabulary; `nearest` is
  /// the closest allowed one by edit distance, if any is allowed at all.
  OutsideVocabulary(program~ : String, nearest~ : String?)
  /// A writing command in a read-only scope.
  ReadOnlyScope(program~ : String)
  /// A writing command names a path outside the worktree.
  WritesOutsideScope(path~ : String)
  /// A network command, and the scope has no network.
  NeedsNetwork
  /// An exclusive run needs a person's approval.
  Exclusive
}

///|
/// The question put to the person.
pub fn AskReason::question(self : AskReason) -> String {
  match self {
    OutsideVocabulary(program~, nearest~) => {
      let tail = match nearest {
        Some(n) => "; the nearest allowed one is `\{n}`."
        None => "; no command is allowed at all."
      }
      "May I run `\{program}`? It is not in the allowed commands" + tail
    }
    ReadOnlyScope(program~) =>
      "May `\{program}` write? This session's scope is read-only."
    WritesOutsideScope(path~) =>
      "May I write to `\{path}`? It is outside this session's working tree."
    NeedsNetwork =>
      "May this command use the network? This session's scope has none."
    Exclusive =>
      "May this command run exclusively, with nothing else running on the machine?"
  }
}

///|
pub impl @vocab.Explain for AskReason with fn constraint(self) {
  match self {
    OutsideVocabulary(program~, ..) =>
      "`\{program}` is not in the vocabulary of commands sessions may run"
    ReadOnlyScope(program~) =>
      "`\{program}` writes and the session's scope is read-only"
    WritesOutsideScope(path~) =>
      "`\{path}` is outside the session's working tree"
    NeedsNetwork => "the command needs the network and the scope has none"
    Exclusive => "an exclusive run needs a person's approval"
  }
}

///|
pub impl @vocab.Explain for AskReason with fn next_step(self) {
  match self {
    OutsideVocabulary(nearest~, ..) =>
      match nearest {
        Some(n) =>
          "use `\{n}` if it does the job, or ask the person to allow this command"
        None => "ask the person to allow this command"
      }
    ReadOnlyScope(..) =>
      "use a read-only command, or ask the person to widen the scope"
    WritesOutsideScope(..) =>
      "write inside the working tree, or ask the person to approve this path"
    NeedsNetwork => "ask the person to grant network in this session's scope"
    Exclusive => "ask the person to approve an exclusive run"
  }
}

///|
/// Authorizes one call to `run`. The argument vector is never parsed as a
/// shell string.
///
/// 1. Only `SessionTool` may run (`Refused(NotASession)`); an empty vector is
///    `Refused(Empty)`.
/// 2. A program or subcommand outside the vocabulary is asked of a person with
///    the nearest allowed program named.
/// 3. A writing command in a read-only scope, or with an argument naming a path
///    outside the worktree (absolute, or containing a `..` segment), is asked.
///    The argument, the part after its first `=` and the part after a short
///    flag letter are all examined, so a path glued to a flag is seen. A
///    network command without network is asked too,
///    as is an exclusive class.
/// 4. Otherwise `Allowed`.
pub fn authorize(
  by : @vocab.Actor,
  argv : Array[String],
  scope : Scope,
  vocabulary : Vocabulary,
) -> Authorization {
  guard by is SessionTool(_) else { return Refused(NotASession(actor=by)) }
  guard argv.length() > 0 else { return Refused(Empty) }
  let program = argv[0]
  let sub : String? = if argv.length() > 1 { Some(argv[1]) } else { None }
  let mut found : CommandSpec? = None
  let mut known = false
  for spec in vocabulary.commands {
    if spec.program != program {
      continue
    }
    known = true
    match (spec.subcommands.length(), sub) {
      (0, _) => if found is None { found = Some(spec) }
      (_, Some(s)) =>
        if spec.subcommands.contains(s) &&
          (found is None || found.unwrap().subcommands.length() == 0) {
          found = Some(spec)
        }
      (_, None) => ()
    }
  }
  guard found is Some(spec) else {
    let shown = match (known, sub) {
      (true, Some(s)) => "\{program} \{s}"
      _ => program
    }
    return AskPerson(
      reason=OutsideVocabulary(
        program=shown,
        nearest=nearest(program, sub, known, vocabulary),
      ),
    )
  }
  if spec.writes {
    if scope.read_only {
      return AskPerson(reason=ReadOnlyScope(program~))
    }
    for arg in argv[1:] {
      for path in path_candidates(arg) {
        if escapes(path, scope.worktree) {
          return AskPerson(reason=WritesOutsideScope(path~))
        }
      }
    }
  }
  if spec.network && !scope.network {
    return AskPerson(reason=NeedsNetwork)
  }
  if spec.class is Some(Exclusive(..)) {
    return AskPerson(reason=Exclusive)
  }
  Allowed(spec~)
}

///|
/// The allowed command closest to what was asked. For a known program with a
/// subcommand that is not allowed, the closest allowed subcommand of it.
fn nearest(
  program : String,
  sub : String?,
  known : Bool,
  vocabulary : Vocabulary,
) -> String? {
  let candidates : Array[(String, String)] = [] // (shown, compared)
  match (known, sub) {
    (true, Some(_)) =>
      for spec in vocabulary.commands {
        if spec.program == program {
          for c in spec.subcommands {
            candidates.push(("\{program} \{c}", c))
          }
        }
      }
    _ =>
      for spec in vocabulary.commands {
        if !candidates.contains((spec.program, spec.program)) {
          candidates.push((spec.program, spec.program))
        }
      }
  }
  let target = match (known, sub) {
    (true, Some(s)) => s
    _ => program
  }
  let mut best : String? = None
  let mut best_d = 0
  for c in candidates {
    let d = edit_distance(target, c.1)
    if best is None || d < best_d {
      best = Some(c.0)
      best_d = d
    }
  }
  best
}

///|
fn edit_distance(a : String, b : String) -> Int32 {
  let x = a.to_array()
  let y = b.to_array()
  let mut prev = Array::makei(y.length() + 1, fn(j) { j })
  for i in 0..<x.length() {
    let cur = [i + 1]
    for j in 0..<y.length() {
      let cost = if x[i] == y[j] { 0 } else { 1 }
      let mut d = prev[j] + cost
      if prev[j + 1] + 1 < d {
        d = prev[j + 1] + 1
      }
      if cur[j] + 1 < d {
        d = cur[j] + 1
      }
      cur.push(d)
    }
    prev = cur
  }
  prev[y.length()]
}

///|
/// The strings of one argument that may be a path: the argument itself, the
/// part after its first `=` (`--target-directory=/etc`, `of=/etc/x`) and, for
/// a short flag, the part after the flag letter (`-o/etc/x`). Lexical and
/// conservative: a candidate that is no path is simply not outside.
fn path_candidates(arg : String) -> Array[String] {
  let out = [arg]
  let chars = arg.to_array()
  let mut eq = -1
  for i in 0..<chars.length() {
    if chars[i] == '=' {
      eq = i
      break
    }
  }
  if eq >= 0 {
    out.push(String::from_array(chars[eq + 1:]))
  }
  if chars.length() > 2 && chars[0] == '-' && chars[1] != '-' {
    // Which letter of a group takes a value is unknown here, so every
    // remainder after a letter is a candidate: `-xo/etc/x` yields `o/etc/x`
    // and `/etc/x`. Each is checked as written.
    // Candidates stop at the first non-letter: what follows it is a value,
    // already taken whole.
    for i in 2..<chars.length() {
      let c = chars[i - 1]
      if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) {
        break
      }
      out.push(String::from_array(chars[i:]))
    }
  }
  out
}

///|
/// Whether `arg` names a path outside `worktree`: an absolute path not under
/// it, or any path with a `..` segment (a lexical check, so it is
/// conservative: it asks rather than guess where `..` lands).
fn escapes(arg : String, worktree : String) -> Bool {
  for part in arg.split("/") {
    if part.to_owned() == ".." {
      return true
    }
  }
  if !arg.has_prefix("/") {
    return false
  }
  let root = if worktree.has_suffix("/") && worktree.length() > 1 {
    worktree[:worktree.length() - 1].to_owned()
  } else {
    worktree
  }
  !(arg == root || arg.has_prefix(root + "/") || root == "/")
}
