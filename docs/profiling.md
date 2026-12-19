# Profiling with Time Profiler

`xcb trace` records your app on the simulator with Instruments' Time Profiler, through `xctrace`, then prints a short summary of where the app spent its time. The summary is plain text (or JSON with `--json`), so you can read it in the terminal or hand it to an agent.

```bash
xcb trace --duration 10s
```

## Recording

By default `trace` attaches to the app, which must already be running on a booted simulator. `xcb build run` or `xcb run` starts it. Start the recording, then do the slow thing in the app.

`--from-launch` launches the last built app under the profiler instead, so the recording starts when the app does. Use it to profile startup. It boots the simulator if needed.

Without `--duration`, recording goes on until you press Ctrl+C, which stops and saves it. If it doesn't stop, press Ctrl+C again to end it without saving. `--duration` takes `ms`, `s`, `m` or `h`, such as `500ms`, `10s` or `2m`. A bare number means seconds.

Only one recording can run at a time on a Mac. If Instruments or another `xctrace` recording is running, `trace` fails with a tip saying so.

## The report

```
Time Profile: Sourdough on iPhone 18 Pro
  Trace: /tmp/xcb-traces/Sourdough-20261218_090000.trace
  Device: iOS Simulator 27.2 (24B8117)
  Recorded: 5.6 s, 6,493 samples, 6,493 ms of CPU time
  Showing: app functions; time in system code counts toward the app function that called it (--include-system shows it)
  Note: simulator timings come from the Mac's CPU; use them to find hot spots, not to measure a device

Threads
   81.6%   5,298 ms  Sourdough (0x967198e)
   18.4%   1,195 ms  Main Thread (0x9671979)

Heaviest functions, self time (time running the function's own code)
   56.6%   3,675 ms  static Busy.isPrime(_:)  (Sourdough.debug.dylib)
   41.6%   2,702 ms  static Busy.countPrimes(below:)  (Sourdough.debug.dylib)

Heaviest functions, total time (including the functions it calls)
   99.4%   6,455 ms  static Busy.countPrimes(below:)  (Sourdough.debug.dylib)
   81.6%   5,298 ms  closure #1 in static Busy.start()  (Sourdough.debug.dylib)

Call tree (branches under 1% left out)
   81.6%   5,298 ms  Sourdough (0x967198e)
   81.6%   5,298 ms    closure #1 in static Busy.start()  (Sourdough.debug.dylib)
   81.3%   5,277 ms      static Busy.countPrimes(below:)  (Sourdough.debug.dylib)
   51.2%   3,322 ms        static Busy.isPrime(_:)  (Sourdough.debug.dylib)
   ...

Main thread busy for 250 ms or more
  at 0.40 s for 400 ms
  at 2.40 s for 401 ms
```

The report has these sections:

- **Threads**: CPU time on each thread.
- **Heaviest functions, self time**: the functions whose own code ran the most.
- **Heaviest functions, total time**: the functions that ran the most, counting the functions they called.
- **Call tree**: the time down each path from each thread's start, leaving out branches under 1% of the samples.
- **Main thread busy for 250 ms or more**: each stretch when the main thread ran without a break, which is long enough to be a hang. A main thread that's blocked waiting, rather than running, doesn't show up here, because Time Profiler only samples running threads.

Percentages are of all the samples in the recording. Each sample stands for about 1 ms of CPU time.

### App functions and system functions

By default the report shows only the app's own functions, from the app and the frameworks inside it. Time spent in system code counts toward the app function that called it, so a slow `JSONDecoder` call shows up under the function that made it. Samples with no app function at all are counted as `System code in <library>`.

Pass `--include-system` to show every function, which helps when the time goes into a framework call and you want to see which one.

`--top` sets how many functions each list shows (default 20). The threads and the call tree aren't affected.

## Reading a trace again

Traces are saved in `/tmp/xcb-traces`, named after the scheme and the time, such as `MyApp-20261218_074424.trace`. `xcb trace report` summarizes the latest one for the scheme again without recording, so you can change `--include-system` or `--top` without profiling again:

```bash
xcb trace report                    # the latest trace for the scheme
xcb trace report --include-system   # the same trace, with system functions
xcb trace report /tmp/xcb-traces/MyApp-20261218_074424.trace
```

A trace also opens in Instruments, for the full timeline: `open /tmp/xcb-traces/<name>.trace`.

`xcb purge traces` removes the saved traces.

## JSON

With `--json`, stdout holds only the JSON report, and progress lines and `xctrace`'s own output go to stderr. So `xcb trace --json > profile.json` saves just the report. It has the same sections as the text report, with times in `ms` and shares in `percent`:

```json
{
  "callTree" : [ ... ],
  "cpuMs" : 6493,
  "device" : "iPhone 18 Pro",
  "durationSeconds" : 5.6,
  "includesSystem" : false,
  "mainThreadBusy" : [ { "ms" : 400, "startSeconds" : 0.4 } ],
  "samples" : 6493,
  "selfTime" : [ { "binary" : "Sourdough.debug.dylib", "ms" : 3675, "name" : "static Busy.isPrime(_:)", "percent" : 56.6 } ],
  "threads" : [ { "ms" : 5298, "name" : "Sourdough (0x967198e)", "percent" : 81.6 } ],
  "totalTime" : [ ... ],
  "trace" : "/tmp/xcb-traces/Sourdough-20261218_090000.trace",
  ...
}
```

## Limits

- `trace` only supports simulators for now.
- Timings on a simulator come from the Mac's CPU, so use them to find what's slow, not to measure how fast it will be on a device.
- Profile a Debug build to see your functions' names. Release builds can inline small functions, so their time shows up in the function that called them.
