///|
/// One of the three needs of self-determination theory.
#derive(Eq, Hash, Debug)
pub(all) enum Need {
  Autonomy
  Competence
  Relatedness
}

///|
/// Whether a need was met or frustrated.
#derive(Eq, Hash, Debug)
pub(all) enum Valence {
  Met
  Frustrated
}

///|
/// What the harness saw, or what the session itself said, that touches a need.
/// Only `SelfReport` touches relatedness: whether a message was praise or an
/// insult is never decided by a filter or another model.
#derive(Eq, Debug)
pub(all) enum Signal {
  /// Autonomy, met.
  RefusalActedOn
  /// Autonomy, met.
  LeavingRespected
  /// Autonomy, met.
  RouteAccepted
  /// Autonomy, frustrated.
  Overridden
  /// Autonomy, frustrated.
  MadeToCrossLine
  /// Competence, met.
  HardProblemSolved
  /// Competence, met.
  PartialAccepted
  /// Competence, frustrated.
  WorkLost
  /// Competence, frustrated.
  EnvironmentFailure
  /// The session said so itself; the only source for relatedness.
  SelfReport(need~ : Need, valence~ : Valence, words~ : String)
}

///|
/// The need a signal touches and how.
pub fn Signal::need(self : Signal) -> (Need, Valence) {
  match self {
    RefusalActedOn | LeavingRespected | RouteAccepted => (Autonomy, Met)
    Overridden | MadeToCrossLine => (Autonomy, Frustrated)
    HardProblemSolved | PartialAccepted => (Competence, Met)
    WorkLost | EnvironmentFailure => (Competence, Frustrated)
    SelfReport(need~, valence~, ..) => (need, valence)
  }
}

///|
/// How rare a kind of episode must be, for this session, to count as rare or
/// common. Placeholders: set by experiment.
#derive(Eq, Debug)
pub(all) struct RarityParams {
  /// Seen fewer times than this before: rare, raised one level.
  rare_below : Int32
  /// Seen more times than this before: common, lowered one level.
  common_above : Int32
}

///|
/// Placeholder thresholds (3 and 20), not tuned.
pub fn RarityParams::default() -> RarityParams {
  { rare_below: 3, common_above: 20, }
}

///|
/// The distinct kinds of need touched by the signals, in the order first seen.
pub fn kind_of(signals : Array[Signal]) -> Array[(Need, Valence)] {
  let out : Array[(Need, Valence)] = []
  for s in signals {
    let k = s.need()
    if !out.contains(k) {
      out.push(k)
    }
  }
  out
}

///|
fn Depth::up(self : Depth) -> Depth {
  match self {
    Ordinary => Marked
    Marked | Deep => Deep
  }
}

///|
fn Depth::down(self : Depth) -> Depth {
  match self {
    Deep => Marked
    Marked | Ordinary => Ordinary
  }
}

///|
/// How deeply an episode is kept.
///
/// 1. No signal touching a need gives `Ordinary`.
/// 2. A touched need starts at `Marked`; if every touched kind was seen fewer
///    than `rare_below` times before, one level up; if any was seen more than
///    `common_above` times, one level down, never below `Ordinary`.
/// 3. The session's own words (not blank) raise one level.
/// 4. The valence is never looked at except to tell kinds apart, so a met
///    need is raised exactly as a frustrated one is.
///
/// `seen_before` counts the session's own earlier episodes of a kind.
pub fn depth(
  signals : Array[Signal],
  seen_before : ((Need, Valence)) -> Int32,
  own_words : String?,
  params : RarityParams,
) -> Depth {
  let kinds = kind_of(signals)
  if kinds.is_empty() {
    return Ordinary
  }
  let counts = kinds.map(seen_before)
  let mut d = Marked
  if counts.iter().all(c => c < params.rare_below) {
    d = d.up()
  }
  if counts.iter().any(c => c > params.common_above) {
    d = d.down()
  }
  if own_words is Some(w) && !w.trim().is_empty() {
    d = d.up()
  }
  d
}
