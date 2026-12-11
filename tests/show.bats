#!/usr/bin/env bats
# `show`: the settings xcb will use, where each comes from, and whether it still works

load test_helper

setup() {
    TEST_DIR="$(mktemp -d)"
    cd "$TEST_DIR"
    # Stub xcrun: simctl lists two simulators; devicectl fails, so devices can't be listed
    BIN_DIR="$TEST_DIR/bin"
    mkdir -p "$BIN_DIR"
    cat > "$BIN_DIR/xcrun" <<'STUB'
#!/bin/bash
if [[ "$1" == "simctl" ]]; then
cat <<'LIST'
== Devices ==
-- iOS 26.2 --
    iPhone 17 (11111111-1111-1111-1111-111111111111) (Shutdown)
    iPhone 17 Pro (22222222-2222-2222-2222-222222222222) (Shutdown)
LIST
exit 0
fi
exit 1
STUB
    chmod +x "$BIN_DIR/xcrun"
    export PATH="$BIN_DIR:$PATH"
}

write_xcbrc() {
    mkdir -p App.xcworkspace
    cat > .xcbrc <<'RC'
WORKSPACE="App.xcworkspace"
SCHEME="App"
SIMULATOR_NAME="Old Name"
SIMULATOR_OS="18.0"
SIMULATOR_ID="11111111-1111-1111-1111-111111111111"
RC
}

# Output with colors removed and label padding collapsed
plain() {
    echo "$output" | strip_ansi | sed -E 's/  +/  /g'
}

@test "show <target> prints the detected value and where it came from" {
    write_xcbrc
    run "$XCB" show simulator
    [ "$status" -eq 0 ]
    [ "$(plain)" = "simulator  iPhone 17 (iOS 26.2)  (.xcbrc)" ]
}

@test "show <target> exits 1 when the simulator no longer exists" {
    write_xcbrc
    echo 'SIMULATOR_ID="99999999-9999-9999-9999-999999999999"' >> .xcbrc  # the later line wins
    run "$XCB" show simulator
    [ "$status" -eq 1 ]
    [[ "$(plain)" == *"Old Name (no longer exists)  (.xcbrc)"* ]]
    [[ "$(plain)" == *"Tip: Run 'xcb select simulator'"* ]]
}

@test "show <target> exits 1 when the workspace is missing" {
    write_xcbrc
    rmdir App.xcworkspace
    run "$XCB" show workspace
    [ "$status" -eq 1 ]
    [[ "$(plain)" == *"App.xcworkspace (not found)"* ]]
}

@test "show <target> says not set with a tip and exits 1" {
    write_xcbrc
    run "$XCB" show device
    [ "$status" -eq 1 ]
    [[ "$(plain)" == *"device  not set"* ]]
    [[ "$(plain)" == *"Tip: Run 'xcb select device'"* ]]
}

@test "show device notes when devicectl can't list devices" {
    echo 'DEVICE_ID="UDID-1"' > .xcbrc
    run "$XCB" show device
    [ "$status" -eq 0 ]
    [[ "$(plain)" == *"Couldn't list devices with devicectl"* ]]
}

@test "show reports a flag as the source" {
    write_xcbrc
    run "$XCB" show scheme -s Other
    [ "$status" -eq 0 ]
    [[ "$(plain)" == "scheme  Other  (flag)"* ]]
}

@test "show reports defaults for settings that aren't saved" {
    run "$XCB" show destination
    [ "$status" -eq 0 ]
    [ "$(plain)" = "destination  simulator  (default)" ]
    run "$XCB" show package-updates
    [ "$status" -eq 0 ]
    [ "$(plain)" = "package-updates  checked for updates  (default)" ]
}

@test "show cautions about an on/off value it doesn't recognize" {
    echo 'FAST_APP_LOOKUP="nah"' > .xcbrc
    run "$XCB" show app-lookup
    [ "$status" -eq 0 ]
    [[ "$(plain)" == *'FAST_APP_LOOKUP="nah" in .xcbrc isn'"'"'t 1 or 0, so it'"'"'s ignored'* ]]
}

@test "show prints every target and exits 0 when some aren't usable" {
    write_xcbrc
    run "$XCB" show
    [ "$status" -eq 0 ]
    for target in workspace scheme destination simulator device subsystem package-updates app-lookup only-active-resources; do
        [[ "$(plain)" == *"$target  "* ]]
    done
    [[ "$(plain)" == *"device  not set"* ]]
    [[ "$(plain)" != *"No .xcbrc"* ]]
}

@test "show doesn't check devices unless they're the destination" {
    write_xcbrc
    echo 'DEVICE_ID="UDID-1"' >> .xcbrc
    run "$XCB" show
    [[ "$(plain)" == *"device  UDID-1  (.xcbrc, connection not checked)"* ]]
}

@test "show without .xcbrc says so and exits 0" {
    run "$XCB" show
    [ "$status" -eq 0 ]
    [[ "$(plain)" == *"No .xcbrc in this directory. Run 'xcb setup' to create one."* ]]
}

@test "show with an unknown target prints usage and exits 1" {
    run "$XCB" show bogus
    [ "$status" -eq 1 ]
    [[ "$output" == *"Error: Unknown show target 'bogus'"* ]]
    [[ "$output" == *"Usage: xcb"* ]]
}
