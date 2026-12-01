#!/bin/bash
# Sets up (or removes) the background job that keeps Melo installed on the
# iPhone. It runs scripts/auto-reinstall.sh at login and every hour.
#
# macOS doesn't let background jobs read ~/Downloads, so the script is
# wrapped in a tiny app ("Melo Auto Install") that launchd opens. Allow that
# app to access the Downloads folder once when macOS asks.
#
#   scripts/install-auto-reinstall.sh             # turn on
#   scripts/install-auto-reinstall.sh --uninstall # turn off
set -euo pipefail

LABEL="com.melo.auto-reinstall"
APP="$HOME/Applications/Melo Auto Install.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
SCRIPT="$(cd "$(dirname "$0")" && pwd)/auto-reinstall.sh"
STATE="$HOME/Library/Application Support/MeloAutoInstall"
CONFIG="$HOME/.config/melo/auto-install.env"

if [ "${1:-}" = "--uninstall" ]; then
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  rm -f "$PLIST"
  rm -rf "$APP"
  echo "Melo auto-reinstall turned off."
  exit 0
fi

if [ ! -f "$CONFIG" ]; then
  mkdir -p "$(dirname "$CONFIG")"
  cat > "$CONFIG" <<'EOF'
# Private settings for scripts/auto-reinstall.sh (not in the repo).
MELO_UDID=
MELO_TEAM=
MELO_REINSTALL_DAYS=6
EOF
  echo "Fill in $CONFIG, then run this again."
  exit 1
fi

# shellcheck source=/dev/null
source "$CONFIG"
chmod +x "$SCRIPT"
mkdir -p "$HOME/Library/LaunchAgents" "$STATE" "$HOME/Applications"

# Background-only wrapper app; errors are logged by the script itself.
rm -rf "$APP"
osacompile -o "$APP" -e "on run
  try
    do shell script \"/bin/bash \" & quoted form of \"$SCRIPT\"
  end try
end run"
plutil -replace LSUIElement -bool true "$APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$LABEL" "$APP/Contents/Info.plist"
codesign --force --deep -s - "$APP" 2>/dev/null
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/usr/bin/open</string><string>-g</string><string>-j</string><string>$APP</string></array>
  <key>RunAtLoad</key><true/>
  <key>StartInterval</key><integer>3600</integer>
  <key>StandardOutPath</key><string>$STATE/launchd.log</string>
  <key>StandardErrorPath</key><string>$STATE/launchd.log</string>
</dict>
</plist>
EOF
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Melo auto-reinstall is on: checks at login and every hour, reinstalls every ${MELO_REINSTALL_DAYS:-6} days."
