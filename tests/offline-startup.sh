#!/usr/bin/env bash
set -euo pipefail

apk=$1
package=io.github.arustacean.sole.smoke

wait_until() {
  local label=$1
  shift
  for (( attempt=0; attempt<180; attempt++ )); do
    if "$@" >/dev/null 2>&1; then return 0; fi
    sleep 2
  done
  echo "Timed out waiting for $label" >&2
  adb logcat -d -t 400
  return 1
}

adb shell cmd connectivity airplane-mode enable
adb shell svc wifi disable
adb shell svc data disable
test "$(adb shell settings get global airplane_mode_on | tr -d '\r')" = 1
adb install "$apk"
adb shell am start -W -n "$package/com.termux.app.TermuxActivity"
wait_until "bundled store registration" adb shell run-as "$package" test -L files/usr/nix/var/nix/profiles/nix-on-droid
adb shell -T "run-as $package sh -c 'cat > files/check-sole.sh'" < "$(dirname "$0")/device-check.sh"

# Run the probe through the app's own terminal session.
adb shell input text "/bin/sh%s../check-sole.sh"
adb shell input keyevent KEYCODE_ENTER
wait_until "Nix and flakes in the terminal" adb shell run-as "$package" test -f files/home/.sole-offline-ok

adb shell am force-stop "$package"
adb install -r "$apk"
adb shell am start -W -n "$package/com.termux.app.TermuxActivity"
adb shell run-as "$package" test -f files/home/.sole-offline-ok
