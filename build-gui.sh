#!/bin/bash
set -e
cd "$(dirname "$0")"

APP="AutoClickerGUI.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"

swiftc -module-cache-path .swift-module-cache -O \
  AutoClickerCore.swift \
  ContentView.swift \
  AutoClickerGUIApp.swift \
  -o "$APP/Contents/MacOS/AutoClickerGUI"

codesign --force --deep --sign - "$APP"
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

echo "已生成: $(pwd)/$APP"
