///|
/// Parse the whole `earthshine` command tree and dispatch on the chosen subcommand.
/// The command tree requires a subcommand, so the parser rejects a bare
/// `earthshine` (headless automation has no default action). argparse reads the
/// process arguments itself (dropping the program name); only the environment
/// has to be handed over, because `parse` defaults it to an empty map and the
/// `[env: EARTHSHINE_*]` fallbacks would otherwise silently never fire.
pub async fn dispatch() -> Unit {
  let matches = @argparse.parse(
    @options.root_command(),
    env=@env.get_env_vars(),
  )
  // argparse rejects unknown and missing subcommands during parse, so the
  // absent case is unreachable.
  guard matches.subcommand is Some((name, m)) else {
    fail("missing subcommand (argparse should have rejected this)")
  }
  // Only the agent-running commands spawn children, and only they read the
  // setting at all: a malformed value must not break `sessions list`, for the
  // same reason `--api-key` is not argparse-`required`.
  if name is ("run" | "serve") {
    @options.export_retry_overrides(m)
    install_model_slots()
  }
  match name {
    "setup" => @installation.setup()
    "run" => @run.run_task_command(m)
    "serve" => @serve.run_serve_command(m)
    "mcp" => @commands.run_mcp_command(m)
    "sessions" => @commands.run_sessions_command(m)
    "slots" => @commands.run_slots_command(m)
    name => fail("unhandled subcommand: \{name}")
  }
}

///|
/// Route every model request of this engine through the endpoint's slots,
/// which every engine process on the machine shares (`@luna_slots`), unless
/// they are switched off. The process's name among the holders is its start
/// time and a random salt.
async fn install_model_slots() -> Unit {
  guard @luna_slots.SlotSettings::from_env() is Some(settings) else { return }
  let process = "\{@env.now()}-\{@setup.random_salt()}"
  @client.install_request_slots(
    Some(@luna_slots.request_slots(settings, process~)),
  )
}
