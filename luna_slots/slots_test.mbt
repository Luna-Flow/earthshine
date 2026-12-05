///|
fn settings(
  root : String,
  start~ : Int32,
  ceiling~ : Int32,
  increase_after~ : Int32 = 8,
) -> @luna_slots.SlotSettings {
  {
    root,
    params: { start, ceiling, increase_after, },
    factor: 1.0,
    poll_ms: 10,
  }
}

///|
const Url : String = "http://127.0.0.1:9/chat/completions"

///|
test "endpoint_key names the server, not the path" {
  assert_eq(
    @luna_slots.endpoint_key("https://api.deepseek.com/chat/completions"),
    "api.deepseek.com-443",
  )
  assert_eq(
    @luna_slots.endpoint_key("http://127.0.0.1:8080/v1/chat"),
    "127.0.0.1-8080",
  )
  assert_eq(
    @luna_slots.endpoint_key("http://user:secret@proxy.local/x"),
    "proxy.local-80",
  )
}

///|
async test "two holders fill a limit of two; a third waits without failing and gets the first slot freed" {
  let root = @fs.tmpdir(prefix="earthshine-slots-")
  defer @fs.remove(root, recursive=true)
  let endpoint = @luna_slots.Endpoint::open(
    settings(root, start=2, ceiling=4, increase_after=2),
    Url,
  )
  let a = endpoint.acquire("a")
  let b = endpoint.acquire("b")
  assert_eq(endpoint.status().slots_in_use, 2)
  let told : Array[@luna_slots.Waited] = []
  @async.with_task_group(group => {
    let third = group.spawn(() => {
      endpoint.acquire("c", on_wait=w => told.push(w))
    })
    @async.sleep(100)
    assert_eq(told.length(), 1)
    assert_eq((told[0].limit, told[0].in_use, told[0].ahead), (2, 2, 0))
    assert_eq(endpoint.status().slots_waiting, 1)
    a.release(Some(Ok))
    let c = third.wait()
    assert_eq(endpoint.status().slots_waiting, 0)
    // Two successes in a row grow the limit by one.
    b.release(Some(Ok))
    assert_eq(endpoint.status().limit, 3)
    c.release(Some(Ok))
    // A second release of the same slot changes nothing.
    c.release(Some(Ok))
  })
  let status = endpoint.status()
  assert_eq(status.slots_in_use, 0)
  assert_eq((status.balance.acquired, status.balance.released), (3, 3))
  assert_eq(status.remainder(), (0, 0))
}

///|
async test "429s from requests that were in flight together halve the limit once" {
  let root = @fs.tmpdir(prefix="earthshine-slots-")
  defer @fs.remove(root, recursive=true)
  let endpoint = @luna_slots.Endpoint::open(
    settings(root, start=4, ceiling=4),
    Url,
  )
  let held = [
    endpoint.acquire("a"),
    endpoint.acquire("b"),
    endpoint.acquire("c"),
    endpoint.acquire("d"),
  ]
  for slot in held {
    slot.release(Some(TooMany))
  }
  assert_eq(endpoint.status().limit, 2)
  // A request that starts after the decrease can lower it again.
  let late = endpoint.acquire("e")
  late.release(Some(TooMany))
  assert_eq(endpoint.status().limit, 1)
  // Another endpoint object over the same directory shares the state.
  let other = @luna_slots.Endpoint::open(
    settings(root, start=4, ceiling=4),
    Url,
  )
  assert_eq(other.status().limit, 1)
  assert_eq(other.status().remainder(), (0, 0))
}

///|
async test "room that returns goes to higher priority first, then in the order they came" {
  let root = @fs.tmpdir(prefix="earthshine-slots-")
  defer @fs.remove(root, recursive=true)
  let endpoint = @luna_slots.Endpoint::open(
    settings(root, start=1, ceiling=1),
    Url,
  )
  let first = endpoint.acquire("first")
  let order : Array[String] = []
  @async.with_task_group(group => {
    let waiter = (name : String, rank : Int32) => {
      group.spawn_bg(() => {
        let slot = endpoint.acquire(name, priority={ rank, })
        order.push(name)
        @async.sleep(20)
        slot.release(Some(Ok))
      })
    }
    waiter("early", 1000)
    @async.sleep(50)
    waiter("late", 1000)
    @async.sleep(50)
    waiter("urgent", 0)
    @async.sleep(50)
    assert_eq(endpoint.status().slots_waiting, 3)
    first.release(Some(Ok))
  })
  assert_eq(order, ["urgent", "early", "late"])
  assert_eq(endpoint.status().remainder(), (0, 0))
}

