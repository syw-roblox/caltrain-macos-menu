#!/bin/bash
# Build and install the Caltrain menu bar app with optional login auto-start
set -euo pipefail
cd "$(dirname "$0")"

INSTALL_DIR="$HOME/.local/bin"
PLIST="$HOME/Library/LaunchAgents/com.caltrain.menubar.plist"

if [[ "${1:-}" == "--uninstall" ]]; then
  launchctl unload "$PLIST" 2>/dev/null || true
  pkill -f "$INSTALL_DIR/caltrain-menubar" 2>/dev/null || true
  rm -f "$INSTALL_DIR/caltrain-menubar" "$PLIST"
  echo "Uninstalled."
  exit 0
fi

if [[ "${1:-}" == "--rebuild" ]]; then
  rm -f caltrain-menubar
fi

if [[ -x caltrain-menubar && caltrain-menubar -nt main.swift ]]; then
  echo "Already built (pass --rebuild to force)."
else
  echo "Building..."
  swiftc -framework AppKit -O main.swift -o caltrain-menubar
fi

echo "Installing to $INSTALL_DIR..."
mkdir -p "$INSTALL_DIR"

# Stop the running instance before replacing it so the live process is the new build.
pkill -f caltrain-menubar 2>/dev/null || true
sleep 1

cp caltrain-menubar "$INSTALL_DIR/"

read -p "Start on login? [y/N] " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]]; then
  cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.caltrain.menubar</string>
    <key>ProgramArguments</key>
    <array>
        <string>$INSTALL_DIR/caltrain-menubar</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <false/>
</dict>
</plist>
EOF
  echo "LaunchAgent installed. Will start on next login."
  echo "To start now: launchctl load $PLIST"
fi

echo "Starting..."
"$INSTALL_DIR/caltrain-menubar" &
disown

echo ""
echo "Done! Uninstall with: ./install.sh --uninstall"
