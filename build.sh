#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
BUILD_UNIVERSAL="${BUILD_UNIVERSAL:-0}"

if [[ "$BUILD_UNIVERSAL" == "1" ]]; then
  mkdir -p .build/x86_64 .build/arm64

  swiftc -target x86_64-apple-macos13.0 \
    -module-cache-path .swift-module-cache-x86_64 \
    -O \
    AutoClickerCore.swift \
    autoclicker.swift \
    -o .build/x86_64/autoclicker

  swiftc -target arm64-apple-macos13.0 \
    -module-cache-path .swift-module-cache-arm64 \
    -O \
    AutoClickerCore.swift \
    autoclicker.swift \
    -o .build/arm64/autoclicker

  lipo -create -output autoclicker \
    .build/x86_64/autoclicker \
    .build/arm64/autoclicker
else
  swiftc -module-cache-path .swift-module-cache -O \
    AutoClickerCore.swift \
    autoclicker.swift \
    -o autoclicker
fi

chmod +x autoclicker
echo "已生成: $(pwd)/autoclicker"