///|
async test "a waiter that is cancelled leaves the line" {
  let root = @fs.tmpdir(prefix="earthshine-slots-")
  defer @fs.remove(root, recursive=true)
  let endpoint = @luna_slots.Endpoint::open(
    settings(root, start=1, ceiling=1),
    Url,
  )
  let first = endpoint.acquire("first")
  @async.with_task_group(group => {
    let waiting = group.spawn(() => endpoint.acquire("gone"))
    @async.sleep(50)
    assert_eq(endpoint.status().slots_waiting, 1)
    waiting.cancel()
  })
  assert_eq(endpoint.status().slots_waiting, 0)
  first.release(None)
  // Nobody is left waiting ahead of a new request.
  let next = endpoint.acquire("next")
  next.release(None)
  assert_eq(endpoint.status().remainder(), (0, 0))
}

///|
async test "admission queues sessions beyond limit times factor and admits them as places return" {
  let root = @fs.tmpdir(prefix="earthshine-slots-")
  defer @fs.remove(root, recursive=true)
  let endpoint = @luna_slots.Endpoint::open(
    settings(root, start=2, ceiling=4),
    Url,
  )
  let a = endpoint.admit("a")
  let b = endpoint.admit("b")
  let queued : Array[@luna_slots.Waited] = []
  @async.with_task_group(group => {
    let c = group.spawn(() => endpoint.admit("c", on_queued=w => queued.push(w)))
    @async.sleep(100)
    assert_eq(queued.length(), 1)
    assert_true(
      queued[0].constraint.contains("fill the endpoint's current limit of 2"),
      msg=queued[0].constraint,
    )
    assert_eq(endpoint.status().places_waiting, 1)
    a.leave()
    let c = c.wait()
    assert_eq(endpoint.status().places_in_use, 2)
    b.leave()
    c.leave()
  })
  let status = endpoint.status()
  assert_eq((status.balance.admitted, status.balance.left), (3, 3))
  assert_eq(status.remainder(), (0, 0))
}

///|
/// A Perl one-liner that takes `slot-0` of `dir` the way an engine does
/// (an exclusive `flock`, a holder note and a ledger line), says `held`, and
/// once `go` exists dies by SIGKILL without giving anything back.
let crashing_holder : String =
  #|use Fcntl qw(:flock);
  #|my ($dir) = @ARGV;
  #|open(my $slot, '>>', "$dir/slot-0") or die;
  #|flock($slot, LOCK_EX) or die;
  #|open(my $note, '>', "$dir/slot-0.holder") or die; print $note "perl"; close($note);
  #|open(my $ledger, '>>', "$dir/ledger.jsonl") or die;
  #|print $ledger "{\"event\":\"acquired\",\"holder\":\"perl\",\"index\":0,\"ms\":0}\n"; close($ledger);
  #|$| = 1; print "held\n";
  #|select(undef, undef, undef, 0.01) until -e "$dir/go";
  #|kill 'KILL', $$;

///|
async test "a slot held by another process counts, and comes back when that process crashes" {
  let root = @fs.tmpdir(prefix="earthshine-slots-")
  defer @fs.remove(root, recursive=true)
  let endpoint = @luna_slots.Endpoint::open(
    settings(root, start=1, ceiling=2),
    Url,
  )
  let dir = "\{root}/\{endpoint.key}"
  @async.with_task_group(group => {
    let holder = @process.spawn(
      group,
      "perl",
      ["-e", crashing_holder, dir],
      stdout=Collect,
      accepted_exit_code=_ => true,
    )
    guard holder.stdout.read_until(b"\n") is Some(line) && line == b"held" else {
      fail("the holder did not take its slot")
    }
    // The other process's lock counts against the limit of one.
    let status = endpoint.status()
    assert_eq((status.limit, status.slots_in_use), (1, 1))
    let told : Array[@luna_slots.Waited] = []
    let mine = group.spawn(() => {
      endpoint.acquire("mine", on_wait=w => told.push(w))
    })
    @async.sleep(100)
    assert_eq(told.length(), 1)
    // Its crash releases the lock; the next look reclaims the slot.
    @fs.write_text(dir + "/go", "")
    ignore(holder.wait())
    let mine = mine.wait()
    assert_eq(endpoint.status().balance.reclaimed, 1)
    mine.release(Some(Ok))
  })
  let status = endpoint.status()
  assert_eq(status.slots_in_use, 0)
  assert_eq(
    (status.balance.acquired, status.balance.released, status.balance.reclaimed),
    (2, 1, 1),
  )
  assert_eq(status.remainder(), (0, 0))
}
