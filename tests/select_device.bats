#!/usr/bin/env bats
# `select device` with piped input (line mode): sorting, picking by number or name

load test_helper

setup() {
    TEST_DIR="$(mktemp -d)"
    cd "$TEST_DIR"
    # Stub xcrun so `devicectl list devices --json-output PATH` writes a fixed, unsorted list
    BIN_DIR="$TEST_DIR/bin"
    mkdir -p "$BIN_DIR"
    cat > "$BIN_DIR/xcrun" <<'STUB'
#!/bin/bash
[ "$1" = devicectl ] || exit 1
cat > "$5" <<'JSON'
{"result": {"devices": [
  {"identifier": "CORE-3",
   "hardwareProperties": {"platform": "iOS", "udid": "UDID-3", "marketingName": "iPhone 16 Pro"},
   "deviceProperties": {"name": "Work iPhone", "osVersionNumber": "26.0"},
   "connectionProperties": {"transportType": "wired"}},
  {"identifier": "CORE-1",
   "hardwareProperties": {"platform": "iOS", "udid": "UDID-1", "marketingName": "iPad Air"},
   "deviceProperties": {"name": "Test iPad", "osVersionNumber": "18.1"},
   "connectionProperties": {"transportType": "localNetwork"}},
  {"identifier": "CORE-2",
   "hardwareProperties": {"platform": "iOS", "udid": "UDID-2", "marketingName": "iPhone 15"},
   "deviceProperties": {"name": "Test iPhone", "osVersionNumber": "26.1"},
   "connectionProperties": {"transportType": "wired"}}
]}}
JSON
STUB
    chmod +x "$BIN_DIR/xcrun"
    export PATH="$BIN_DIR:$PATH"
}

@test "select device lists devices by name" {
    run bash -c "printf '1\n' | '$XCB' select device"
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *$'1) Test iPad — iPad Air (iOS 18.1)\n  2) Test iPhone — iPhone 15 (iOS 26.1)\n  3) Work iPhone — iPhone 16 Pro (iOS 26.0)'* ]]
}

@test "select device picks by number" {
    run bash -c "printf '3\n' | '$XCB' select device"
    [ "$status" -eq 0 ]
    grep -q 'DESTINATION_TYPE="device"' .xcbrc
    grep -q 'DEVICE_ID="UDID-3"' .xcbrc
    grep -q 'DEVICE_NAME="Work iPhone"' .xcbrc
}

@test "select device picks a unique name or model match" {
    run bash -c "printf 'iphone 15\n' | '$XCB' select device"
    [ "$status" -eq 0 ]
    grep -q 'DEVICE_ID="UDID-2"' .xcbrc
}

@test "select device narrows the list when several names match" {
    run bash -c "printf 'test\n2\n' | '$XCB' select device"
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *"Devices matching 'test':"$'\n  1) Test iPad — iPad Air (iOS 18.1)\n  2) Test iPhone — iPhone 15 (iOS 26.1)'* ]]
    grep -q 'DEVICE_ID="UDID-2"' .xcbrc
}

@test "select device asks again when nothing matches" {
    run bash -c "printf 'watch\n1\n' | '$XCB' select device"
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *"No device matches 'watch'"* ]]
    grep -q 'DEVICE_ID="UDID-1"' .xcbrc
}

@test "select device marks the current device by UDID or CoreDevice ID" {
    echo 'DEVICE_ID="core-2"' > .xcbrc
    run bash -c "printf '2\n' | '$XCB' select device"
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *'2) Test iPhone — iPhone 15 (iOS 26.1) (current)'* ]]
    grep -q 'DEVICE_ID="UDID-2"' .xcbrc
}

@test "select device exits 1 on end of input" {
    run bash -c "printf 'watch\n' | '$XCB' select device"
    [ "$status" -eq 1 ]
    [[ "$output" == *'Invalid selection'* ]]
    [ ! -f .xcbrc ] || ! grep -q DEVICE_ID .xcbrc
}

@test "select device tells identical devices apart by the end of their UDID" {
    cat > "$BIN_DIR/xcrun" <<'STUB'
#!/bin/bash
cat > "$5" <<'JSON'
{"result": {"devices": [
  {"hardwareProperties": {"platform": "iOS", "udid": "00008101-BBBB", "marketingName": "iPhone 15"},
   "deviceProperties": {"name": "QA iPhone", "osVersionNumber": "26.1"},
   "connectionProperties": {"transportType": "wired"}},
  {"hardwareProperties": {"platform": "iOS", "udid": "00008101-AAAA", "marketingName": "iPhone 15"},
   "deviceProperties": {"name": "QA iPhone", "osVersionNumber": "26.1"},
   "connectionProperties": {"transportType": "wired"}}
]}}
JSON
STUB
    run bash -c "printf 'bbbb\n' | '$XCB' select device"
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *$'1) QA iPhone — iPhone 15 (iOS 26.1) [AAAA]\n  2) QA iPhone — iPhone 15 (iOS 26.1) [BBBB]'* ]]
    grep -q 'DEVICE_ID="00008101-BBBB"' .xcbrc
    grep -q 'DEVICE_NAME="QA iPhone"' .xcbrc
}

@test "select destination keeps the previous destination when the device pick is cancelled" {
    echo 'DESTINATION_TYPE="simulator"' > .xcbrc
    run bash -c "printf '2\nwatch\n' | '$XCB' select destination"
    [ "$status" -eq 1 ]
    grep -q 'DESTINATION_TYPE="simulator"' .xcbrc
}

@test "select destination saves device after a device is picked" {
    echo 'DESTINATION_TYPE="simulator"' > .xcbrc
    run bash -c "printf '2\n1\n' | '$XCB' select destination"
    [ "$status" -eq 0 ]
    grep -q 'DESTINATION_TYPE="device"' .xcbrc
    grep -q 'DEVICE_ID="UDID-1"' .xcbrc
}
