#!/usr/bin/env bats
# Several simulators or devices: select --multiple, dry-run output, ENABLE_ONLY_ACTIVE_RESOURCES

load test_helper

stub_simctl() {
    BIN_DIR="$TEST_DIR/bin"
    mkdir -p "$BIN_DIR"
    cat > "$BIN_DIR/xcrun" <<'STUB'
#!/bin/bash
cat <<'LIST'
== Devices ==
-- iOS 18.0 --
    iPhone 16 (11111111-1111-1111-1111-111111111111) (Shutdown)
-- iOS 26.2 --
    iPhone 17 Pro (22222222-2222-2222-2222-222222222222) (Shutdown)
    iPad Air (33333333-3333-3333-3333-333333333333) (Shutdown)
LIST
STUB
    chmod +x "$BIN_DIR/xcrun"
    export PATH="$BIN_DIR:$PATH"
}

# Devices with the given cpuType for the first and second device
stub_devicectl() {
    BIN_DIR="$TEST_DIR/bin"
    mkdir -p "$BIN_DIR"
    cat > "$BIN_DIR/xcrun" <<STUB
#!/bin/bash
cat > "\$5" <<'JSON'
{"result": {"devices": [
  {"hardwareProperties": {"platform": "iOS", "udid": "UDID-1", "marketingName": "iPhone 15", "cpuType": {"name": "$1"}},
   "deviceProperties": {"name": "Test iPhone", "osVersionNumber": "18.1"},
   "connectionProperties": {"transportType": "wired"}},
  {"hardwareProperties": {"platform": "iOS", "udid": "UDID-2", "marketingName": "iPhone 17", "cpuType": {"name": "$2"}},
   "deviceProperties": {"name": "Work iPhone", "osVersionNumber": "26.1"},
   "connectionProperties": {"transportType": "wired"}}
]}}
JSON
STUB
    chmod +x "$BIN_DIR/xcrun"
    export PATH="$BIN_DIR:$PATH"
}

@test "select simulator --multiple saves the first as primary and the rest in SIMULATOR_IDS" {
    stub_simctl
    run bash -c "printf '2, 1\n' | '$XCB' select simulator --multiple"
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *$'Default simulators set to:\n  iPad Air (iOS 26.2) (builds for this one)\n  iPhone 17 Pro (iOS 26.2)'* ]]
    grep -q 'SIMULATOR_ID="33333333-3333-3333-3333-333333333333"' .xcbrc
    grep -q 'SIMULATOR_IDS="22222222-2222-2222-2222-222222222222"' .xcbrc
    grep -q 'DESTINATION_TYPE="simulator"' .xcbrc
}

@test "select simulator --multiple keeps the current primary when it's picked again" {
    stub_simctl
    echo 'SIMULATOR_ID="11111111-1111-1111-1111-111111111111"' > .xcbrc
    run bash -c "printf '1, 3\n' | '$XCB' select simulator --multiple"
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *'3) iPhone 16 (iOS 18.0) (current)'* ]]
    grep -q 'SIMULATOR_ID="11111111-1111-1111-1111-111111111111"' .xcbrc
    grep -q 'SIMULATOR_IDS="33333333-3333-3333-3333-333333333333"' .xcbrc
}

@test "select simulator --multiple asks again when an entry doesn't match" {
    stub_simctl
    run bash -c "printf '1, watch\n1, 2\n' | '$XCB' select simulator --multiple"
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *"No simulator matches 'watch'"* ]]
    grep -q 'SIMULATOR_IDS=' .xcbrc
}

@test "select simulator without --multiple clears SIMULATOR_IDS" {
    stub_simctl
    printf 'SIMULATOR_ID="A"\nSIMULATOR_IDS="B,C"\n' > .xcbrc
    run bash -c "printf '2\n' | '$XCB' select simulator"
    [ "$status" -eq 0 ]
    ! grep -q 'SIMULATOR_IDS' .xcbrc
}

@test "select device --multiple saves DEVICE_IDS" {
    stub_devicectl arm64e arm64e
    run bash -c "printf '1,2\n' | '$XCB' select device --multiple"
    [ "$status" -eq 0 ]
    grep -q 'DEVICE_ID="UDID-1"' .xcbrc
    grep -q 'DEVICE_IDS="UDID-2"' .xcbrc
    grep -q 'DESTINATION_TYPE="device"' .xcbrc
}

@test "select device --multiple refuses devices with different architectures" {
    stub_devicectl armv7 arm64e
    run bash -c "printf '1,2\n' | '$XCB' select device --multiple"
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 1 ]
    [[ "$out" == *"don't all have the same architecture"* ]]
    [[ "$out" == *'Test iPhone — iPhone 15 (iOS 18.1): armv7'* ]]
    [ ! -f .xcbrc ] || ! grep -q DEVICE_ID .xcbrc
}

@test "--multiple is rejected outside select" {
    run "$XCB" build "${STD_ARGS[@]}" --multiple --dry-run
    [ "$status" -eq 1 ]
    [[ "$output" == *'--multiple only works with'* ]]
}

