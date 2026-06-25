#!/bin/bash
# Build and install the Caltrain menu bar app with optional login auto-start
set -euo pipefail
cd "$(dirname "$0")"

INSTALL_DIR="$HOME/.local/bin"
PLIST="$HOME/Library/LaunchAgents/com.caltrain.menubar.plist"

echo "Building..."
swiftc -framework AppKit -O main.swift -o caltrain-menubar

echo "Installing to $INSTALL_DIR..."
mkdir -p "$INSTALL_DIR"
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

echo ""
echo "Done! Run with: $INSTALL_DIR/caltrain-menubar &"
echo "Uninstall: rm $INSTALL_DIR/caltrain-menubar $PLIST 2>/dev/null"
