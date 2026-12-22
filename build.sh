#!/bin/bash
set -e
cd "$(dirname "$0")"
swiftc -O autoclicker.swift -o autoclicker
chmod +x autoclicker
echo "已生成: $(pwd)/autoclicker"
