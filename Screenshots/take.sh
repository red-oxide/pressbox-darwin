#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Chris Palmer <chris@red-oxide.org>
# SPDX-License-Identifier: MPL-2.0
#
# Takes the website's iPhone screenshots (macOS, Xcode): runs the pressbox
# repo's demo server, then ScreenshotTests in an iPhone simulator, once in dark
# mode and once in light, and writes iphone-<name>-dark.png and
# iphone-<name>-light.png to OUT, ready for pressbox's site/static/screenshots/.
#
#   Screenshots/take.sh PRESSBOX_CHECKOUT [OUT]
set -euo pipefail

pressbox=$(cd "${1:?usage: $0 PRESSBOX_CHECKOUT [OUT]}" && pwd)
out=$(mkdir -p "${2:-screenshots}" && cd "${2:-screenshots}" && pwd)
# The test results, kept for looking into a failure (Xcode opens them).
results=$(mkdir -p "${RESULTS:-results}" && cd "${RESULTS:-results}" && pwd)
work=$(mktemp -d)
demo_pid=
cleanup() {
  [ -n "$demo_pid" ] && kill "$demo_pid" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

# The demo server, once it has fetched its feeds.
cargo build --quiet --manifest-path "$pressbox/Cargo.toml" -p pressboxd
python3 "$pressbox/demo/demo.py" "$pressbox/target/debug/pressboxd" >"$work/demo.log" 2>&1 &
demo_pid=$!
for _ in $(seq 120); do
  grep -q '^pressbox demo:' "$work/demo.log" && break
  kill -0 "$demo_pid" 2>/dev/null || { cat "$work/demo.log"; exit 1; }
  sleep 1
done
grep -q '^pressbox demo:' "$work/demo.log" || { cat "$work/demo.log"; echo "the demo server didn't start" >&2; exit 1; }

# A Pro iPhone if there is one: the size most people see on the site.
simulator=$(xcrun simctl list devices available --json | jq -r '
  [.devices[][] | select(.name | startswith("iPhone"))]
  | (map(select(.name | test("Pro$"))) + .)[0].udid')
echo "Simulator: $simulator"

xcodegen
xcodebuild build-for-testing -quiet \
  -project Pressbox.xcodeproj -scheme Screenshots \
  -destination "id=$simulator" -derivedDataPath "$work/build" \
  CODE_SIGNING_ALLOWED=NO

for appearance in dark light; do
  # Erased each time, so the app starts unpaired with nothing cached.
  xcrun simctl shutdown "$simulator" 2>/dev/null || true
  xcrun simctl erase "$simulator"
  xcrun simctl boot "$simulator"
  xcrun simctl bootstatus "$simulator" -b >/dev/null
  xcrun simctl ui "$simulator" appearance "$appearance"
  xcrun simctl status_bar "$simulator" override --time 9:41 \
    --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --operatorName '' \
    --batteryState charged --batteryLevel 100

  result="$results/$appearance.xcresult"
  rm -rf "$result"
  status=0
  xcodebuild test-without-building \
    -project Pressbox.xcodeproj -scheme Screenshots \
    -destination "id=$simulator" -derivedDataPath "$work/build" \
    -resultBundlePath "$result" \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 300 \
    || status=$?
  if [ "$status" -ne 0 ]; then
    # What the test attached on failure, beside the result bundle.
    xcrun xcresulttool export attachments --path "$result" --output-path "$results/$appearance" || true
    echo "the screenshot test failed in $appearance mode; see $results" >&2
    exit "$status"
  fi

  xcrun xcresulttool export attachments --path "$result" --output-path "$work/$appearance"
  # The manifest maps each exported file to the attachment's name, which
  # Xcode suffixes with _<n>_<UUID>.
  jq -r '.[].attachments[] | [.exportedFileName, .suggestedHumanReadableName] | @tsv' \
    "$work/$appearance/manifest.json" |
    while IFS=$'\t' read -r file name; do
      name=${name%%_*}
      name=${name%.png}
      case "$name" in iphone-*) cp "$work/$appearance/$file" "$out/$name-$appearance.png" ;; esac
    done
done

if command -v oxipng >/dev/null; then
  oxipng --quiet -o max --strip safe "$out"/*.png
fi
ls -l "$out"
