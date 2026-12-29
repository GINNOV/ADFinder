# ADFinder changelog

All notable changes to ADFinder are documented here.

## 1.4.1 — 2026-12-29

- **Classic X-Copy Pro Artwork & Full-Window CRT Layout:** Added a pixel-art
  `X-COPY PRO` 3D bitmap banner with Amiga Copper raster bars, subtle CRT
  scanlines, and a 3.5" Amiga floppy icon with live drive LED, and fixed root
  framing so no empty dark-gray band appears above or below the console at any
  window size.
- **Flicker-Free, Responsive Menu Bar:** Replaced per-render closure focused
  values with an identity-stable `WindowCommandBridge` and `Equatable`
  `WindowMenuState`, moved all `@FocusedValue` reads out of `ADFinderApp`, and
  rendered `Amiga` menu items statically so menus stay responsive without
  flickering or rebuilding on focus changes.
- **Clean, Deduplicated Menus:** Consolidated duplicate `WindowGroup` scenes and
  duplicate `CommandGroup(after: .appInfo)` blocks, moved disk
  creation/open/save items into `File`, organized disk and selection actions in
  `Amiga`, and moved `X-Copy Pro`, `Disk Comparator`, and `ADFlib Console` into
  a dedicated `Tools` menu.
- Expanded `ADFinderTests` to 59 tests verified under Address Sanitizer.

## 1.4.0 — 2026-12-29

- **X-Copy Pro (`⇧⌘X` / Tools → X-Copy Pro…):** Added an authentic Amiga
  X-Copy Pro homage with CRT black and 3D beveled gadget chrome, dual `LOWER`
  (Head 0) / `UPPER` (Head 1) 80-track (`00`–`79`) matrix, central `CYL` LED
  and progress bar, `CLASSIC`/`TURBO` pacing, optional synthesized Chinon
  floppy drive stepper audio (`AUDIO: OFF/ON`), and clickable track/sector
  inspector with Amiga file ownership and `FileHexView` integration:
  1. `DOSCOPY` — clean filesystem rebuild with OFS↔FFS, `INTL`/`DC`, and DD↔HD
     conversion preserving protection bits, ISO-Latin-1 filenotes, and raw
     bootblocks.
  2. `RAW COPY` + `VERIFY` — byte-exact track cloning with cylinder range
     support (`START`/`END`) and post-write verification.
  3. `CHECKDISK` — real AmigaDOS bootblock, rootblock, bitmap, and OFS data
     checksum validation with cycle-safe file ownership walk.
  4. `DIFF` — sector-level track comparison overlay (`D DIFF`).
  5. `FORMAT` — fresh DD/HD floppy formatting with volume name, filesystem, and
     bootblock options.
  6. `BATCH` — multi-disk `.adf` queue scanner with clickable completed track
     grids.
- **NDOS / Custom Trackloader Support:** Standard DD/HD non-DOS and
  `DOS\0`-booting custom trackloader `.adf` images (such as cracked Amiga game
  demos) now open cleanly in read-only mode showing geometry, bootblock
  checksum status, active track counts, extracted bootblock text, and
  one-click **Inspect in X-Copy Pro**, **View Bootblock Hex**, **Disk Dump**,
  and **Open with Emulator** actions.
- **Changelog-Powered What's New Timeline:** Bundled `CHANGELOG.md` into the
  app bundle and rebuilt **What's New** with an interactive chronological
  release timeline (larger milestone dots for major/minor releases, keyboard
  arrow stepping, and Markdown release notes).
- **PixDeluxe Integration:** Added `FORM/ILBM` and `FORM/PBM ` magic-byte sniffing and `iff`/`ilbm`/`lbm`/`pbm` prefix/extension resolution for Quick Look previews of extensionless Amiga images, plus **Edit in PixDeluxe** (context menu, toolbar **View As**, and **Amiga** menu) with automatic binary save-back into the open ADF/HDF while preserving filenotes, protection bits, and write-protection guards.
- Expanded `ADFinderTests` to 57 tests verified under Address Sanitizer.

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
