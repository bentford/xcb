# Running on several simulators or devices

`xcb build run` and `xcb run` can install and launch your app on several simulators, or several devices, at once.

```bash
xcb select simulator --multiple   # or: xcb select device --multiple
xcb build run                     # build once, then install and launch on each
```

In the picker, Tab marks a simulator or device and Enter picks the marked ones. With piped input, enter a comma-separated list of numbers or names, such as `1, 3`.

## How it works

xcb builds once and installs that build on every selected destination, in parallel. That works because a build doesn't depend on the destination's iOS version, only on its platform and architecture. Two phones on different iOS versions can run the same build.

When it's done, xcb prints a summary for each destination: launched, skipped, or failed.

## Limits

- The selected destinations must all be simulators or all be devices, with the same architecture (`arm64` in practice). `select` and `build run` refuse a set that mixes architectures.
- A destination older than the app's minimum iOS version is skipped. So is a device that isn't connected or a simulator that no longer exists. xcb keeps going with the others and exits with status 1 at the end.
- `build run` builds for the first destination you selected, or the next one if that one isn't available. `build`, `test` and `log` use only that first one. `build` still passes the same `ENABLE_ONLY_ACTIVE_RESOURCES` as `build run`, so `xcb build` followed by `xcb run` installs a build that works on every destination.

## Asset catalogs (`ENABLE_ONLY_ACTIVE_RESOURCES`)

Debug builds usually thin asset catalogs for the build destination (`ENABLE_ONLY_ACTIVE_RESOURCES=YES`). Another device could then miss images or get the wrong scale. With several destinations selected, xcb passes `ENABLE_ONLY_ACTIVE_RESOURCES=NO` to build every asset.

- `--only-active-resources` and `--no-only-active-resources` choose for one run.
- `ONLY_ACTIVE_RESOURCES="0"` or `"1"` in `.xcbrc` saves the choice.

Changing it rebuilds asset catalogs, not the whole app.

## Saved selection

`.xcbrc` keeps the first destination in `SIMULATOR_ID` / `DEVICE_ID` and the others in `SIMULATOR_IDS` / `DEVICE_IDS`. Running `xcb select simulator` or `xcb select device` without `--multiple` goes back to one destination.

`--simulator-id` or `--device-id` on the command line runs on just that one, for that run.
