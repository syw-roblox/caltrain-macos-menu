# Caltrain macOS Menu Bar

A lightweight macOS menu bar app showing Caltrain departures, live estimates, and delays for your stations.

<img width="1384" height="1902" alt="Screenshot 2026-07-21 at 12 32 16 PM-edited" src="https://github.com/user-attachments/assets/ec44a149-0f2f-45a5-be7c-45621f48adc6" />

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
| Click departure time | Toggle the menu bar display between northbound ↑ and southbound ↓ |
| Click station name | Open the station menu |
| Hover over a station | Open its northbound and southbound schedules |
| Choose `Select Station` | Show that station in the menu bar |
| Choose `Set as Home` or `Set as Office` | Add or update a quick station shortcut |
| Choose `Home` or `Office` | Switch directly to that station |
| Choose `Quit` | Close the app |

Each station schedule shows all remaining incoming trains and the three most recent departed trains in each direction. Baby Bullet train numbers are red, Limited train numbers are blue, and delays are shown in red.

## API

Uses [api.caltrain.app](https://api.caltrain.app):

- `/v1/caltrain/schedule?date=YYYY-M-D`: full-day schedule
- `/v1/caltrain/trains/active`: real-time train positions and delays

Data refreshes every 60 seconds.

## Build from source

```bash
swiftc -framework AppKit -O main.swift -o caltrain-menubar
```

Single file, no dependencies beyond AppKit and Foundation.
