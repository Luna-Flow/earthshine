///|
#derive(Eq)
pub(all) enum RequestFailure {
  Bridge(@interop.BridgeProblem)
  Diagnostic(String)
}

///|
fn RequestFailure::text(self : RequestFailure, locale : @i18n.Locale) -> String {
  match self {
    Bridge(problem) => problem.text(locale)
    Diagnostic(detail) => detail
  }
}
