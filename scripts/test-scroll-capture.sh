#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$PROJECT_DIR/.build}"
mkdir -p "$BUILD_DIR"
export CLANG_MODULE_CACHE_PATH="$BUILD_DIR/ModuleCache"
swiftc -O -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macosx15.0" \
    "$PROJECT_DIR/Sources/NookBox/ScrollStitcher.swift" \
    "$PROJECT_DIR/Sources/NookBox/ScrollCaptureHoldKey.swift" \
    "$PROJECT_DIR/Sources/NookBox/ScrollEventPoster.swift" \
    "$PROJECT_DIR/Tests/NookBoxTests/ScrollCaptureChecks.swift" \
    -o "$BUILD_DIR/NookBoxScrollCaptureChecks"
"$BUILD_DIR/NookBoxScrollCaptureChecks"
