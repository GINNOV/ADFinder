# ADFinder changelog

All notable changes to ADFinder are documented here.

## 1.3.1 — 2026-12-29

- Fixed Sparkle in-app installer launch failure (`"An error occurred while
  launching the installer. Please try again later."`) by removing `--deep` from
  `codesign` in `distribution/build_and_package.sh` and `distribution/gendmg.sh`
  so `Sparkle.framework`'s nested `Installer.xpc`, `Downloader.xpc`,
  `Autoupdate`, and `Updater.app` keep their original unsandboxed entitlements
  instead of inheriting the main app's `com.apple.security.app-sandbox`.
- Added strict post-signing verification gates in the packaging scripts and a
  regression test in `test_adfinder_xcode_contract.py` ensuring future builds
  never deep-sign Sparkle helpers or ship sandboxed `Installer.xpc`.
- Upgrading from `v1.2.5`–`v1.3.0` requires a one-time manual DMG install to
  replace the previously sandboxed `Installer.xpc`; automatic Sparkle updates
  work from `v1.3.1` onward.

## 1.3.0 — 2026-12-29

- Registered `CFBundleDocumentTypes` for `public.retro.adf` (`.adf`) and
  `public.retro.hdf` (`.hdf`) with `Editor` role and `Default` handler rank so
  ADFinder appears in Finder's right-click **Open With** menu and accepts files
  dropped onto the Dock icon; also populated `CFBundleDisplayName` as
  `ADFinder`.
- Made all dialogs, alerts, About, What's New, and Settings genuinely modal
  using a unified `ActiveSheet` presenter and `ModalWindowPresenter` fallback
  (replacing chained `.sheet` modifiers and non-modal utility windows).
- Added 10 power-user features:
  1. Multi-column sortable file table (`Name`, `Flags`, `Size`, `Date`,
     `Comment`) with full 8-character protection flags (`hsparwed`).
  2. Clickable breadcrumb path bar with drag-and-drop onto ancestor folders.
  3. Inline search bar supporting current-folder filtering and recursive
     whole-disk search.
  4. New empty text file creation directly inside disk images.
  5. Filenote/comment editing (ISO-Latin-1, up to 79 bytes).
  6. HD floppy image creation (80/2/22, 1760 KB) alongside DD floppies, with
     coupled `INTL`/`DIRCACHE` filesystem toggles.
  7. Bootblock Manager (inspect, install standard or custom bootblocks using
     dynamic root-block calculation for DD/HD, and dump bootblocks).
  8. Multi-partition RDB HDF sidebar picker.
  9. Disk integrity checker (`check_volume_integrity_c`), create disk from
     folder, and extract entire disk image.
  10. Lazy drag-out of files and folders from ADFinder straight to Finder.
- Fixed ISO-Latin-1 decoding of Amiga entry names and comments in directory
  listings.
- Ignored `__pycache__/` and `*.pyc` and removed previously tracked bytecode
  files from `build-support/adflib/`.
- Expanded `ADFinderTests` to 38 tests (verified under Address Sanitizer).

## 1.2.7 — 2026-12-28

- Unified Sparkle update checking with the other Amiga tools (`@MainActor`
  `UpdaterController` with live `canCheckForUpdates` state and dedicated
  `UpdaterCommands` menu integration).
- Published signed Sparkle `appcast.xml` update enclosures for Apple silicon
  (`arm64`) and Intel (`x86_64`).
- Added Sparkle `Info.plist` metadata verification to `ADFinderTests`.

## 1.2.6 — 2026-12-28

- Hardened C/ADFlib boot-block and root-block parsers with buffer bounds and
  header/root type validation, plus 64-bit HDF cylinder calculation.
- Scoped `ADFService` per window so multiple open disks no longer interfere,
  replaced global notification fan-out with focused window actions and
  dedicated About / What's New windows, and serialized ADFlib I/O off the main
  thread.
- Made text saves and file overwrites non-destructive with pre-write
  validation, rollback on failure, protection-bit/comment preservation, and
  full 0-byte file support (including a workaround for ADFlib 0.10.7's 0-byte
  removal bug).
- Fixed root folder creation on multi-bitmap HDFs, multi-item move-to-parent
  directory state restoration, row refresh after rename/permission updates,
  path-traversal sanitization on export/Quick Look, bootblock detection and DOS
  flag labeling, UTC `coDays` creation dates, ISO-Latin-1 volume rename, and
  read-only disk mount fallback.
- Added the `com.apple.security.files.bookmarks.app-scope` entitlement,
  security-scoped bookmarks in Recent Files, and volume-lifetime security-scoped
  access.
- Virtualized `FileHexView` and `ADFCompareView`, fixed dialog/intent edge
  cases and `Info.plist` UTI consistency, and unified ZIP/DMG signing with
  preserved entitlements.
- Expanded `ADFinderTests` to 29 regression tests (verified under Address
  Sanitizer) and cleaned up standalone `build-support` tests (71/71 passing).

## 1.2.5 — 2026-07-30

- Rotated to a dedicated ADFinder Sparkle signing key stored in 1Password.
  Because the legacy private key could not be recovered, this is a one-time
  manual upgrade; automatic updates resume for subsequent releases.
- Added an ADFinder test target with coverage for sector comparison and
  document-type metadata.
- Corrected HDF registration to advertise the `.hdf` extension.
- Completed Sparkle's sandboxed installer configuration.
- Replaced the fragile DMG-signing appcast workflow with a signed ZIP workflow.
- Added validation for Sparkle signing keys and generated appcasts.
- Replaced the build-number-mutating Debug scheme with one shared scheme.
- Aligned the project and target deployment settings on macOS 15.
- Removed the unused inbound-network sandbox entitlement.
- Updated release documentation and direct website download guidance.

## 1.2.4 — 2025-08-16

- Added importing of complete folder structures.
- Added recently opened images to the Open menu.
- Added Sparkle update support.

## 1.2.3 — 2025-08-12

- Improved file operations and disk-image handling.

## 1.2.1 — 2025-08-12

- Published the first appcast-enabled ADFinder release.