@test "build run --dry-run with several simulators builds once and launches on each" {
    printf 'SIMULATOR_ID="SIM-A"\nSIMULATOR_NAME="iPhone A"\nSIMULATOR_IDS="SIM-B"\n' > .xcbrc
    run "$XCB" build run -s TestScheme -w Test.xcworkspace --dry-run
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *'Destination: iPhone A simulator + 1 more'* ]]
    [[ "$out" == *'Only active resources: off (several destinations'* ]]
    [[ "$out" == *'-destination "platform=iOS Simulator,id=SIM-A"'* ]]
    [[ "$out" == *'ENABLE_ONLY_ACTIVE_RESOURCES=NO'* ]]
    [[ "$out" == *'xcrun simctl install SIM-A <app-path>'* ]]
    [[ "$out" == *'xcrun simctl install SIM-B <app-path>'* ]]
    [ "$(echo "$out" | grep -c 'xcodebuild build')" -eq 1 ]
}

@test "run --dry-run with several devices installs and launches on each" {
    printf 'DESTINATION_TYPE="device"\nDEVICE_ID="UDID-1"\nDEVICE_IDS="UDID-2"\n' > .xcbrc
    run "$XCB" run -s TestScheme -w Test.xcworkspace --dry-run
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *'# install and launch on each device, in parallel'* ]]
    [[ "$out" == *'xcrun devicectl device install app --device "UDID-1" <app-path>'* ]]
    [[ "$out" == *'xcrun devicectl device process launch --device "UDID-2" <bundle-id>'* ]]
}

@test "--only-active-resources keeps thinning on with several destinations, with a warning" {
    printf 'SIMULATOR_ID="SIM-A"\nSIMULATOR_IDS="SIM-B"\n' > .xcbrc
    run "$XCB" build -s TestScheme -w Test.xcworkspace --only-active-resources --dry-run
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *'Only active resources: on (--only-active-resources)'* ]]
    [[ "$out" == *'may show missing or blurry images'* ]]
    [[ "$out" == *'ENABLE_ONLY_ACTIVE_RESOURCES=YES'* ]]
}

@test "ONLY_ACTIVE_RESOURCES in .xcbrc applies to a single destination" {
    echo 'ONLY_ACTIVE_RESOURCES="0"' > .xcbrc
    run "$XCB" build "${STD_ARGS[@]}" --dry-run
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *'Only active resources: off (ONLY_ACTIVE_RESOURCES in .xcbrc)'* ]]
    [[ "$out" == *'ENABLE_ONLY_ACTIVE_RESOURCES=NO'* ]]
}

@test "a single destination passes no ENABLE_ONLY_ACTIVE_RESOURCES by default" {
    run "$XCB" build run "${STD_ARGS[@]}" --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" != *'ENABLE_ONLY_ACTIVE_RESOURCES'* ]]
    [[ "$output" != *'Only active resources'* ]]
}

@test "--simulator-id replaces the saved set of simulators" {
    printf 'SIMULATOR_ID="SIM-A"\nSIMULATOR_IDS="SIM-B"\n' > .xcbrc
    run "$XCB" build run -s TestScheme -w Test.xcworkspace --simulator-id SIM-X --dry-run
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *'-destination "platform=iOS Simulator,id=SIM-X"'* ]]
    [[ "$out" != *'SIM-B'* ]]
    [[ "$out" != *'ENABLE_ONLY_ACTIVE_RESOURCES'* ]]
}

# Fake xcrun that lists two simulators and records each call, and a fake xcodebuild
# that succeeds, so `clean` runs without Xcode.
stub_simctl_and_xcodebuild() {
    BIN_DIR="$TEST_DIR/bin"
    mkdir -p "$BIN_DIR"
    cat > "$BIN_DIR/xcrun" <<STUB
#!/bin/bash
echo "\$*" >> "$TEST_DIR/xcrun-calls"
cat <<'LIST'
== Devices ==
-- iOS 26.2 --
    iPhone 17 (AAAAAAAA-0000-0000-0000-000000000001) (Shutdown)
    iPhone Air (BBBBBBBB-0000-0000-0000-000000000002) (Shutdown)
LIST
STUB
    printf '#!/bin/bash\necho "** CLEAN SUCCEEDED **"\n' > "$BIN_DIR/xcodebuild"
    chmod +x "$BIN_DIR/xcrun" "$BIN_DIR/xcodebuild"
    export PATH="$BIN_DIR:$PATH"
    printf 'SIMULATOR_ID="AAAAAAAA-0000-0000-0000-000000000001"\nSIMULATOR_NAME="iPhone 17"\nSIMULATOR_OS="26.2"\n' > .xcbrc
}

@test "--simulator-id shows that simulator's name, not the saved one" {
    stub_simctl_and_xcodebuild
    # Lowercase, to check the lookup ignores case like simctl and xcodebuild do
    run "$XCB" clean -s TestScheme -w Test.xcworkspace --simulator-id bbbbbbbb-0000-0000-0000-000000000002
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *'Destination: iPhone Air (iOS 26.2) simulator'* ]]
    [[ "$out" != *'iPhone 17'* ]]
}

