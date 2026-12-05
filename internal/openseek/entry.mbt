///|
/// Run either CLI entry point with the same diagnostics and exit status.
pub async fn run_cli() -> Unit {
  @product.start()
  dispatch() catch {
    error => {
      @stdio.stderr.text.write("error: \{@cli.failure_message("\{error}")}\n") catch {
        _ => ()
      }
      @env.exit(1)
    }
  }
}
