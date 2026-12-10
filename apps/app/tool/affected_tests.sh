#!/bin/sh
# Runs the fast core plus every test file whose coverage touches a lib/ file changed vs main (or given as args).
# Usage: tool/affected_tests.sh [lib/ui/foo.dart ...]   (no args: git diff main + uncommitted)
cd "$(dirname "$0")/.." || exit 1
if [ ! -d build/covmap ]; then echo "no coverage map: run tool/build_coverage_map.sh first (full tool/fast_tests.sh + touched files meanwhile)"; exit 2; fi
if [ $# -gt 0 ]; then changed="$*"; else
  changed=$( (git diff --name-only main...HEAD; git diff --name-only; git ls-files -o --exclude-standard) | grep '^apps/app/lib/' | sed 's|^apps/app/||' | sort -u)
fi
[ -z "$changed" ] && { echo "no lib changes"; exec tool/fast_tests.sh; }
sel=""
for t in build/covmap/*.files; do
  # unmapped (empty map, e.g. hung or failed under coverage): always run
  [ -s "$t" ] || { sel="$sel $(cat "${t%.files}.test")"; continue; }
  for c in $changed; do
    if grep -qx "$c" "$t" 2>/dev/null || grep -qx "$PWD/$c" "$t" 2>/dev/null; then sel="$sel $(cat "${t%.files}.test")"; break; fi
  done
done
# changed test files run too
tests=$( (git diff --name-only main...HEAD; git diff --name-only; git ls-files -o --exclude-standard) | grep '^apps/app/test/.*_test.dart$' | sed 's|^apps/app/||' | sort -u)
sel=$(printf '%s\n' $sel $tests | sort -u | tr '\n' ' ')
echo "changed: $changed"; echo "affected test files: $(echo $sel | wc -w)"
exec tool/fast_tests.sh $sel
