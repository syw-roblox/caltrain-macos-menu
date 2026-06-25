#!/bin/bash
# Compile the Caltrain menu bar app
set -euo pipefail
cd "$(dirname "$0")"
swiftc -framework AppKit -O main.swift -o caltrain-menubar
echo "Built: ./caltrain-menubar"
echo "Run with: ./caltrain-menubar &"
