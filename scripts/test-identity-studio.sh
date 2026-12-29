#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$PROJECT_DIR/.build/identity-studio-checks}"
mkdir -p "$BUILD_DIR"
export CLANG_MODULE_CACHE_PATH="$BUILD_DIR/ModuleCache"
swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macosx15.0" \
    "$PROJECT_DIR/Sources/NookBox/IdentityDataStudio.swift" \
    "$PROJECT_DIR/Tests/NookBoxTests/IdentityStudioChecks.swift" \
    -o "$BUILD_DIR/IdentityStudioChecks"
"$BUILD_DIR/IdentityStudioChecks"
