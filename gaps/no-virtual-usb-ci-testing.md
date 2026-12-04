# No virtual USB test coverage in CI

[`PenStorage.kt`](../android/app/src/main/java/io/github/kzahel/tiptoimanager/PenStorage.kt)
depends directly on Android `ContentResolver`, `DocumentsContract`, and
`Os.fstatvfs`. CI currently runs only JVM unit tests on pure parsers and a
`demoReadOnly` emulator smoke (`.github/workflows/android-release.yml`), so
real SAF scan, install/read-back, backup-before-delete, disconnect, and
multi-pen swap paths are not exercised automatically on PRs.

Direction: extract a `PenVolume` interface with a fast JVM `FakePenVolume`
(plus fault injection) and a debug/androidTest `FakePenDocumentsProvider` run
on the CI emulator in
[`m1-hardening-and-virtual-usb.md`](../docs/milestones/m1-hardening-and-virtual-usb.md).

Found 2026-12-04 while planning testing and stability investments.
