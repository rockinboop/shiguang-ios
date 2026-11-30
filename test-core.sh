#!/bin/sh
set -eu
cd "$(dirname "$0")"
task_test_dir=$(mktemp -d "${TMPDIR:-/tmp}/shiguang-tests.XXXXXX")
trap 'rm -rf "$task_test_dir"' EXIT
swiftc -module-cache-path "$task_test_dir/cache" Shiguang/Core/ReviewLedger.swift Shiguang/Core/SwipeTrajectory.swift Tests/ReviewLedgerTests.swift -o "$task_test_dir/tests"
"$task_test_dir/tests"
