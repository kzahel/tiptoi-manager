# No Android SAF fixture coverage in CI

JVM tests now exercise scan, staged transfers, verified backups, disconnects,
and pen swaps through `FakePenVolume`. The release workflow runs a
`demoReadOnly` emulator smoke. The Android document-provider paths for these
storage operations still need automated coverage.

Run a debug/androidTest `FakePenDocumentsProvider`
through the real SAF stack on the CI emulator as described in
[`m1-hardening-and-virtual-usb.md`](../docs/milestones/m1-hardening-and-virtual-usb.md).

Found 2026-12-04 while planning testing and stability investments.
