# Changelog

All notable changes to xcb are documented here. Versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- `xcb trace` profiles the app on the simulator with Instruments' Time Profiler and prints a short summary for you or an agent to read ([#26](https://github.com/bentford/xcb/issues/26)). It lists CPU time by thread, the heaviest functions by self time and by total time, a call tree with branches under 1% left out, and each stretch of 250 ms or more when the main thread was busy.
  - By default it attaches to the running app. `--from-launch` launches the last built app under the profiler, to include startup. It records until Ctrl+C, or for as long as `--duration` says. A second Ctrl+C ends a recording that won't stop, without saving it.
  - The report shows the app's own functions, and time in system code counts toward the app function that called it. `--include-system` shows every function. `--top` sets how many functions each list shows (default 20).
  - `--json` prints the report as JSON, with only the JSON on stdout.
  - Traces are saved in `/tmp/xcb-traces`. `xcb trace report [file]` summarizes the latest trace for the scheme again, or the one named, without recording.

### Changed

- `xcb purge` removes traces from `/tmp/xcb-traces` as well as coverage results from `/tmp`. `xcb purge coverage` and `xcb purge traces` remove only one kind. It lists both kinds and asks once before removing them.

## [0.3.5]

### Added

- `xcb show` shows the settings xcb will use and where each comes from: `.xcbrc`, a flag, the default, or detected ([#30](https://github.com/bentford/xcb/issues/30)). `xcb show <target>` shows one, such as `xcb show simulator`. The targets are `workspace`, `scheme`, `destination`, `simulator`, `device`, `subsystem`, `package-updates`, `app-lookup` and `only-active-resources`.
  - It checks that each setting still works: the workspace exists, the simulator hasn't been deleted, and the device is connected. Bare `xcb show` checks devices only when the destination is `device`, since that takes a few seconds.
  - It shows the simulator's name and iOS version from `simctl`, names every simulator or device picked with `--multiple`, and finds the app's bundle ID for `log` from the last build. It never runs `xcodebuild`.
  - Flags such as `-s` apply, so `xcb show -s Other` shows what `xcb build -s Other` would use.
  - `xcb show <target>` exits with status 1 when the setting isn't set or is known not to work. If `simctl` or `devicectl` fails, it says so and exits 0. Bare `xcb show` always exits 0.
- `build run` and `run` can install and launch on several simulators or several devices at once ([#34](https://github.com/bentford/xcb/issues/34)). Pick them with `xcb select simulator --multiple` or `xcb select device --multiple`. In the picker, Tab marks an item and Enter picks the marked ones. With piped input, enter a comma-separated list. xcb builds once, then installs and launches on every destination in parallel, and prints a summary for each.
  - One build runs on every destination of the same platform and architecture, whatever its iOS version. `select` and `build run` refuse destinations whose architectures differ.
  - Destinations older than the app's `MinimumOSVersion` are skipped, and so are disconnected devices and deleted simulators. xcb exits with status 1 if the app didn't launch on every destination.
  - `build run` builds for the first selected destination, or the next available one. `build`, `test` and `log` use only the first. `build` passes the same `ENABLE_ONLY_ACTIVE_RESOURCES` as `build run`, so `build` then `run` works on every destination.
  - `.xcbrc` keeps the first in `SIMULATOR_ID` / `DEVICE_ID` and the others in `SIMULATOR_IDS` / `DEVICE_IDS`. Selecting without `--multiple`, or passing `--simulator-id` / `--device-id`, goes back to one destination.
- `--only-active-resources` and `--no-only-active-resources` set `ENABLE_ONLY_ACTIVE_RESOURCES` for builds, and `ONLY_ACTIVE_RESOURCES` in `.xcbrc` saves the choice ([#34](https://github.com/bentford/xcb/issues/34)). With several destinations, xcb passes `ENABLE_ONLY_ACTIVE_RESOURCES=NO` by default, so asset catalogs aren't thinned for just the build destination. With one destination it passes nothing unless asked, and the build header says when the setting is in effect.

### Fixed

- After a passing `test` or `test coverage` run, xcb printed a second copy of the test output between two rules ([#21](https://github.com/bentford/xcb/issues/21)). After a passing run the summary now lists only build warnings and errors, and doesn't appear when there are none.
- The summary after `build` lists only build warnings and errors. It no longer includes xcbeautify's version banner, the build steps, `Build Succeeded`, or the source lines under each diagnostic, which with newer Swift aren't the line the diagnostic is on. If xcbeautify marks no error line in a failed build, the summary still shows all of its output.
- When the build failed during `test` or `test coverage`, such as from a compile error, xcb said `❌ Tests failed` and showed no summary ([#39](https://github.com/bentford/xcb/issues/39)). It now shows the build error summary and `❌ Build failed`, like `build` does. The same goes for the build that `--without-building` runs when there is no build for testing yet. When the build fails this way, `test coverage` no longer goes on to say no coverage data was found.
- `--simulator-id` showed the name and iOS version of the simulator saved in `.xcbrc` instead of the one passed ([#27](https://github.com/bentford/xcb/issues/27)). xcb now looks up the passed simulator's name with `simctl`, and shows its ID if `simctl` doesn't list it or with `--dry-run`. `--device-id` no longer shows the saved device's name for a different device; it shows the ID.

## [0.3.4]

### Changed

- `select simulator` lists simulators newest iOS version first, then by name, instead of in `simctl`'s order ([#29](https://github.com/bentford/xcb/issues/29)).
- `select simulator` filters as you type ([#29](https://github.com/bentford/xcb/issues/29)). Type a list number or part of a name or iOS version, such as `17 pro` or `26.2`. The best match is highlighted. Use ↑/↓ to move, Enter to pick, and Esc to cancel. With piped input, each line picks a number or a single match, and narrows the list when several simulators match.
- `select device` filters as you type, like `select simulator` ([#32](https://github.com/bentford/xcb/issues/32)). Type a list number or part of a name, model, or iOS version. Devices are listed by name, and the current device is marked even when `.xcbrc` stores its CoreDevice identifier.
- `select simulator` and `select device` add the end of the UDID, such as `[1A2B]`, to simulators or devices that would otherwise look identical, so you can tell them apart and pick one by typing it ([#32](https://github.com/bentford/xcb/issues/32)).
- The list of connected devices shown when the selected device isn't connected is sorted the same way as `select device` ([#32](https://github.com/bentford/xcb/issues/32)).

### Fixed

- Cancelling the simulator or device pick in `select destination` (or `setup`) no longer switches the saved destination type ([#32](https://github.com/bentford/xcb/issues/32)).

## [0.3.3]

### Changed

- `build run`, `run` and `log` find the app in seconds instead of minutes on large workspaces. xcb used to run `xcodebuild -showBuildSettings` every time, which loads the whole workspace (over a minute on big ones). It now reads the scheme's Run action and the DerivedData folder Xcode created for this exact workspace path, so worktrees of the same repo never pick up each other's builds. When it can't be sure (custom DerivedData or build location in Xcode's or the workspace's settings, a scheme that doesn't launch an app, or no matching build) it falls back to build settings and remembers the result in `~/Library/Caches/xcb/app-paths.json`. A remembered path is only used while the scheme files and the location settings are unchanged, and xcb says when it uses one.
- `--skip-build` is now `--last-results`, which says what it does: show the last test coverage results without running tests. `--skip-build` still works.
- `--only` is now `--only-testing`, xcodebuild's name for it, so it's easier to remember and arguments copied from an xcodebuild command work. `--only` still works. xcodebuild's colon form (`--only-testing:MyTests/LoginTests`) works too, and the option can be repeated.
- `--only` and `--without-building` with `--last-results` now say they're ignored because no tests run, instead of "ignored in coverage action". `--last-results` outside `test coverage` now says it's ignored too.
- `build run`, `run` and `log` say how they found the app: in DerivedData, from a remembered path, or by reading build settings and why. `log` no longer always says it's reading build settings.
- `clean`, `build`, `build run`, `test` and `test coverage` show a `Packages:` line when package update checks are skipped, saying whether `--skip-package-updates` or `.xcbrc` turned that on.

### Added

- `--skip-testing` runs all tests except the ones given, passed to xcodebuild as `-skip-testing:`. Like `--only-testing`, it takes `Target[/Class[/method]]`, can be repeated, accepts the colon form, and works with `test`, `test coverage` and `--without-building`.
- `--no-fast-app-lookup` always reads build settings to find the app. Set `FAST_APP_LOOKUP="0"` in `.xcbrc` to make it the default, and pass `--fast-app-lookup` to turn it back on for one run.
- `--skip-package-updates` passes `-skipPackageUpdates` to xcodebuild, so it doesn't check remote packages for updates (about 20 s per run on large workspaces). Set `SKIP_PACKAGE_UPDATES="1"` in `.xcbrc` to make it the default, and pass `--no-skip-package-updates` to check anyway.
- `test` and `test coverage` accept `--without-building`, which runs `xcodebuild test-without-building` from the scheme's `.xctestrun` in DerivedData. On a large workspace, rerunning one test went from about 2 minutes to 20 seconds. The first run builds for testing to create the `.xctestrun`; coverage runs only use one built with coverage.

## [0.3.2]

### Fixed

- `build run` and `run` open the active Xcode's simulator app ([#18](https://github.com/bentford/xcb/issues/18)). Xcode 27 replaced Simulator.app with DeviceHub.app, and `open -a Simulator` picked up an older Xcode's Simulator.app instead, which conflicted with DeviceHub and could shut devices down. xcb now opens DeviceHub.app or Simulator.app from the Xcode that `xcode-select` points to.

## [0.3.1]

### Fixed

- `log -c` treats `?` and `\` literally in wildcard categories ([#16](https://github.com/bentford/xcb/issues/16)). Previously a category containing `*` also treated `?` as a single-character wildcard and `\` as an escape character, so `-c 'Cache?*'` matched `CacheStore` and `-c 'Foo\Bar*'` matched `FooBar`. Only `*` is a wildcard now.

### Changed

- The README now documents `select subsystem`, the default subsystem `log` uses, how category matching works, and why to quote wildcard categories.

## [0.3.0]

### Added

- `log` streams the app's debug logs from the simulator ([#14](https://github.com/bentford/xcb/issues/14)). It filters by the app's bundle ID by default, or by `--subsystem`, and by one or more `-c`/`--category` values, which accept `*` wildcards. `--level` sets the log level (`default`, `info`, or `debug`; defaults to `debug`). Physical devices aren't supported.
- `select subsystem` saves a default log subsystem to `.xcbrc` as `LOG_SUBSYSTEM`.

## [0.2.0]

### Changed

- Rewritten in Swift as a Swift package ([#12](https://github.com/bentford/xcb/issues/12)). Commands, flags, `.xcbrc`, and output are unchanged.
- `jq` and `bc` are no longer required; coverage and device JSON are parsed natively.
- `test --skip-build` and other non-coverage actions now ignore `--skip-build` instead of running with an unset destination.
- `install.sh` now installs a prebuilt universal binary from the latest GitHub Release and verifies its checksum. Set `XCB_INSTALL_VERSION` (e.g. `v0.2.0`) to install a specific release.
- `--update` checks the latest GitHub Release instead of the `VERSION` file on `main`.

### Fixed

- `test coverage --detailed` no longer depends on `tac`, which macOS doesn't ship, so the "Bottom 10 Files" list now appears.

## [0.1.2]

### Added

- `-v`/`--version` flag prints the current xcb version.
- `--update` flag updates xcb in place by re-running the install script from GitHub.
- `VERSION` file at the repo root tracks the canonical version.
