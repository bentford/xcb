#!/usr/bin/env bats

setup() {
    load test_helper
    setup
}

teardown() {
    teardown
}

@test "trace --dry-run attaches to the running app until Ctrl+C" {
    run "$XCB" trace "${STD_ARGS[@]}" --dry-run
    assert_success
    local out
    out=$(echo "$output" | strip_ansi)
    [[ "$out" == *'xcrun xctrace record \'* ]]
    [[ "$out" == *"--template 'Time Profiler'"* ]]
    [[ "$out" == *'--device "TEST-SIM-UUID-1234"'* ]]
    [[ "$out" == *'--no-prompt'* ]]
    [[ "$out" == *'--output "/tmp/xcb-traces/TestScheme-'*'.trace"'* ]]
    [[ "$out" == *'--attach <app-name>'* ]]
    [[ "$out" != *'--time-limit'* ]]
}

@test "trace --dry-run --from-launch --duration launches the app with a time limit" {
    run "$XCB" trace "${STD_ARGS[@]}" --from-launch --duration 10s --dry-run
    assert_success
    local out
    out=$(echo "$output" | strip_ansi)
    [[ "$out" == *'--time-limit 10s'* ]]
    [[ "$out" == *'--launch -- <app-path>'* ]]
    [[ "$out" != *'--attach'* ]]
}

@test "trace --duration with no unit means seconds" {
    run "$XCB" trace "${STD_ARGS[@]}" --duration 15 --dry-run
    assert_success
    [[ "$output" == *'--time-limit 15s'* ]]
}

@test "trace rejects a bad --duration" {
    run "$XCB" trace "${STD_ARGS[@]}" --duration soon --dry-run
    [[ "$status" -eq 1 ]]
    [[ "$output" == *'--duration must be a number with ms, s, m or h'* ]]
}

@test "trace rejects a bad --top" {
    run "$XCB" trace "${STD_ARGS[@]}" --top 0 --dry-run
    [[ "$status" -eq 1 ]]
    [[ "$output" == *'--top must be a positive number'* ]]
}

@test "trace only supports simulators" {
    run "$XCB" trace "${STD_DEVICE_ARGS[@]}" --dry-run
    [[ "$status" -eq 1 ]]
    [[ "$output" == *'trace only supports simulators for now'* ]]
}

@test "trace requires a scheme" {
    run "$XCB" trace -w Test.xcworkspace --simulator-id "TEST-SIM-UUID-1234" --dry-run
    [[ "$status" -eq 1 ]]
    [[ "$output" == *'Scheme is required'* ]]
}

@test "trace flags only work with trace" {
    run "$XCB" build "${STD_ARGS[@]}" --json --dry-run
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"--json only works with 'trace' and 'trace report'"* ]]

    run "$XCB" trace report --from-launch
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"--from-launch only works with 'trace'"* ]]
}

@test "trace report fails for a missing trace" {
    run "$XCB" trace report "$TEST_DIR/nope.trace"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"No trace at $TEST_DIR/nope.trace"* ]]
}

@test "trace report --dry-run shows the export commands" {
    mkdir "$TEST_DIR/my.trace"
    run "$XCB" trace report "$TEST_DIR/my.trace" --dry-run
    assert_success
    local out
    out=$(echo "$output" | strip_ansi)
    [[ "$out" == *"xcrun xctrace export"*"--toc"* ]]
    [[ "$out" == *"table[@schema=\"time-profile\"]"* ]]
}

@test "trace report without a path fails when no trace matches the scheme" {
    run "$XCB" trace report -s "NoSuchScheme-$RANDOM$RANDOM"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *'No traces found in /tmp/xcb-traces for NoSuchScheme-'* ]]
}

assert_success() {
    if [[ "$status" -ne 0 ]]; then
        echo "Expected exit 0, got $status"
        echo "Output: $output"
        return 1
    fi
}
