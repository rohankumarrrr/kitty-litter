#!/bin/zsh -f
set -euo pipefail
setopt no_bg_nice
cd "${0:A:h}/.."

slow=(
  "ShadesCoreTests.CarryOnModelTests ShadesTests.ScreenBoundaryTests"
  "ShadesTests.PhonePairingModelTests ShadesTests.PhoneStreamModelTests ShadesTests.PassedUpTests ShadesT3Tests.T3Wave4SendTests ShadesT3Tests.ServerUploadTests"
)

swift build --build-tests
bundle="$(swift build --show-bin-path)/shadesPackageTests.xctest"
logs="$(mktemp -d "${TMPDIR:-/tmp}/shades-tests.XXXXXX")"
trap 'rm -rf "$logs"' EXIT

swift test list --skip-build | grep -E '^[A-Za-z0-9_]+\.[A-Za-z0-9_]+/' > "$logs/tests"
expected=$(wc -l < "$logs/tests" | tr -d ' ')
classes=(${(f)"$(cut -d/ -f1 "$logs/tests" | sort -u)"})
named=(${=slow})
rest=(${classes:|named})
parts=("${(@)slow}" "${(j: :)rest}")

run_part() {
  xcrun xctest -XCTest "${(j:,:)${=parts[$1]}}" "$bundle" 2>&1 | tee "$logs/$1" | sed -l "s/^/[$1] /"
}

running=()
for part in {1..$#parts}; do
  run_part $part &
  running+=($!)
done

failed=()
for part in {1..$#parts}; do
  wait $running[$part] || failed+=($part)
done

ran=0
for part in {1..$#parts}; do
  count=$(grep -Eo 'Executed [0-9]+ test' "$logs/$part" | tail -1 | tr -dc 0-9 || true)
  ran=$((ran + ${count:-0}))
done

for part in $failed; do
  print "Part $part failed:"
  grep -E ': error: |Fatal error|Test Case .* failed' "$logs/$part" || tail -40 "$logs/$part"
done
print "Ran $ran of $expected tests in $#parts parts."
(( ${#failed} == 0 )) && [[ $ran == $expected ]]
