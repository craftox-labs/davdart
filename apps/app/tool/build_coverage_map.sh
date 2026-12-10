#!/bin/sh
# Records which lib/ files each test file executes: build/covmap/<test>.files
# Used by tool/affected_tests.sh. Slow (~12 min, parallel); rerun when the map is stale (nightly or after big refactors).
cd "$(dirname "$0")/.." || exit 1
rm -rf build/covmap && mkdir -p build/covmap
find test -name '*_test.dart' -not -path 'test/perf/*' | sort | xargs -P 8 -I{} sh -c '
  f={}; n=$(echo "$f" | tr / _)
  timeout 400 flutter test --coverage --coverage-path "build/covmap/$n.lcov" "$f" >/dev/null 2>&1
  awk -F: "/^SF:/{f=\$2} /^DA:/{split(\$2,a,\",\"); if (a[2]>0) h[f]=1} END{for(k in h) print k}" "build/covmap/$n.lcov" 2>/dev/null | sort -u > "build/covmap/$n.files"
  rm -f "build/covmap/$n.lcov"
  echo "$f" > "build/covmap/$n.test"
'
echo "map built: $(ls build/covmap/*.files | wc -l) test files"
