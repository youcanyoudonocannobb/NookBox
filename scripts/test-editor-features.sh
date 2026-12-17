#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$PROJECT_DIR/.build}"
mkdir -p "$BUILD_DIR"
export CLANG_MODULE_CACHE_PATH="$BUILD_DIR/ModuleCache"
swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macosx15.0" \
    "$PROJECT_DIR/Sources/Shiguang/Localization.swift" \
    "$PROJECT_DIR/Sources/Shiguang/Models.swift" \
    "$PROJECT_DIR/Sources/Shiguang/HotkeySettings.swift" \
    "$PROJECT_DIR/Sources/Shiguang/AITranslation.swift" \
    "$PROJECT_DIR/Sources/Shiguang/GoogleTranslation.swift" \
    "$PROJECT_DIR/Sources/Shiguang/LocalAIConfiguration.swift" \
    "$PROJECT_DIR/Sources/Shiguang/TextToolbox.swift" \
    "$PROJECT_DIR/Sources/Shiguang/LocalNetworkInfo.swift" \
    "$PROJECT_DIR/Sources/Shiguang/ToolboxCodec.swift" \
    "$PROJECT_DIR/Sources/Shiguang/SystemSettingsIndex.swift" \
    "$PROJECT_DIR/Sources/Shiguang/LauncherIndex.swift" \
    "$PROJECT_DIR/Sources/Shiguang/SystemPowerActions.swift" \
    "$PROJECT_DIR/Sources/Shiguang/ScreenCaptureSupport.swift" \
    "$PROJECT_DIR/Sources/Shiguang/SelectedTextReader.swift" \
    "$PROJECT_DIR/Sources/Shiguang/AppRelauncher.swift" \
    "$PROJECT_DIR/Sources/Shiguang/AppModel.swift" \
    "$PROJECT_DIR/Sources/Shiguang/OCRTools.swift" \
    "$PROJECT_DIR/Sources/Shiguang/QRCodeTools.swift" \
    "$PROJECT_DIR/Sources/Shiguang/PDFTools.swift" \
    "$PROJECT_DIR/Sources/Shiguang/PDFEditor.swift" \
    "$PROJECT_DIR/Sources/Shiguang/CodeConverter.swift" \
    "$PROJECT_DIR/Sources/Shiguang/ImageWatermarkTools.swift" \
    "$PROJECT_DIR/Sources/Shiguang/ImageCanvas.swift" \
    "$PROJECT_DIR/Sources/Shiguang/CaptureSelectionGeometry.swift" \
    "$PROJECT_DIR/Sources/Shiguang/ScreenColorPicker.swift" \
    "$PROJECT_DIR/Sources/Shiguang/ScreenRecorder.swift" \
    "$PROJECT_DIR/Sources/Shiguang/RecordingAnnotationOverlay.swift" \
    "$PROJECT_DIR/Sources/Shiguang/ImageTranslation.swift" \
    "$PROJECT_DIR/Tests/ShiguangTests/EditorFeatureChecks.swift" \
    -o "$BUILD_DIR/ShiguangEditorFeatureChecks"
"$BUILD_DIR/ShiguangEditorFeatureChecks" "$@"
