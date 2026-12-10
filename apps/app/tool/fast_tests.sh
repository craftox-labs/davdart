#!/bin/sh
# Fast core: test files with no widget tests (pure logic, state, stores, rules, design_rules).
# Day-to-day: tool/fast_tests.sh, plus the touched widget files: tool/fast_tests.sh test/foo_test.dart
# Full suite (slow, ~8 min) only before a push.
cd "$(dirname "$0")/.." || exit 1
files=$(grep -L 'testWidgets' $(find test -name '*_test.dart' -not -path 'test/perf/*') | sort)
exec flutter test "$@" $files
