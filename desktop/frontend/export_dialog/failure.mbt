///|
#derive(Eq)
pub(all) enum Failure {
  Bridge(@interop.BridgeProblem)
  Diagnostic(String)
}

///|
fn Failure::text(self : Failure, locale : @i18n.Locale) -> String {
  match self {
    Bridge(problem) => problem.text(locale)
    Diagnostic(detail) => detail
  }
}
