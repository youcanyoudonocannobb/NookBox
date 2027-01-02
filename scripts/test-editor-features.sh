#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$PROJECT_DIR/.build}"
mkdir -p "$BUILD_DIR"
export CLANG_MODULE_CACHE_PATH="$BUILD_DIR/ModuleCache"
swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macosx15.0" \
    "$PROJECT_DIR/Sources/NookBox/Localization.swift" \
    "$PROJECT_DIR/Sources/NookBox/AppIdentity.swift" \
    "$PROJECT_DIR/Sources/NookBox/Models.swift" \
    "$PROJECT_DIR/Sources/NookBox/HotkeySettings.swift" \
    "$PROJECT_DIR/Sources/NookBox/AITranslation.swift" \
    "$PROJECT_DIR/Sources/NookBox/GoogleTranslation.swift" \
    "$PROJECT_DIR/Sources/NookBox/OnlineTranslationProviders.swift" \
    "$PROJECT_DIR/Sources/NookBox/LocalAIConfiguration.swift" \
    "$PROJECT_DIR/Sources/NookBox/HanziPinyinTable.swift" \
    "$PROJECT_DIR/Sources/NookBox/TextToolbox.swift" \
    "$PROJECT_DIR/Sources/NookBox/LocalNetworkInfo.swift" \
    "$PROJECT_DIR/Sources/NookBox/ToolboxCodec.swift" \
    "$PROJECT_DIR/Sources/NookBox/SystemSettingsIndex.swift" \
    "$PROJECT_DIR/Sources/NookBox/LauncherIndex.swift" \
    "$PROJECT_DIR/Sources/NookBox/SystemPowerActions.swift" \
    "$PROJECT_DIR/Sources/NookBox/ScreenCaptureSupport.swift" \
    "$PROJECT_DIR/Sources/NookBox/MenuBarCollapseController.swift" \
    "$PROJECT_DIR/Sources/NookBox/DockPreviewController.swift" \
    "$PROJECT_DIR/Sources/NookBox/DesktopOrganizerController.swift" \
    "$PROJECT_DIR/Sources/NookBox/FanControlService.swift" \
    "$PROJECT_DIR/Sources/NookBox/SystemToolkitServices.swift" \
    "$PROJECT_DIR/Sources/NookBox/SystemStatusMonitor.swift" \
    "$PROJECT_DIR/Sources/NookBox/SelectedTextReader.swift" \
    "$PROJECT_DIR/Sources/NookBox/AppRelauncher.swift" \
    "$PROJECT_DIR/Sources/NookBox/ClipboardHistory.swift" \
    "$PROJECT_DIR/Sources/NookBox/AppModel.swift" \
    "$PROJECT_DIR/Sources/NookBox/OCRTools.swift" \
    "$PROJECT_DIR/Sources/NookBox/QRCodeTools.swift" \
    "$PROJECT_DIR/Sources/NookBox/PDFTools.swift" \
    "$PROJECT_DIR/Sources/NookBox/PDFEditor.swift" \
    "$PROJECT_DIR/Sources/NookBox/CodeConverter.swift" \
    "$PROJECT_DIR/Sources/NookBox/ImageWatermarkTools.swift" \
    "$PROJECT_DIR/Sources/NookBox/ImageCanvas.swift" \
    "$PROJECT_DIR/Sources/NookBox/CaptureSelectionGeometry.swift" \
    "$PROJECT_DIR/Sources/NookBox/ScreenColorPicker.swift" \
    "$PROJECT_DIR/Sources/NookBox/ScreenRecorder.swift" \
    "$PROJECT_DIR/Sources/NookBox/RecordingAnnotationOverlay.swift" \
    "$PROJECT_DIR/Sources/NookBox/ImageTranslation.swift" \
    "$PROJECT_DIR/Tests/NookBoxTests/EditorFeatureChecks.swift" \
    -o "$BUILD_DIR/NookBoxEditorFeatureChecks"
"$BUILD_DIR/NookBoxEditorFeatureChecks" "$@"
