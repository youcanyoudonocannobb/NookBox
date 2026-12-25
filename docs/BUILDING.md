# Building NookBox

Requires macOS 15 or later, a Swift 6 toolchain (Xcode or the Command Line Tools), and Python 3. The Swift package has no third-party dependencies.

## Local build

```bash
python3 scripts/local-signing.py init
bash scripts/build.sh
open dist/NookBox.app
```

Initialize signing once per development machine. Keep the signing directory at `~/Library/Application Support/PawShotSigning/` private and reuse it across builds. To use an existing signing directory in another location, set `NOOKBOX_SIGNING_HOME`. A new identity may require granting macOS permissions again.

NookBox migrates the legacy settings directory and preferences automatically on first launch. Keep using the same signing identity when updating a local installation; a local signing manifest written under the legacy identifier is still accepted.

`BUILD_DIR` and `OUTPUT_DIR` can override the default `.build/` and `dist/` directories. `SWIFT_BUILD_ARGS` passes extra flags to SwiftPM, such as `--arch arm64`.

## Checks

```bash
bash scripts/test.sh
bash scripts/test-editor-features.sh
bash scripts/test-auto-ocr.sh
bash scripts/test-scroll-capture.sh
bash scripts/test-permissions.sh
bash scripts/test-clipboard.sh
bash scripts/test-finder-actions.sh
bash scripts/test-configuration-export.sh
bash scripts/test-configuration-import.sh
bash scripts/test-updater.sh
python3 Tests/NookBoxTests/SigningChecks.py
```

Run the full checks in a normal macOS session. In an environment without Vision pixel-buffer or video-encoder access, `test-auto-ocr.sh --skip-vision` and `test-editor-features.sh --skip-video` can run the other checks separately.

To check whether macOS registered the Finder extension, run `pluginkit -m -i dev.nookbox.screenshot.finder`.

## Packages and releases

```bash
bash scripts/package-release.sh
```

The package script builds the app and produces a DMG, ZIP, and SHA-256 checksum file in `dist/`. Use `--skip-build` to package an app that is already built. If you have a Developer ID certificate, pass its full signing identity via `NOOKBOX_SIGN_IDENTITY`.

The [release workflow](../.github/workflows/release.yml) runs when a `v*` tag is pushed or when dispatched with a tag. The tag must match `CFBundleShortVersionString` in [Info.plist](../Info.plist).

Release notes are pulled from the matching `## [vX.Y.Z]` section in [CHANGELOG.md](../CHANGELOG.md). Every release entry in `CHANGELOG.md` must include both Chinese (`### 中文`) and English (`### English`) sections using `###`/`####` headings (never `##` inside a version block) so GitHub Releases are published bilingually.

| GitHub Actions secret | Purpose |
| --- | --- |
| `APPLE_CERTIFICATE_P12` | Base64-encoded Developer ID Application certificate export |
| `APPLE_CERTIFICATE_PASSWORD` | Password for the certificate export |
| `APPLE_SIGNING_IDENTITY` | Full Developer ID signing identity |
| `APPLE_ID` | Apple ID for notarization |
| `APPLE_TEAM_ID` | Developer Team ID |
| `APPLE_APP_SPECIFIC_PASSWORD` | App-specific password for notarization |

The workflow signs with Developer ID when configured and notarizes when the notarization credentials are available. Without a Developer ID certificate, the workflow produces an ad-hoc signed, non-notarized package. See the release page for installation details.

## Landing page & screenshots sync

Every release that adds or changes user-visible features or optimizations must update the GitHub landing page in the same release cycle — never let the README describe an older version:

1. **README.md (Simplified Chinese default) and README.en.md (English)** — update the tagline, the feature table, the visual tour (new or changed modules get a screenshot/GIF and an entry in the tour), the shortcuts table, the privacy/storage defaults, and the version note under the hero (`截图与动图反映 vX.Y.Z` / `reflect NookBox vX.Y.Z`). Keep the Chinese and English versions in sync and use descriptive `alt` text.
2. **Capture fresh assets** — run the current build, capture each new or redesigned screen with the in-app language switched to English for `docs/screenshots/` and to 简体中文 for `docs/screenshots/zh/`. Capture GIF demos as short frame sequences rather than real-time recordings. Use realistic sample content; never ship personal data, API keys, or real notification contents.
3. **Image format** — statics: 1600 px wide JPEG (portrait panels and narrow dialogs may be scaled to a ~720–900 px column) on the light blue-gray gradient `(239, 242, 247)` → `(212, 220, 231)`, with window shadow kept. GIFs: 1040–1092 px wide, 1.0–1.5 s per frame, 256-color per-frame palette, kept around ≤ 500 KB. Root `docs/screenshots/` is English; `docs/screenshots/zh/` is Simplified Chinese. Language-neutral animations (for example recording) may be shared from the root folder.
4. **GitHub repository metadata** — refresh the description and topics when positioning changes:
   ```bash
   gh repo edit youcanyoudonocannobb/NookBox \
     --description "…" \
     --add-topic macOS --add-topic swift --add-topic menu-bar
   ```
5. **Verify** — render both READMEs on GitHub (or a Markdown preview), check every image path resolves, and confirm the new version is named consistently with `CHANGELOG.md` and `Info.plist`.
