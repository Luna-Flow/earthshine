///|
/// Tool `job_stop`: cancel a running background job by its job_id.
pub fn definition(
  bg_runtime : @bgjobs.BgJobRuntime,
) -> @agent_tool.AgentToolDefinition {
  AgentToolDefinition(
    name="job_stop",
    description=(
      #|Stop a running background job by its job_id (returned when a command moves to
      #|the background after its foreground grace period). Cancels the process; a job
      #|that already finished is a no-op.
    ),
    schema=JsonSchema({
      "type": "object",
      "properties": { "job_id": { "type": "string" } },
      "required": ["job_id"],
    }),
    execute=Async(arguments => execute(bg_runtime, arguments)),
  )
}

///|
async fn execute(
  bg_runtime : @bgjobs.BgJobRuntime,
  arguments : Json,
) -> @agent_tool.ToolAction {
  guard arguments is { "job_id": String(job_id), .. } else {
    return @agent_tool.respond(
      "error: job_stop requires a string job_id",
      is_error=true,
    )
  }
  guard bg_runtime.snapshot(job_id) is Some(before) else {
    return @agent_tool.respond(
      "error: no background job with id \{job_id}",
      is_error=true,
    )
  }
  if before.status is Stopped {
    return @agent_tool.respond(
      "background job \{job_id} had already stopped; nothing to stop",
    )
  }
  ignore(bg_runtime.stop(job_id))
  // A stop ends a job as Stopped; Exited means it finished on its own first.
  match bg_runtime.snapshot(job_id) {
    Some({ status: Exited(code), .. }) =>
      @agent_tool.respond(
        "background job \{job_id} already finished (exit=\{code}); nothing to stop",
      )
    _ => @agent_tool.respond("stopped background job \{job_id}")
  }
}
