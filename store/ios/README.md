# iOS App Store release

The first public release is Pen Library for tiptoi 0.5.0 (1). The six JSON files
are the App Store Connect listings for English (US), German, French, Italian,
Dutch, and Russian. `app-review-notes.txt` is sent to App Review. The localized
`whatsNew` fields are kept for release records and sent only when an earlier
version is live. `release-notes.txt` records the release in English.

## Capture and validate

With Xcode, an iOS Simulator runtime, XcodeGen, and ImageMagick installed, run
from the repository root:

```sh
xcodegen generate --spec ios/project.yml
uv run --locked python scripts/ios_screenshots.py
uv run --locked python scripts/check_ios_store.py --require-screenshots
```

The capture runner boots and deletes one disposable iPhone 16 Pro Max and one
disposable iPad Pro 13-inch (M4). It captures the USB-C connection guide on a
fresh launch, then uses the built-in read-only Demo mode for the library,
sample title, pen inventory, and dark library. It writes five framed RGB
screens per set to `store/ios/screenshots/<locale>/<display>/`. Use
`--locale de-DE --display ipad-13` to refresh one set. The validator accepts
both Apple sizes for each display class and allows missing sets unless
`--require-screenshots` is supplied. Use `--runtime` to select a specific
installed runtime, and review the captures before using them in a listing.

## App Store Connect

Use a team App Store Connect API key with permission to manage the app and
cloud-managed distribution signing. Supply `ASC_API_KEY_ID`,
`ASC_API_ISSUER_ID`, and exactly one of `ASC_API_KEY_PATH` or
`ASC_API_KEY_P8_BASE64` in the environment. The upload also needs `IOS_TEAM_ID`.
Supply the numeric `IOS_ASC_APP_ID` for commands that operate on an app.

The iOS App Store record uses the explicit Universal bundle ID
`com.graehlarts.penlibrary`. Run `register-bundle-id` to look up that identifier
or register it for a new team if needed. Android uses
`io.github.kzahel.tiptoimanager`. Complete the app privacy questionnaire, account
agreements, and applicable territory compliance details there. The bundled
privacy manifest records the app’s declarations separately from that questionnaire.

The script reuses the content-rights declaration already on the app record.
For initial setup, supply the account owner’s confirmed declaration via
`IOS_ASC_CONTENT_RIGHTS_DECLARATION`. Apple’s question covers accessing third-party content, and
Pen Library fetches Ravensburger audio and covers directly. Confirm the
applicable content rights for the territories before setting
`USES_THIRD_PARTY_CONTENT`.
[Apple’s content rights guidance](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information/)

Supply `IOS_REVIEW_CONTACT_FIRST_NAME`, `IOS_REVIEW_CONTACT_LAST_NAME`,
`IOS_REVIEW_CONTACT_EMAIL`, and `IOS_REVIEW_CONTACT_PHONE` from the environment.
The script can reuse review contact fields already on this app or read them from
the team app identified by `IOS_REVIEW_CONTACT_SOURCE_APP_ID`.

```sh
node scripts/ios_app_store.mjs register-bundle-id
node scripts/ios_app_store.mjs status
node scripts/ios_app_store.mjs upload /path/to/PenLibraryApp.xcarchive
node scripts/ios_app_store.mjs sync --locales en-US,de-DE
node scripts/ios_app_store.mjs release 0.5.0 1
node scripts/ios_app_store.mjs release 0.5.0 1 --submit
```

Upload expects an unsigned Release archive, exports it with cloud signing,
verifies the resulting IPA and waits for Apple’s `VALID` build state. The
release command attaches that build and syncs all six listings. With
`--submit` it requires both screenshot sizes for every locale, submits for
review, and prints the submission ID and state as JSON. The release policy
publishes automatically after App Review approval.

The `ios-release.yml` workflow prepares the unsigned archive and screenshots
before entering the `ios-app-store` GitHub environment. Store the IDs and
content-rights declaration in the environment variables or secrets named in
the workflow. A manual dispatch uploads and syncs the release candidate.
An `ios-v<version>` tag matching the archive version also submits it for review.
