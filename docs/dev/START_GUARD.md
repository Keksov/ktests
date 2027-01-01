# The start guard: a test file whose shell never started

Card, 2027-01-01. The owner's task: a hung start of one test file must not cost the suite.

**The fault.** On Git-bash a fresh `/usr/bin/bash` now and then hangs before its first
command: state R, a whole core, for ever (kcl ledger FM-N54, about 3 of 5,300 starts; runs
52963141860 and 53048360023, `kcl/tjob`, 50 minutes lost each). In all the trees we have
(`hang.txt`) the hung process was the worker bash `xargs` had started, not the test's own.

**What is done.**

1. No `xargs`. The threaded mode forks its workers once, and each takes the next file by
   creating its claim (O_EXCL). One bash start per file is left instead of two, and a worker
   can no longer hang in the way above. (GNU `xargs` gives up the other files when a child of
   its is killed, so a guard beside it would not have been enough.)
2. The start that is left is guarded. Before the `exec` the worker's command substitution
   writes its pid into `slot.N`; the first command of the file's shell creates the mark of
   this start. One guard process per run looks at the slots twelve times within the limit
   (60 s). No mark in twelve looks in a row: the guard creates the mark itself, ends that
   process, and the worker starts the file again. The second time it is a red file.
3. Seen in the log (`[WARN]` / `[FAIL]`), in the runner's summary (`hung N NAME`), in the
   cell's line of the gate and in its `reason`.

**What must hold.**

- A file that has begun is never stopped or repeated by the guard: the mark is created by
  exactly one of the two (O_EXCL). A shell that wakes up after the guard has taken the mark
  leaves without running the file. A shell that can create no mark at all runs nothing
  either: it tries for 3 s and is a red file with that reason.
- Only the worker's own child is ended: pid and parent are compared before every signal.
  KILL is repeated (Windows loses signals), then the Windows-side kill joins in; 50 rounds
  0.1 s apart, and each Windows-side kill is bounded too.
- Time is counted in the guard's own looks, not by the clock: a suspended or stalled machine
  stretches them.
- Nothing new is started per file; the price is two small writes by builtins.

**Not covered.** A file that has begun and hangs (that is the gate's `--timeout`). A forked
process that hangs (never seen). A hung shell that outlives the Windows-side kill too: the
guard says so and the cell runs into its timeout, as before.

**Why 60 s.** Measured on the CI, 2027-01-01 (kbool run 53116789440, 8 workers): about 1,500
starts of `kcl`, `kcl/fv.fm`, `fileops`, `tjob`, `kklass` and others, from the registration to
the first command. Median 8 to 22 ms on Linux and macOS, 76 to 341 ms on the three Windows
rows; the longest 1.16 s (Git-bash). The limit is fifty times that.
