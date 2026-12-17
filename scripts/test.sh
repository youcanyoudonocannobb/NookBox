#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$PROJECT_DIR/.build}"
mkdir -p "$BUILD_DIR"
export CLANG_MODULE_CACHE_PATH="$BUILD_DIR/ModuleCache"
swiftc -parse-as-library -swift-version 5 \
    "$PROJECT_DIR/Sources/NookBox/Localization.swift" \
    "$PROJECT_DIR/Sources/NookBox/AppIdentity.swift" \
    "$PROJECT_DIR/Sources/NookBox/Models.swift" \
    "$PROJECT_DIR/Tests/NookBoxTests/NookBoxTests.swift" \
    -o "$BUILD_DIR/NookBoxChecks"
"$BUILD_DIR/NookBoxChecks"
