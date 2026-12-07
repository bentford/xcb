#!/usr/bin/env bats
# `select simulator` with piped input (line mode): sorting, picking by number or name

load test_helper

setup() {
    TEST_DIR="$(mktemp -d)"
    cd "$TEST_DIR"
    # Stub xcrun so `simctl list devices available` returns a fixed, unsorted list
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
    iPhone 17 (44444444-4444-4444-4444-444444444444) (Booted)
LIST
STUB
    chmod +x "$BIN_DIR/xcrun"
    export PATH="$BIN_DIR:$PATH"
}

@test "select simulator lists newest iOS first, then by name" {
    run bash -c "printf '1\n' | '$XCB' select simulator"
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *$'1) iPad Air (iOS 26.2)\n  2) iPhone 17 (iOS 26.2)\n  3) iPhone 17 Pro (iOS 26.2)\n  4) iPhone 16 (iOS 18.0)'* ]]
}

@test "select simulator picks by number" {
    run bash -c "printf '3\n' | '$XCB' select simulator"
    [ "$status" -eq 0 ]
    grep -q 'SIMULATOR_ID="22222222-2222-2222-2222-222222222222"' .xcbrc
    grep -q 'SIMULATOR_NAME="iPhone 17 Pro"' .xcbrc
}

@test "select simulator picks a unique name match" {
    run bash -c "printf 'ipad\n' | '$XCB' select simulator"
    [ "$status" -eq 0 ]
    grep -q 'SIMULATOR_ID="33333333-3333-3333-3333-333333333333"' .xcbrc
}

@test "select simulator narrows the list when several names match" {
    run bash -c "printf 'iphone 17\n2\n' | '$XCB' select simulator"
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *"Simulators matching 'iphone 17':"$'\n  2) iPhone 17 (iOS 26.2)\n  3) iPhone 17 Pro (iOS 26.2)'* ]]
    grep -q 'SIMULATOR_ID="44444444-4444-4444-4444-444444444444"' .xcbrc
}

@test "select simulator asks again when nothing matches" {
    run bash -c "printf 'watch\n4\n' | '$XCB' select simulator"
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *"No simulator matches 'watch'"* ]]
    grep -q 'SIMULATOR_ID="11111111-1111-1111-1111-111111111111"' .xcbrc
}

@test "select simulator marks the current simulator" {
    echo 'SIMULATOR_ID="44444444-4444-4444-4444-444444444444"' > .xcbrc
    run bash -c "printf '2\n' | '$XCB' select simulator"
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *'2) iPhone 17 (iOS 26.2) (current)'* ]]
    grep -q 'SIMULATOR_ID="44444444-4444-4444-4444-444444444444"' .xcbrc
}

@test "select simulator exits 1 on end of input" {
    run bash -c "printf 'watch\n' | '$XCB' select simulator"
    [ "$status" -eq 1 ]
    [[ "$output" == *'Invalid selection'* ]]
    [ ! -f .xcbrc ] || ! grep -q SIMULATOR_ID .xcbrc
}

@test "select simulator shows the list again on a blank line, even with one simulator" {
    printf '#!/bin/bash\nprintf -- "-- iOS 26.2 --\\n    iPhone 17 (44444444-4444-4444-4444-444444444444) (Shutdown)\\n"\n' > "$BIN_DIR/xcrun"
    run bash -c "printf '\n' | '$XCB' select simulator"
    [ "$status" -eq 1 ]
    [ ! -f .xcbrc ] || ! grep -q SIMULATOR_ID .xcbrc
}

# 17 simulators: iPhone 17 and iPhone 17 Pro on iOS 26.2 sort first (rows 1-2), then
# 15 iPads on iOS 18.0, so row 17 is an iPad while "17" is also in the iPhone names
many_simulators_stub() {
    {
        echo '#!/bin/bash'
        echo "echo '-- iOS 26.2 --'"
        echo "echo '    iPhone 17 (17171717-0000-0000-0000-000000000001) (Shutdown)'"
        echo "echo '    iPhone 17 Pro (17171717-0000-0000-0000-000000000002) (Shutdown)'"
        echo "echo '-- iOS 18.0 --'"
        local letters=(A B C D E F G H I J K L M N O)
        for i in "${!letters[@]}"; do
            printf "echo '    iPad %s (AAAAAAAA-0000-0000-0000-%012d) (Shutdown)'\n" "${letters[$i]}" "$i"
        done
    } > "$BIN_DIR/xcrun"
}

@test "select simulator asks again when a number is also in a name" {
    many_simulators_stub
    run bash -c "printf '17\n1\n' | '$XCB' select simulator"
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *"'17' is row 17 and also part of a name"* ]]
    grep -q 'SIMULATOR_ID="17171717-0000-0000-0000-000000000001"' .xcbrc
}

@test "select simulator picks the row for #number" {
    many_simulators_stub
    run bash -c "printf '#17\n' | '$XCB' select simulator"
    [ "$status" -eq 0 ]
    grep -q 'SIMULATOR_NAME="iPad O"' .xcbrc
}

@test "select simulator tells identical simulators apart by the end of their UDID" {
    printf '#!/bin/bash\nprintf -- "-- iOS 26.2 --\\n    iPhone 17 (BBBBBBBB-0000-0000-0000-00000000BBBB) (Shutdown)\\n    iPhone 17 (AAAAAAAA-0000-0000-0000-00000000AAAA) (Shutdown)\\n"\n' > "$BIN_DIR/xcrun"
    run bash -c "printf 'bbbb\n' | '$XCB' select simulator"
    out="$(echo "$output" | strip_ansi)"
    [ "$status" -eq 0 ]
    [[ "$out" == *$'1) iPhone 17 (iOS 26.2) [AAAA]\n  2) iPhone 17 (iOS 26.2) [BBBB]'* ]]
    grep -q 'SIMULATOR_ID="BBBBBBBB-0000-0000-0000-00000000BBBB"' .xcbrc
    grep -q 'SIMULATOR_NAME="iPhone 17"' .xcbrc
}

@test "select destination keeps the previous destination when the simulator pick is cancelled" {
    echo 'DESTINATION_TYPE="device"' > .xcbrc
    run bash -c "printf '1\nwatch\n' | '$XCB' select destination"
    [ "$status" -eq 1 ]
    grep -q 'DESTINATION_TYPE="device"' .xcbrc
}
