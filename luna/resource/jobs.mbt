///|
/// How a command is scheduled.
#derive(Eq, Debug)
pub(all) enum JobClass {
  /// A short command: starts at once, in its own process group, accounted.
  Immediate
  /// A build or test suite: starts while its width and memory fit what is
  /// measured free minus the person's reserve.
  Parallel(width~ : Int32)
  /// A run that needs a quiet machine; each run carries a person's approval.
  Exclusive(approved_by~ : @vocab.PersonId)
}

///|
/// A machine job asking to run.
#derive(Eq, Debug)
pub(all) struct JobRequest {
  id : @vocab.JobId
  session : @vocab.SessionId
  priority : @vocab.Priority
  class : JobClass
  mem_mb : Int32
  estimate : @vocab.Span
  arrived : @vocab.Instant
}

///|
/// The machine and the part of it the person keeps for themselves.
#derive(Eq, Debug)
pub(all) struct Machine {
  cores : Int32
  mem_mb : Int32
  reserve_cores : Int32
  reserve_mem_mb : Int32
}

///|
/// What was measured free just now, including load from outside the
/// scheduler.
#derive(Eq, Debug)
pub(all) struct Measured {
  free_cores : Double
  free_mem_mb : Int32
}

///|
/// Where a job is. `elapsed` is the time it has run, not counting time spent
/// paused: the clock of its estimate stops while it is paused.
#derive(Eq, Debug)
pub(all) enum JobState {
  Queued
  Running(started~ : @vocab.Instant, elapsed~ : @vocab.Span)
  Paused(elapsed~ : @vocab.Span)
}

///|
/// What the host must do to a process, decided by `Jobs::step`.
#derive(Eq, Debug)
pub(all) enum Action {
  /// Start the job; `jobs_flag` is the width to pass as `--jobs N`.
  Start(job~ : @vocab.JobId, jobs_flag~ : Int32?)
  /// SIGSTOP. Memory the job holds stays held.
  Pause(job~ : @vocab.JobId)
  /// SIGCONT.
  Resume(job~ : @vocab.JobId)
  /// The job ran past its estimate while its session is not suspended: tell the
  /// session. The job keeps running.
  CallBack(job~ : @vocab.JobId, ran~ : @vocab.Span, expected~ : @vocab.Span)
  /// The job ran past its estimate while its session is suspended: end it, keep its
  /// output, and record an environment matter in the suspension log. The job is
  /// forgotten; do not `finish` it afterwards.
  End(job~ : @vocab.JobId, ran~ : @vocab.Span, expected~ : @vocab.Span)
  /// A queued job asks for more than the machine now leaves usable (its cores
  /// or memory against the machine minus the reserve; `asked` and `usable`
  /// are the first figures that fail). It is removed from the queue, once.
  /// The host tells the session: it is an environment matter.
  Unfittable(job~ : @vocab.JobId, asked~ : Int32, usable~ : Int32)
}

///|
priv struct Entry {
  req : JobRequest
  seq : Int32
  mut state : JobState
  mut called_back : Bool
}

///|
/// The queue and the running set of machine jobs. It decides; the host acts.
pub struct Jobs {
  priv machine : Machine
  priv entries : Array[Entry]
  priv mut next_seq : Int32
}

///|
/// An empty scheduler for `machine`; `submit` checks widths against it.
pub fn Jobs::new(machine : Machine) -> Jobs {
  { machine, entries: [], next_seq: 0, }
}

///|
/// The state of a known job.
pub fn Jobs::state(self : Jobs, id : @vocab.JobId) -> JobState? {
  match self.find(id) {
    Some(e) => Some(e.state)
    None => None
  }
}

///|
fn Jobs::find(self : Jobs, id : @vocab.JobId) -> Entry? {
  for e in self.entries {
    if e.req.id == id {
      return Some(e)
    }
  }
  None
}

///|
fn width_of(class : JobClass) -> Int32 {
  match class {
    Parallel(width~) => if width < 1 { 1 } else { width }
    _ => 1
  }
}

///|
fn usable(total : Int32, reserve : Int32) -> Int32 {
  if total > reserve {
    total - reserve
  } else {
    0
  }
}

