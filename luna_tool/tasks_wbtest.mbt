///|
/// Task log lines written before the glossary rename still decode: a
/// contract's `step_budget`, a `"Delivered"` report and a `PassedOn` decision
/// read as `step_limit`, `Completed` and `Forwarded`. Free text that happens
/// to say "Delivered" is left alone.
test "task log lines written before the rename decode as the current names" {
  let task : @vocab.TaskId = { value: "t1", }
  let lines : Array[TaskLine] = [
    {
      event: Created(
        id=task,
        node=Work(title="Delivered"),
        contract=Some({
          task,
          asked_by: Person({ value: "p", }),
          rule: { done_when: "done", may_stop_early: None, step_limit: 40, },
          agreed: { ms: 1L, },
        }),
        at={ ms: 1L, },
      ),
      kind: None,
      words: None,
    },
    {
      event: Reported(task~, gen=1, report={
        outcome: Completed,
        summary: "Delivered",
        body: None,
        exact: [],
        estimated: [],
        done: ["it"],
        unfinished: [],
        steps: 3,
      }),
      kind: None,
      words: None,
    },
    {
      event: Decided(
        id={ value: "p1", },
        decision=Forwarded(by={ value: "s1", }, to={ value: "p", }, view=None),
      ),
      kind: None,
      words: None,
    },
  ]
  for line in lines {
    let old = ToJson::to_json(line)
      .stringify()
      .replace(old="\"step_limit\"", new="\"step_budget\"")
      .replace(old="\"outcome\":\"Completed\"", new="\"outcome\":\"Delivered\"")
      .replace(old="[\"Forwarded\"", new="[\"PassedOn\"")
    assert_true(
      old.contains("step_budget") ||
      old.contains("\"outcome\":\"Delivered\"") ||
      old.contains("PassedOn"),
    )
    let read : TaskLine = @json.from_json(upgrade_task_json(@json.parse(old)))
    assert_eq(read, line)
  }
}
