# Caltrain macOS Menu Bar

A lightweight macOS menu bar app showing the next Caltrain departure from your station.


## Requirements

- macOS (tested on macOS 15+)
- Xcode Command Line Tools (`xcode-select --install`)

## Quick Start

```bash
git clone https://github.com/syw-roblox/caltrain-macos-menu.git
cd caltrain-macos-menu
bash install.sh
```

## Install

```bash
bash install.sh
```

This builds the binary (only if needed), copies it to `~/.local/bin/`, starts it, and optionally creates a LaunchAgent so it starts on login.

- `./install.sh --rebuild` forces a fresh build.
- `./install.sh --uninstall` stops the app and removes the binary and LaunchAgent.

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
