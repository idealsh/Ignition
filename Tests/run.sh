#!/bin/sh
# Compile the app's non-UI logic with Tests/main.swift and run the checks.
# shortcut: plain asserts instead of an XCTest target, which needs XcodeGen or
# hand-edited project files; move to XCTest when the checks outgrow one file.
set -e
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
swiftc -swift-version 6 -o "$out/selfcheck" \
    Ignition/Models/LaunchAgent.swift \
    Ignition/Models/AgentTemplate.swift \
    Ignition/Services/PlistWriteService.swift \
    Ignition/Services/LaunchDService.swift \
    Tests/main.swift
"$out/selfcheck"
