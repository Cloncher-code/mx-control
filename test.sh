#!/bin/sh
set -eu
cd "$(dirname "$0")"
dir=$(mktemp -d)
trap 'rm -rf -- "$dir"' EXIT
source_list='Sources/Settings.swift Sources/Finish.swift Sources/HIDWire.swift Sources/Interaction.swift Sources/Gesture.swift Sources/DesktopShortcuts.swift Sources/Battery.swift Sources/DPI.swift Sources/Permissions.swift Sources/Maintenance.swift Sources/InputDemand.swift Sources/MagSpeed.swift Sources/OfflinePreferences.swift Sources/HardwareSession.swift'
test_list='Tests/Core.swift Tests/InteractionTests.swift Tests/StateTests.swift Tests/RuntimeTests.swift Tests/MagSpeedTests.swift Tests/OfflinePreferencesTests.swift Tests/HardwareSessionTests.swift'
swiftc -frontend -parse Sources/*.swift Tests/Probe.swift
profile=
if [ -n "${MX_COVERAGE_DIR:-}" ]; then profile="-profile-generate -profile-coverage-mapping"; fi
# Use the host architecture here; build.sh targets arm64-apple-macosx14.0.
swiftc -swift-version 5 -warnings-as-errors -module-cache-path "$dir/module-cache" $profile \
    $source_list $test_list -o "$dir/core"
if [ -n "$profile" ]; then
    mkdir -p "$MX_COVERAGE_DIR"
    LLVM_PROFILE_FILE="$MX_COVERAGE_DIR/core.profraw" "$dir/core"
    llvm-profdata merge -sparse "$MX_COVERAGE_DIR/core.profraw" -o "$MX_COVERAGE_DIR/core.profdata"
    llvm-cov report "$dir/core" -instr-profile="$MX_COVERAGE_DIR/core.profdata" $source_list \
        | tee "$MX_COVERAGE_DIR/coverage.txt"
else
    "$dir/core"
fi
if [ "$(uname -s)" = Darwin ]; then
    swiftc -swift-version 5 -warnings-as-errors -module-cache-path "$dir/module-cache" \
        Sources/LoginAtStartup.swift Tests/LoginAtStartupTests.swift -o "$dir/login-policy"
    "$dir/login-policy"
fi
