# Transfers require foreground and lack a queue or cancel

[`ManagerApp.kt`](../android/app/src/main/java/io/github/kzahel/tiptoimanager/ManagerApp.kt#L20)
uses a single-thread executor with a single `busy` boolean and in-memory
`TransferInfo`. Users cannot queue multiple books from Browse, cannot cancel an
active transfer cleanly, and must keep the app open in the foreground; abrupt
process death or unplug can also leave an orphaned `.tiptoi-manager-*.part`
file on the pen ([`acceptance.md`](../docs/acceptance.md#boundaries)).

Direction: introduce a cancelable `TransferQueue` backed by a foreground
service and progress notification in
[`m1-hardening-and-virtual-usb.md`](../docs/milestones/m1-hardening-and-virtual-usb.md)
Slice 3, and add orphaned `.part` cleanup in the backlog.

Found 2026-12-04 while auditing `ManagerApp.kt` transfer orchestration.