///|
/// Queues a job. Refused when it asks for more cores or memory than the
/// machine has left after the person's reserve (`TooWide`, naming the usable
/// figure) or its id is known (`DuplicateJob`). An exclusive
/// job without approval cannot be built: the variant needs `approved_by`.
///
/// `step` takes the machine again. If the reserve grows after submission, a
/// queued job that no longer fits is reported by `step` as
/// `Unfittable` and removed, rather than blocking the jobs behind it forever.
pub fn Jobs::submit(self : Jobs, req : JobRequest) -> Unit raise ResourceError {
  if self.find(req.id) is Some(_) {
    raise DuplicateJob(job=req.id)
  }
  let cores = usable(self.machine.cores, self.machine.reserve_cores)
  let mem = usable(self.machine.mem_mb, self.machine.reserve_mem_mb)
  let width = width_of(req.class)
  if req.class is Parallel(..) && width > cores {
    raise TooWide(job=req.id, resource="cores", asked=width, available=cores)
  }
  if req.mem_mb > mem {
    raise TooWide(
      job=req.id,
      resource="memory (MB)",
      asked=req.mem_mb,
      available=mem,
    )
  }
  self.entries.push({
    req,
    seq: self.next_seq,
    state: Queued,
    called_back: false,
  })
  self.next_seq += 1
}

///|
/// Records that a started job has finished and forgets it. `UnknownJob` when
/// the id is not known, `NotRunning` when it never started. `now` is part of
/// the contract for symmetry with `step`; finishing needs no arithmetic.
pub fn Jobs::finish(
  self : Jobs,
  id : @vocab.JobId,
  _now : @vocab.Instant,
) -> Unit raise ResourceError {
  match self.find(id) {
    None => raise UnknownJob(job=id)
    Some({ state: Queued, .. }) => raise NotRunning(job=id)
    Some(_) => self.entries.retain(fn(e) { e.req.id != id })
  }
}

///|
fn Entry::ran(self : Entry, now : @vocab.Instant) -> @vocab.Span {
  match self.state {
    Queued => { ms: 0L, }
    Running(started~, elapsed~) => { ms: elapsed.ms + started.until(now).ms, }
    Paused(elapsed~) => elapsed
  }
}

///|
fn Entry::order_before(a : Entry, b : Entry) -> Bool {
  if a.req.priority != b.req.priority {
    a.req.priority.before(b.req.priority)
  } else if a.req.arrived != b.req.arrived {
    a.req.arrived < b.req.arrived
  } else {
    a.seq < b.seq
  }
}

