# Caltrain macOS Menu Bar

A lightweight macOS menu bar app showing the next Caltrain departure from your station.

- Displays next train time with color-coded pill (red = Bullet, teal = Limited)
- Click the time to toggle between northbound (↑) and southbound (↓)
- Click the station name to switch stations via dropdown
- Uses real-time data from the active trains API to account for delays
- Remembers your station selection across restarts
- Automatically kills previous instances on launch

## Requirements

- macOS (tested on macOS 15+)
- Xcode Command Line Tools (`xcode-select --install`)

## Quick Start

```bash
git clone https://github.com/syw-roblox/caltrain-macos-menu.git
cd caltrain-macos-menu
bash build.sh
./caltrain-menubar &
```

## Install (start on login)

```bash
bash install.sh
```

This compiles the binary, copies it to `~/.local/bin/`, and optionally creates a LaunchAgent so it starts automatically on login.

## Usage

| Action | Result |
|--------|--------|
| Left-click time | Toggle northbound ↑ / southbound ↓ |
| Click station name | Open station selector dropdown |
| Quit | Right-click station → Quit (or `Cmd+Q` in dropdown) |

## API

Uses [api.caltrain.app](https://api.caltrain.app):
- `/v1/caltrain/schedule?date=YYYY-M-DD` — full day schedule
- `/v1/caltrain/trains/active` — real-time train positions and delays

Data refreshes every 60 seconds.

## Build from source

```bash
swiftc -framework AppKit -O main.swift -o caltrain-menubar
```

Single file, no dependencies beyond AppKit and Foundation.
