#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swiftc -module-cache-path .swift-module-cache -O \
  AutoClickerCore.swift \
  autoclicker.swift \
  -o autoclicker
chmod +x autoclicker
echo "已生成: $(pwd)/autoclicker"
