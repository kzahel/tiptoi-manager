# Pen Library for iOS

Offline-first SwiftUI app for managing tiptoi pens over iOS Files / USB mass storage (`io.github.kzahel.tiptoimanager`).

## Structure

- `PenLibraryCore/` — Pure Swift 6 domain + POSIX USB storage, allowlisted HTTPS transport, bookmark persistence, cover cache/overrides, stores, and serial FIFO transfer queue (`swift test`).
- `PenLibraryApp/` — SwiftUI 3-tab app (`Pen`, `Library`, `More`), live EN/DE/FR/IT localization, assets, and iOS Files / `PhotosPicker` / background-execution bridges.
- `PenLibraryAppTests/` — iOS Simulator unit tests for app state, localization, navigation, and demo read-only safety.
- `PenLibraryAppUITests/` — iOS Simulator XCUITest walkthrough covering launch, 3-tab navigation, Demo mode browsing, Light/Dark mode, and live language switching.
- `project.yml` — XcodeGen specification (generates gitignored `ios/PenLibraryApp.xcodeproj`).

## Building & Testing

1. Sync localizations from Android + `ios_strings.json`:
   ```bash
   python3 scripts/ios_i18n.py sync
   python3 scripts/ios_i18n.py check
   ```
2. Run pure-Swift core unit tests:
   ```bash
   cd ios/PenLibraryCore && swift test
   ```
3. Generate the Xcode project (requires `brew install xcodegen`):
   ```bash
   xcodegen generate --spec ios/project.yml
   ```
4. Run iOS Simulator unit + UI tests:
   ```bash
   xcodebuild test \
     -project ios/PenLibraryApp.xcodeproj \
     -scheme PenLibraryApp \
     -destination 'platform=iOS Simulator,name=iPhone 17'
   ```
5. Run an unsigned Release build (CI check):
   ```bash
   xcodebuild build \
     -project ios/PenLibraryApp.xcodeproj \
     -scheme PenLibraryApp \
     -configuration Release \
     -destination 'generic/platform=iOS' \
     CODE_SIGNING_ALLOWED=NO
   ```

## Local Device Signing

Never commit an Apple Development Team ID. `ios/BaseSigning.xcconfig` leaves `DEVELOPMENT_TEAM` empty and optionally includes gitignored `ios/LocalSigning.xcconfig`:

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
```
