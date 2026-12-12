#!/bin/bash
# Self-check for the Scroll snap stitching (Sources/Sidesnap/Stitch.swift).
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)/check_stitch
swiftc -Onone -swift-version 5 Sources/Sidesnap/Stitch.swift tools/check/main.swift -o "$OUT"
"$OUT"
