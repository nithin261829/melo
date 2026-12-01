#!/bin/bash
# Re-signs and reinstalls Melo on the iPhone before the free Apple ID's
# 7-day signing runs out. A LaunchAgent (scripts/install-auto-reinstall.sh)
# runs this every hour and at login; it only does work when the last
# successful install is MELO_REINSTALL_DAYS (default 6) or more days old,
# so if the Mac was closed for a while it catches up the next time it's on.
#
#   scripts/auto-reinstall.sh           # reinstall only if due
#   scripts/auto-reinstall.sh --force   # reinstall now
#
# Private settings live outside the repo in ~/.config/melo/auto-install.env:
#   MELO_UDID=<hardware UDID from `xcrun xctrace list devices`>
#   MELO_TEAM=<Apple team ID>
set -uo pipefail

export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

REPO="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="$HOME/.config/melo/auto-install.env"
STATE="$HOME/Library/Application Support/MeloAutoInstall"
STAMP="$STATE/last-install"
LOG="$STATE/auto-reinstall.log"
BUNDLE_ID="com.dathu.melo"
mkdir -p "$STATE"
touch "$STATE/last-check"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; }
notify() { osascript -e "display notification \"$2\" with title \"$1\"" >/dev/null 2>&1 || true; }

# One run at a time; the build can outlast the hourly trigger.
if ! mkdir "$STATE/lock" 2>/dev/null; then
  if [ -n "$(find "$STATE/lock" -maxdepth 0 -mmin +120 2>/dev/null)" ]; then
    rmdir "$STATE/lock" && mkdir "$STATE/lock" || exit 0
  else
    exit 0
  fi
fi
trap 'rmdir "$STATE/lock" 2>/dev/null' EXIT

[ -f "$CONFIG" ] || { log "missing $CONFIG"; notify "Melo auto-install" "Missing $CONFIG"; exit 1; }
# shellcheck source=/dev/null
source "$CONFIG"
: "${MELO_UDID:?set MELO_UDID in $CONFIG}"
: "${MELO_TEAM:?set MELO_TEAM in $CONFIG}"
DAYS="${MELO_REINSTALL_DAYS:-6}"

if [ "${1:-}" != "--force" ] && [ -f "$STAMP" ]; then
  age_days=$(( ( $(date +%s) - $(stat -f %m "$STAMP") ) / 86400 ))
  if [ "$age_days" -lt "$DAYS" ]; then
    exit 0
  fi
fi

# Is the phone reachable (USB, or same Wi-Fi)? If not, try again next hour.
if ! xcrun devicectl device info details --device "$MELO_UDID" --timeout 30 >/dev/null 2>&1; then
  log "phone not reachable; will retry"
  # Remind at most once a day so an away-from-home week isn't noisy.
  if [ -z "$(find "$STATE/reminded" -mmin -1440 2>/dev/null)" ]; then
    notify "Melo needs a reinstall" "Connect your iPhone (cable or same Wi-Fi) and unlock it."
    touch "$STATE/reminded"
  fi
  exit 0
fi

log "starting reinstall"
notify "Melo" "Reinstalling on your iPhone. Keep it unlocked."

# Drop the cached development profile for Melo so Xcode requests a new one;
# otherwise a still-valid old profile is re-embedded and the expiry date
# doesn't move.
PROFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
for p in "$PROFILES"/*.mobileprovision; do
  [ -f "$p" ] || continue
  app_id=$(security cms -D -i "$p" 2>/dev/null \
    | plutil -extract Entitlements.application-identifier raw -o - - 2>/dev/null)
  case "$app_id" in *".$BUNDLE_ID") rm -f "$p" && log "removed old profile $(basename "$p")" ;; esac
done

cd "$REPO/ios" || exit 1
if ! xcodebuild -workspace Melo.xcworkspace -scheme Melo -configuration Release \
      -destination 'generic/platform=iOS' -derivedDataPath build/dd \
      -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
      DEVELOPMENT_TEAM="$MELO_TEAM" build >> "$LOG" 2>&1; then
  log "build failed"
  notify "Melo auto-install failed" "Build failed. See $LOG"
  exit 1
fi

APP="$REPO/ios/build/dd/Build/Products/Release-iphoneos/Melo.app"
if ! xcrun devicectl device install app --device "$MELO_UDID" "$APP" >> "$LOG" 2>&1; then
  log "install failed"
  notify "Melo auto-install failed" "Install failed. Unlock the iPhone; it will retry within an hour."
  exit 1
fi

touch "$STAMP"
rm -f "$STATE/reminded"
log "installed; signing valid until $(date -v+7d '+%a %b %-d')"
notify "Melo reinstalled ✅" "Good for 7 more days (until $(date -v+7d '+%a %b %-d'))."