///|
/// One scheduling round. Returns what the host must do and records it as
/// done, so the next call starts from the new state.
///
/// 0. A queued job that exceeds `machine` minus its reserve yields one
///    `Unfittable` and leaves the queue.
/// 1. A running job past its estimate yields one `CallBack` (session not suspended,
///    at most once) or `End` (session suspended, also after a `CallBack`).
/// 2. While an exclusive job runs, nothing else starts.
/// 3. Otherwise queued and paused jobs are considered in priority then
///    arrival order. An exclusive job starts only when nothing is running or
///    paused and nothing ahead of it is left waiting; while it waits, no
///    queued job behind it starts (paused jobs still resume, so the machine
///    can drain). A parallel job starts when its width and memory fit
///    `measured` minus the reserve, counting what this round already
///    started; when it does not, running parallel jobs of strictly lower
///    priority are paused, lowest first, if that frees enough cores (memory
///    they hold stays held, so a memory shortfall pauses nothing). A job that
///    still does not fit holds back every job behind it, except immediate
///    ones.
/// 4. A paused job resumes when its width fits again.
pub fn Jobs::step(
  self : Jobs,
  machine : Machine,
  measured : Measured,
  suspended : (@vocab.SessionId) -> Bool,
  now : @vocab.Instant,
) -> Array[Action] {
  let actions : Array[Action] = []
  let ended : Array[@vocab.JobId] = []
  let max_cores = usable(machine.cores, machine.reserve_cores)
  let max_mem = usable(machine.mem_mb, machine.reserve_mem_mb)
  for e in self.entries {
    if !(e.state is Queued) {
      continue
    }
    let width = width_of(e.req.class)
    if e.req.class is Parallel(..) && width > max_cores {
      ended.push(e.req.id)
      actions.push(Unfittable(job=e.req.id, asked=width, usable=max_cores))
    } else if e.req.mem_mb > max_mem {
      ended.push(e.req.id)
      actions.push(Unfittable(job=e.req.id, asked=e.req.mem_mb, usable=max_mem))
    }
  }
  for e in self.entries {
    if e.state is Queued {
      continue
    }
    let ran = e.ran(now)
    if ran.ms > e.req.estimate.ms {
      let id = e.req.id
      if suspended(e.req.session) {
        ended.push(id)
        actions.push(End(job=id, ran~, expected=e.req.estimate))
      } else if !e.called_back {
        e.called_back = true
        actions.push(CallBack(job=id, ran~, expected=e.req.estimate))
      }
    }
  }
  if ended.length() > 0 {
    self.entries.retain(fn(e) { !ended.contains(e.req.id) })
  }
  let mut busy = 0
  for e in self.entries {
    if !(e.state is Queued) {
      busy += 1
      if e.req.class is Exclusive(..) {
        return actions
      }
    }
  }
  let mut cores = measured.free_cores - machine.reserve_cores.to_double()
  let mut mem = measured.free_mem_mb - machine.reserve_mem_mb
  let candidates = sorted(
    self.entries.filter(fn(e) { e.state is Queued || e.state is Paused(..) }),
    Entry::order_before,
  )
  let mut barrier = false
  let mut blocked = false
  let mut left_waiting = false
  for e in candidates {
    let id = e.req.id
    match e.req.class {
      Exclusive(..) =>
        if barrier || busy > 0 || left_waiting {
          barrier = true
        } else {
          e.state = Running(started=now, elapsed={ ms: 0L, })
          actions.push(Start(job=id, jobs_flag=None))
          return actions
        }
      Immediate =>
        if barrier {
          left_waiting = true
        } else {
          e.state = Running(started=now, elapsed={ ms: 0L, })
          busy += 1
          actions.push(Start(job=id, jobs_flag=None))
        }
      Parallel(..) => {
        let width = width_of(e.req.class)
        let need = width.to_double()
        let paused = e.state is Paused(..)
        // A paused job already holds its memory, so resuming it takes
        // nothing from a blocked job ahead of it and only needs cores; only
        // jobs that would claim new memory wait behind a blocked one.
        if !paused && (barrier || blocked) {
          left_waiting = true
          continue
        }
        let mem_ok = paused || e.req.mem_mb <= mem
        let mut fits = mem_ok && need <= cores
        if !fits && mem_ok {
          let freed = self.pause_for(e, need - cores, now, actions)
          if freed > 0.0 {
            cores += freed
            fits = true
          }
        }
        if !fits {
          blocked = true
          left_waiting = true
          continue
        }
        cores -= need
        busy += 1
        if paused {
          e.state = Running(started=now, elapsed=e.ran(now))
          actions.push(Resume(job=id))
        } else {
          mem -= e.req.mem_mb
          e.state = Running(started=now, elapsed={ ms: 0L, })
          actions.push(Start(job=id, jobs_flag=Some(width)))
        }
      }
    }
  }
  actions
}

///|
/// Pauses running parallel jobs of strictly lower priority than `waiting`,
/// lowest first, when together they free at least `shortfall` cores. Returns
/// the cores freed, 0.0 when nothing was paused.
fn Jobs::pause_for(
  self : Jobs,
  waiting : Entry,
  shortfall : Double,
  now : @vocab.Instant,
  actions : Array[Action],
) -> Double {
  let victims = sorted(
    self.entries.filter(fn(v) {
      v.state is Running(..) &&
      v.req.class is Parallel(..) &&
      waiting.req.priority.before(v.req.priority)
    }),
    fn(a, b) {
      if a.req.priority != b.req.priority {
        b.req.priority.before(a.req.priority)
      } else if a.req.arrived != b.req.arrived {
        a.req.arrived > b.req.arrived
      } else {
        a.seq > b.seq
      }
    },
  )
  let chosen : Array[Entry] = []
  let mut freed = 0.0
  for v in victims {
    if freed >= shortfall {
      break
    }
    chosen.push(v)
    freed += width_of(v.req.class).to_double()
  }
  if freed < shortfall {
    return 0.0
  }
  for v in chosen {
    v.state = Paused(elapsed=v.ran(now))
    actions.push(Pause(job=v.req.id))
  }
  freed
}
