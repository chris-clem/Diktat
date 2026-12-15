#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
plutil -lint scripts/Info.plist
bash -n scripts/build.sh
bash -n scripts/dmg.sh
xcrun swift-format lint --strict -r Sources Tests Package.swift scripts/icon.swift
swift test
