#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP="AutoClickerGUI.app"
SIGNING_IDENTITY="${SIGNING_IDENTITY:-}"
ENABLE_HARDENED_RUNTIME="${ENABLE_HARDENED_RUNTIME:-0}"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"

swiftc -module-cache-path .swift-module-cache -O \
  AutoClickerCore.swift \
  GUIHotKeyController.swift \
  ContentView.swift \
  AutoClickerGUIApp.swift \
  -o "$APP/Contents/MacOS/AutoClickerGUI"

if [[ -n "$SIGNING_IDENTITY" ]]; then
  echo "使用稳定签名: $SIGNING_IDENTITY"

  SIGN_ARGS=(--force --deep --sign "$SIGNING_IDENTITY")
  if [[ "$ENABLE_HARDENED_RUNTIME" == "1" ]]; then
    SIGN_ARGS+=(--options runtime --timestamp)
  fi

  codesign "${SIGN_ARGS[@]}" "$APP"
else
  echo "未设置 SIGNING_IDENTITY，使用 ad-hoc 签名。"
  echo "ad-hoc 签名每次重建后可能需要在系统设置里重新授权。"
  codesign --force --deep --sign - "$APP"
fi

xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

echo "已生成: $(pwd)/$APP"
