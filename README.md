# xcb

[![Tests](https://github.com/bentford/xcb/actions/workflows/test.yml/badge.svg)](https://github.com/bentford/xcb/actions/workflows/test.yml)
[![Release](https://img.shields.io/github/v/release/bentford/xcb)](https://github.com/bentford/xcb/releases/latest)
[![License](https://img.shields.io/github/license/bentford/xcb)](LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS-lightgrey)

A command-line tool that brings Xcode build, test, and run workflows to the terminal. Quickly switch between schemes, run tests with coverage reports, and launch apps on simulators or devices — without leaving your shell.

Born out of frustration with a large Xcode project containing hundreds of schemes, where constantly switching between builds, tests, and simulators in the IDE was painfully slow. `xcb` makes it easy to repeat commands, jump between schemes, and get fast feedback from the command line.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/bentford/xcb/main/install.sh | bash
```

### Update

```bash
xcb --update            # update to the latest release
xcb --update --dry-run  # show what would be updated without installing
xcb --version           # print the installed version
```

`--update` checks the latest GitHub Release and, if it's newer, re-runs the installer, which replaces `~/bin/xcb`. If the `xcb` you're running is somewhere else, it warns you that the update will install a second copy instead.

## Features

- **Build & Run** — Build schemes and launch apps on simulators or devices directly from the terminal
- **Test with Coverage** — Run tests with color-coded coverage reports, with file-level detail
- **Scheme Switching** — Save defaults to `.xcbrc` and override per-command with `-s`
- **Formatted Output** — Pipes xcodebuild through [xcbeautify](https://github.com/cpisciotta/xcbeautify) for readable build and test output
- **Simulator Management** — Auto-boots simulators, installs and launches your app
- **Simulator Logs** — Stream your app's debug logs from the simulator, filtered by subsystem and category
- **Profiling** — Record the app with Time Profiler and get a short text or JSON summary you can read or hand to an agent
- **Device Support** — Build and run on physical devices via `devicectl`
- **Dry Run** — Preview the exact `xcodebuild` commands before executing

## Quick Start

```bash
# One-time setup: pick your workspace, scheme, and destination
xcb setup

# Build and run
xcb build run
```

Your selections are saved to `.xcbrc` so you don't need to specify them again. Override any time with flags:

```bash
xcb build run -s DifferentScheme
xcb build run -d device --device-id <uuid>
```

To change a default, use the individual select actions:

```bash
xcb select workspace
xcb select scheme
xcb select simulator
xcb select subsystem
```

To see the settings xcb will use, and where each comes from:

```bash
xcb show              # every setting
xcb show simulator    # one setting: workspace, scheme, destination, simulator, device,
                      # subsystem, package-updates, app-lookup, only-active-resources
xcb show -s Other     # what xcb would use with these flags
```

```
workspace              App.xcworkspace  (.xcbrc)
scheme                 App  (.xcbrc)
destination            simulator  (default)
simulator              iPhone 17 (iOS 26.2)  (.xcbrc)
                       + iPhone 16 (iOS 18.0)
subsystem              com.example.app  (the app's bundle ID)
...
```

`show` also checks that each setting still works: that the workspace exists, the simulator hasn't been deleted, and the device is connected. It names every simulator or device picked with `--multiple`, and finds the app's bundle ID, which `log` uses when no subsystem is saved, from the last build. It never runs `xcodebuild`, so it's quick. Bare `xcb show` checks devices only when the destination is `device`.

`xcb show <target>` exits with status 1 when that setting isn't set or is known not to work, so you can check it before a build. If `simctl` or `devicectl` itself fails, `show` says so and exits 0, like `build` does.

## Examples

### Build

```bash
# Build the current scheme
xcb build

# Build a specific scheme
xcb build -s MyApp

# Clean build
xcb build -s MyApp --clean
```

### Build and Run

```bash
# Build and launch on the selected simulator
xcb build run

# Build and run a specific scheme
xcb build run -s MyApp
```

### Run on Several Simulators or Devices

```bash
xcb select simulator --multiple   # or: xcb select device --multiple
xcb build run                     # build once, then install and launch on each
```

In the picker, Tab marks a simulator or device and Enter picks the marked ones. xcb builds once and installs that build on each destination in parallel. The destinations must all be simulators or all be devices, with the same architecture. See [Running on several simulators or devices](docs/multiple-destinations.md) for how it works, what gets skipped, and how asset catalogs are built (`--only-active-resources`).

### Clean

```bash
# Clean derived data for the current scheme
xcb clean

# Clean a specific scheme
xcb clean -s MyApp
```

### Skip Package Update Checks

```bash
# Don't check remote packages for newer versions
xcb build --skip-package-updates

# Check this time, even when .xcbrc skips them
xcb test --no-skip-package-updates
```

`--skip-package-updates` adds xcodebuild's `-skipPackageUpdates` to `clean`, `build`, `build run`, `test` and `test coverage`. On large workspaces, checking for updates takes about 20 s per run. To skip it by default for a project, add `SKIP_PACKAGE_UPDATES="1"` to `.xcbrc`. Then pass `--no-skip-package-updates` when you do want to check, e.g. after `Package.resolved` changes.

### Run Only (skip build)

```bash
# Re-launch the last built app without rebuilding
xcb run -s MyApp
```

`build run`, `run` and `log` find the built app in Xcode's DerivedData folder, which takes about a second instead of reading build settings. See [How xcb finds your app](docs/app-lookup.md) for when it falls back to build settings, and how to turn the fast lookup off (`--no-fast-app-lookup`, or `FAST_APP_LOOKUP="0"` in `.xcbrc`).

### Test

```bash
# Run all tests
xcb test -s MyApp

# Run a specific test class
xcb test -s MyApp --only-testing MyTests/LoginTests

# Run everything except the UI tests
xcb test -s MyApp --skip-testing MyAppUITests

# Rerun a test without building (like Xcode's Test Without Building)
xcb test -s MyApp --only-testing MyTests/LoginTests/testValidCredentials --without-building
```

`--only-testing` and `--skip-testing` work like xcodebuild's options of the same name and can be repeated. See [Choosing which tests run](docs/choosing-tests.md) for test names, Swift Testing tests (they need `()`), and combining the two. `--only-testing` was called `--only` before, and the old name still works.

`--without-building` reruns tests from the last build without loading the workspace or compiling, so changes since then aren't included. See [Rerunning tests without building](docs/without-building.md) for how it finds that build, the first run, and coverage.

### Test with Coverage

```bash
# Run tests and show a coverage summary
xcb test coverage -s MyApp

# Include file-level coverage breakdown
xcb test coverage -s MyApp --detailed

# Coverage for a specific test class
xcb test coverage -s MyApp --only-testing MyTests/LoginTests
```

### Filter Coverage Targets

```bash
# Show only targets matching the scheme name
xcb test coverage -s MyApp --filter-scheme

# Show only targets matching arbitrary text
xcb test coverage -s MyApp --filter MyModule

# Combine with --last-results and --detailed
xcb test coverage --last-results --filter MyModule --detailed
```

### Show the Last Coverage Results

```bash
# Show the most recent test coverage results again, without running tests
xcb test coverage -s MyApp --last-results
```

`--last-results` was called `--skip-build` before, and the old name still works. To run the tests again without compiling, use `--without-building` instead.

### Stream Logs

```bash
# Stream debug logs for the default subsystem (the set with `xcb select subsystem`)
xcb log

# Filter by category; repeat -c for more, use * for wildcards
xcb log -c Networking -c 'Auth*' -c '*Sync*'

# Show info-level and above (default is debug, the most verbose)
xcb log --level info

# Use a subsystem other than the bundle ID
xcb log --subsystem com.example.analytics
```

`log` streams from the selected simulator, which must already be booted (`xcb build run` boots it). Physical devices aren't supported. To save a default subsystem, run `xcb select subsystem`.

A category without `*` must match exactly. A category with `*` is matched as a wildcard pattern, where `*` matches any run of characters. Matching is case-sensitive. Quote wildcard categories (`'Auth*'`) so your shell doesn't expand them as file names. xcb escapes quotes and backslashes in the values you pass, so they can't break the log filter.

### Profile with Time Profiler

```bash
# Profile the app running on the selected simulator; press Ctrl+C to stop
xcb trace

# Record for 10 seconds, then print the report
xcb trace --duration 10s

# Launch the app under the profiler, to include startup
xcb trace --from-launch --duration 5s

# Summarize the latest trace again, with a different view
xcb trace report --include-system --top 40

# Print the report as JSON, e.g. for an agent or jq
xcb trace report --json
```

`trace` records with Instruments' Time Profiler through `xctrace`, then prints a summary of where the app spent its time:

- **Threads**: CPU time on each thread.
- **Heaviest functions, self time**: the functions whose own code ran the most.
- **Heaviest functions, total time**: the functions that ran the most, counting the functions they called.
- **Call tree**: the time down each path from each thread's start, leaving out branches under 1% of the samples.
- **Main thread busy for 250 ms or more**: each stretch when the main thread ran without a break, which is long enough to be a hang.

By default the report shows only the app's own functions, from the app and the frameworks inside it. Time spent in system code counts toward the app function that called it, so a slow `JSONDecoder` call shows up under the function that made it. Samples with no app function at all are counted as `System code in <library>`. Pass `--include-system` to show every function. `--top` sets how many functions each list shows (default 20).

By default `trace` attaches to the app, which must already be running on a booted simulator (`xcb build run` or `xcb run` starts it). Start the recording, then do the slow thing in the app. `--from-launch` launches the last built app under the profiler instead, so the recording starts when the app does, and boots the simulator if needed. Without `--duration`, recording goes on until you press Ctrl+C, which stops and saves it. If it doesn't stop, press Ctrl+C again to end it without saving. `--duration` takes `ms`, `s`, `m` or `h`. A bare number means seconds.

Traces are saved in `/tmp/xcb-traces`, named after the scheme, and `xcb purge traces` removes them. `xcb trace report` summarizes the latest one for the scheme again without recording, or the `.trace` you name, so you can change `--include-system` or `--top` without profiling again. A trace also opens in Instruments: `open /tmp/xcb-traces/<name>.trace`.

With `--json`, stdout holds only the JSON report, and progress lines and `xctrace`'s own output go to stderr, so `xcb trace --json > profile.json` saves just the report.

`trace` only supports simulators for now. Timings on a simulator come from the Mac's CPU, so use them to find what's slow, not to measure how fast it will be on a device. Profile a Debug build to see your functions' names. Release builds can inline small functions, so their time shows up in the function that called them.

### Clean Up Temporary Files

```bash
# Remove coverage results (.xcresult bundles) and traces from /tmp
xcb purge

# Remove only one kind
xcb purge coverage
xcb purge traces

# Skip confirmation
xcb purge --force
```

`purge` lists what it found, with sizes, and asks before removing anything. Coverage results are the `.xcresult` bundles that `test coverage` saves in `/tmp`. Traces are the recordings `trace` saves in `/tmp/xcb-traces`.

### Dry Run

Preview commands without executing them:

```bash
xcb build run -s MyApp --dry-run
xcb test coverage -s MyApp --dry-run
```

### Audible Notifications

Play a sound when a long-running command finishes (Glass for success, Basso for failure):

```bash
xcb build -s MyApp -a
xcb test coverage -s MyApp --audible
```

## Configuration

### Interactive Setup

```bash
xcb setup                         # Pick workspace, scheme, and destination in one step
xcb select workspace              # Pick from .xcworkspace files in the current directory
xcb select scheme                 # Pick from available schemes
xcb select scheme --filter Auth   # Filter the scheme list
xcb select simulator              # Pick an iOS simulator (iPhone or iPad)
xcb select device                 # Pick a connected iOS device
xcb select simulator --multiple   # Pick several simulators (Tab marks, Enter picks)
xcb select device --multiple      # Pick several devices
xcb select subsystem              # Set the log subsystem (blank uses the app's bundle ID)
```

`select simulator` lists simulators newest iOS version first, then by name. Type a list number or part of a name or iOS version (`17 pro`, `ipad`, `26.2`) to filter the list. Use ↑/↓ to move and Enter to pick, or Esc to cancel. When input is piped, each line picks a number or a single match, and narrows the list when several simulators match.

`select device` works the same way, listing connected devices by name. Type part of a device name, model, or iOS version to filter.

### `.xcbrc`

Selections are stored in `.xcbrc` in your project directory:

```bash
WORKSPACE="MyApp.xcworkspace"
SCHEME="MyApp"
DESTINATION_TYPE="simulator"
SIMULATOR_ID="<UUID>"
SIMULATOR_IDS="<UUID>,<UUID>"     # optional; more simulators, from select simulator --multiple
DEVICE_IDS="<UDID>,<UDID>"        # optional; more devices, from select device --multiple
ONLY_ACTIVE_RESOURCES="0"         # optional; same as --no-only-active-resources on every run
LOG_SUBSYSTEM="com.example.app"   # optional; defaults to the app's bundle ID
SKIP_PACKAGE_UPDATES="1"          # optional; same as --skip-package-updates on every run
FAST_APP_LOOKUP="0"               # optional; same as --no-fast-app-lookup on every run
```

Command-line flags (`-s`, `-w`, `--simulator-id`, etc.) override these defaults for a single invocation.

## Command Reference

| Command | Description |
| --- | --- |
| `xcb setup` | Interactive setup (workspace, scheme, destination) |
| `xcb select workspace` | Choose default workspace |
| `xcb select scheme` | Choose default scheme |
| `xcb select destination` | Choose simulator or device |
| `xcb select simulator` | Choose default simulator (iPhone, iPad, etc.) |
| `xcb select device` | Choose default physical device |
| `xcb select simulator --multiple` | Choose several simulators for `build run` and `run` |
| `xcb select device --multiple` | Choose several devices for `build run` and `run` |
| `xcb select subsystem` | Set default log subsystem |
| `xcb build` | Build the scheme |
| `xcb build run` | Build and launch on the selected simulators or devices |
| `xcb run` | Launch last built app (no rebuild) |
| `xcb clean` | Clean derived data for a scheme |
| `xcb test` | Run tests |
| `xcb test coverage` | Run tests with coverage report |
| `xcb log` | Stream the app's debug logs from the simulator |
| `xcb trace` | Profile the running app with Time Profiler and print a summary |
| `xcb trace report [file]` | Summarize a trace again (default: the latest one for the scheme) |
| `xcb purge [coverage\|traces]` | Remove coverage results and traces from /tmp, or only one kind |

### Flags

| Flag | Description |
| --- | --- |
| `-s`, `--scheme` | Xcode scheme name |
| `-w`, `--workspace` | Xcode workspace path |
| `-d`, `--destination` | `simulator` or `device` |
| `--simulator-id` | Simulator identifier (UUID) |
| `--device-id` | Physical device identifier |
| `--subsystem` | Log subsystem (defaults to the app's bundle ID) |
| `-c`, `--category` | Log category, repeatable; `*` wildcards allowed |
| `--level` | Log level: `default`, `info`, or `debug` (default: `debug`) |
| `--from-launch` | Launch the app under the profiler instead of attaching to it (`trace`) |
| `--duration` | Stop recording after this long, e.g. `500ms`, `10s`, `2m` (`trace`) |
| `--json` | Print the report as JSON (`trace`, `trace report`) |
| `--include-system` | Show system functions in the report, not just the app's (`trace`, `trace report`) |
| `--top` | How many of the heaviest functions to list (`trace`, `trace report`; default: 20) |
| `--only-testing` | Run only these tests (`Target[/Class[/method]]`), repeatable (formerly `--only`) |
| `--skip-testing` | Run all tests except these (`Target[/Class[/method]]`), repeatable |
| `--detailed` | Show file-level coverage breakdown |
| `--last-results` | Show the last test coverage results without running tests (formerly `--skip-build`) |
| `--without-building` | Run tests from the last build for testing |
| `--clean` | Clean before building |
| `--skip-package-updates` | Don't check remote packages for updates (`SKIP_PACKAGE_UPDATES="1"` in `.xcbrc` makes it the default) |
| `--no-skip-package-updates` | Check remote packages even when `.xcbrc` skips them |
| `--no-fast-app-lookup` | Find the app with `xcodebuild -showBuildSettings` instead of DerivedData (`FAST_APP_LOOKUP="0"` in `.xcbrc` makes it the default) |
| `--fast-app-lookup` | Find the app in DerivedData even when `.xcbrc` turns it off |
| `--only-active-resources` | Build assets only for the build destination (`ONLY_ACTIVE_RESOURCES="1"` in `.xcbrc` makes it the default) |
| `--no-only-active-resources` | Build assets for every device; the default with several destinations (`ONLY_ACTIVE_RESOURCES="0"` in `.xcbrc` makes it the default) |
| `--multiple` | Pick several simulators or devices (`select simulator`, `select device`, `select destination`) |
| `--dry-run` | Show commands without executing |
| `-a`, `--audible` | Play a sound when the command finishes |
| `--force` | Skip confirmation prompts |
| `--filter` | Filter by text (scheme selection, coverage) |
| `--filter-scheme` | Filter coverage targets by scheme name |
| `-v`, `--version` | Print the xcb version |
| `--update` | Update xcb to the latest release |

## Requirements

- macOS with Xcode installed
- Xcode Command Line Tools (`xcode-select --install`)
- [xcbeautify](https://github.com/cpisciotta/xcbeautify) (`brew install xcbeautify`)

## Development

xcb is a Swift package that builds with `swift build`. See [CONTRIBUTING.md](CONTRIBUTING.md) for build, test, and release steps.

## License

[MIT](LICENSE)
