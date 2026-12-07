#!/usr/bin/env bash
# Build the Light Phone app (an Android APK) and, if asked, install it over USB.
#
#   scripts/build_apk.sh                 build the capture app
#   scripts/build_apk.sh --spike         build the phone test app instead (src/spike.py)
#   add --install to either              install it on the phone plugged in by USB
#
# Needs uv, a Java 17 JDK and the Android SDK command-line tools; `flet build` fetches
# Flutter itself the first time, which takes a while. The phone needs USB debugging on
# (the same setting you used to sideload before); `adb devices` should list it.
set -euo pipefail
cd "$(dirname "$0")/.."

module=main
install=false
for argument in "$@"; do
  case "$argument" in
    --spike) module=spike ;;
    --install) install=true ;;
    *) echo "unknown option: $argument" >&2; exit 2 ;;
  esac
done

# The Light Phone 3 is a 64-bit ARM phone, so one architecture keeps the APK small.
uv run flet build apk --module-name "$module" --arch arm64-v8a --yes

apk=$(ls -t build/apk/*.apk | head -n 1)
echo "Built $apk"

if "$install"; then
  adb install -r "$apk"
  echo "Installed. Open Journal on the phone."
  if [ "$module" = spike ]; then
    echo "Read the results here with:"
    echo "    adb logcat -d | grep journal-spike"
  fi
fi