@test "--simulator-id with the saved simulator in lowercase keeps its name without simctl" {
    stub_simctl_and_xcodebuild
    run "$XCB" clean -s TestScheme -w Test.xcworkspace --simulator-id aaaaaaaa-0000-0000-0000-000000000001
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *'Destination: iPhone 17 (iOS 26.2) simulator'* ]]
    [ ! -e "$TEST_DIR/xcrun-calls" ]
}

@test "--simulator-id for a simulator simctl doesn't list shows its ID" {
    stub_simctl_and_xcodebuild
    run "$XCB" clean -s TestScheme -w Test.xcworkspace --simulator-id SIM-X
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *'Destination: SIM-X simulator'* ]]
    [[ "$out" != *'iPhone 17'* ]]
}

@test "--simulator-id with --dry-run shows the ID without running simctl" {
    stub_simctl_and_xcodebuild
    run "$XCB" build -s TestScheme -w Test.xcworkspace --simulator-id BBBBBBBB-0000-0000-0000-000000000002 --dry-run
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *'Destination: BBBBBBBB-0000-0000-0000-000000000002 simulator'* ]]
    [[ "$out" != *'iPhone 17'* ]]
    [ ! -e "$TEST_DIR/xcrun-calls" ]
}

@test "--device-id for another device doesn't show the saved device's name" {
    printf 'DEVICE_ID="DEV-A"\nDEVICE_NAME="My iPhone"\n' > .xcbrc
    run "$XCB" build -s TestScheme -w Test.xcworkspace -d device --device-id DEV-X --dry-run
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *'Destination: DEV-X device'* ]]
    [[ "$out" != *'My iPhone'* ]]
}

@test "select device --multiple saves the CoreDevice ID when there's no UDID" {
    BIN_DIR="$TEST_DIR/bin"
    mkdir -p "$BIN_DIR"
    cat > "$BIN_DIR/xcrun" <<'STUB'
#!/bin/bash
cat > "$5" <<'JSON'
{"result": {"devices": [
  {"identifier": "CORE-1", "hardwareProperties": {"platform": "iOS", "udid": "UDID-1"},
   "deviceProperties": {"name": "A"}, "connectionProperties": {"transportType": "wired"}},
  {"identifier": "CORE-2", "hardwareProperties": {"platform": "iOS"},
   "deviceProperties": {"name": "B"}, "connectionProperties": {"transportType": "wired"}}
]}}
JSON
STUB
    chmod +x "$BIN_DIR/xcrun"
    export PATH="$BIN_DIR:$PATH"
    run bash -c "printf '1,2\n' | '$XCB' select device --multiple"
    [ "$status" -eq 0 ]
    grep -q 'DEVICE_ID="UDID-1"' .xcbrc
    grep -q 'DEVICE_IDS="CORE-2"' .xcbrc
}

@test "run uses a device saved by both UDID and CoreDevice ID once" {
    BIN_DIR="$TEST_DIR/bin"
    mkdir -p "$BIN_DIR"
    cat > "$BIN_DIR/xcrun" <<'STUB'
#!/bin/bash
[ "$1" = devicectl ] || exit 1
cat > "$5" <<'JSON'
{"result": {"devices": [
  {"identifier": "CORE-1", "hardwareProperties": {"platform": "iOS", "udid": "UDID-1"},
   "deviceProperties": {"name": "Phone One", "osVersionNumber": "26.1"}, "connectionProperties": {"transportType": "wired"}},
  {"identifier": "CORE-2", "hardwareProperties": {"platform": "iOS", "udid": "UDID-2"},
   "deviceProperties": {"name": "Phone Two", "osVersionNumber": "18.1"}, "connectionProperties": {"transportType": "wired"}}
]}}
JSON
STUB
    chmod +x "$BIN_DIR/xcrun"
    export PATH="$BIN_DIR:$PATH"
    printf 'DESTINATION_TYPE="device"\nDEVICE_ID="core-1"\nDEVICE_IDS="UDID-1,UDID-2"\n' > .xcbrc
    # No workspace exists, so it stops after listing the destinations
    run "$XCB" run -s TestScheme -w Test.xcworkspace
    out="$(echo "$output" | strip_ansi)"
    [[ "$out" == *$'Destinations:\n   Phone One (iOS 26.1)\n   Phone Two (iOS 18.1)\n'* ]]
    [ "$(echo "$out" | grep -c 'Phone One')" -eq 1 ]
}

@test "build with several destinations builds for the first, with the same resources setting" {
    printf 'SIMULATOR_ID="SIM-A"\nSIMULATOR_NAME="iPhone A"\nSIMULATOR_IDS="SIM-B"\n' > .xcbrc
    run "$XCB" build -s TestScheme -w Test.xcworkspace --dry-run
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *'Destination: iPhone A simulator'$'\n'* ]]
    [[ "$out" != *'+ 1 more'* ]]
    [[ "$out" == *'ENABLE_ONLY_ACTIVE_RESOURCES=NO'* ]]
}
