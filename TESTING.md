# Testing OpenLeaf

This page explains how to build OpenLeaf, run the checks that exist today, measure performance in the simulator, and
test the risky parts of the app by hand. It also lists what is not covered.

OpenLeaf has no XCTest or UI test target. The automated checks are nine small Mac programs in `Tests/`, each compiled
together with the app source files it tests.

## Golden rule: never test on real notes

Do not test on your own notebooks or on the iCloud account and data you use for real notes.

- Use the simulator, or a separate test install on a device. For a device build, change the bundle identifier (in the
  project's build settings) and the iCloud container and app group (in `OpenLeaf.entitlements`) to your own (see
  "Running" in README.md). The library lives in the app's own Documents folder, so an app with a different bundle
  identifier does not touch the notebooks of an installed OpenLeaf.
- For sync tests, use test notebooks only. A build you sign for development talks to the CloudKit development
  environment, not to the production data that App Store copies use.
- For backup tests, pick a fresh, empty folder as the destination. Do not point a test install at a folder or iCloud
  backup that holds real notes.
- If you need a large library, copy test data, not someone's real library. The benchmark below can create one in the
  simulator.

## Building

Requirements: Xcode 26 or later, iPadOS 18 or later.

Open `OpenLeaf.xcodeproj` in Xcode, pick an iPad simulator, and press Run. From the command line:

```bash
xcodebuild -project OpenLeaf.xcodeproj -scheme OpenLeaf \
  -destination 'platform=iOS Simulator,name=iPad Air 11-inch (M4)' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
```

The app ends up at `build/Build/Products/Debug-iphonesimulator/OpenLeaf.app`.

## Mac check programs

Each check is a plain Swift program. Run the commands from the repository root. Every program exits with status 1 if
any check fails, so they can be chained in a script.

| Check | What it covers |
| --- | --- |
| BackupEngineCheck | Mirroring the library to a backup folder and copying it back |
| ImportPlanCheck | Which PDF goes into which folder during bulk import |
| IndexFileCheck | Loading `index.json` when it is missing, damaged or unreadable |
| PinCheck | PIN format, hashing and the attempt limit |
| SyncCheck | Three-way merge logic and sync state |
| ZipReaderCheck | The streaming ZIP reader |
| InkIndexCheck | The handwriting search index (when a page needs recognition again) |
| PDFContentsCheck | PDF outline (table of contents) entries and page mapping |
| SyncRecordsCheck | Converting notebooks, pages and folders to CloudKit records and back (no account needed) |

```bash
swiftc OpenLeaf/BackupEngine.swift Tests/BackupEngineCheck/main.swift -o /tmp/backup-check && /tmp/backup-check
swiftc OpenLeaf/ZipReader.swift OpenLeaf/BulkImport.swift Tests/ImportPlanCheck/main.swift -o /tmp/plan-check && /tmp/plan-check
swiftc OpenLeaf/IndexFile.swift Tests/IndexFileCheck/main.swift -o /tmp/index-check && /tmp/index-check
swiftc OpenLeaf/PinCode.swift Tests/PinCheck/main.swift -o /tmp/pin-check && /tmp/pin-check
swiftc OpenLeaf/SyncMerge.swift OpenLeaf/SyncState.swift Tests/SyncCheck/main.swift -o /tmp/sync-check && /tmp/sync-check
swiftc OpenLeaf/ZipReader.swift Tests/ZipReaderCheck/main.swift -o /tmp/zip-check && /tmp/zip-check
swiftc OpenLeaf/InkIndex.swift Tests/InkIndexCheck/main.swift -o /tmp/ink-check && /tmp/ink-check
swiftc OpenLeaf/PDFContents.swift Tests/PDFContentsCheck/main.swift -o /tmp/pdf-check && /tmp/pdf-check
swiftc OpenLeaf/SyncRecords.swift OpenLeaf/SyncMerge.swift Tests/SyncRecordsCheck/main.swift -o /tmp/records-check && /tmp/records-check
```

Notes:

- ZipReaderCheck builds its sample archives with `/usr/bin/zip` and `python3`, so both must be available.
- Output is partly in Turkish. Most programs print one line per check: lines starting with `GEÇTİ` or `ok` passed;
  `KALDI` or `FAIL` failed.
- SyncRecordsCheck only prints failures (lines starting with `HATA`), then `TAMAM` (all good) or `BAŞARISIZ` (failed).
- Checks that write files use the system temporary folder, not your library.

All nine programs passed on the `gelistirme/faz-1` branch on 18 December 2026.

## Simulator benchmark

Debug builds running in the simulator include a small benchmark (`OpenLeaf/Benchmark.swift`). It is not compiled into
Release builds or device builds. It is started with launch arguments:

- `-OLBenchSeed` adds 40 test notebooks of 30 pages each (with ink, sticky notes and tape) and a generated 30-page PDF
  notebook. It skips this step if the test notebooks already exist.
- `-OLBench` runs the measurements and prints `OLBENCH` lines with the median, 90th percentile and minimum time.
- `-OLBenchN <number>` sets the number of runs per measurement (default 30, minimum 5).

It measures saving with sync off and on, typing 20 characters into a sticky note with sync on, encoding the library
index, and rendering a PDF page at full and preview (0.3x) size. With sync "on", changes go to an empty handler;
nothing is sent to CloudKit.

Use a simulator that has no real data on it. Then:

```bash
xcrun simctl boot "iPad Air 11-inch (M4)"
xcrun simctl install booted build/Build/Products/Debug-iphonesimulator/OpenLeaf.app
xcrun simctl launch --console-pty booted io.github.biggypanda.openleaf -OLBenchSeed -OLBench -OLBenchN 30
```

The run waits about two seconds after launch before it starts, then prints `OLBENCH done` at the end. Later runs can
leave out `-OLBenchSeed`. If you changed the bundle identifier for a test install, use yours in the launch command.

## Instruments signposts

The app marks a few intervals with `os_signpost` (`OpenLeaf/Perf.swift`, subsystem `io.github.biggypanda.openleaf`,
category Points of Interest). The cost is close to zero when Instruments is not attached.

| Interval | Where |
| --- | --- |
| `Library.save` | Saving the library model (`Models.swift`) |
| `Sync.snapshotDiff` | Working out what changed for sync (`LibrarySync.swift`) |
| `Index.write` | Writing `index.json` on the store queue (`Storage.swift`) |
| `PDF.render` | Rendering a PDF page image (`Canvas.swift`) |

In Instruments, add the os_signpost or Points of Interest instrument and look for these names. From the command line,
with the app running in the simulator:

```bash
xcrun xctrace record --instrument os_signpost --device <simulator UDID> --attach OpenLeaf \
  --time-limit 60s --output /tmp/openleaf.trace
open /tmp/openleaf.trace
```

`xcrun simctl list devices booted` shows the UDID.

### Reference numbers

These were measured during the Phase 1 performance work. Use them as a rough baseline, not a target.

On a real iPad Pro 11-inch (M4), using a test copy with 45 notebooks and 1234 pages:

- 20 saves with sync on: 277 ms before, 14.6 ms after.
- Main-thread cost of one save with sync on: 13.6 ms before, 0.03 ms after.
- Full-page PDF render: about 22 ms (unchanged, but now done off the main thread during page turns).

In the simulator, the same "20 saves with sync on" case went from 358 ms to 11.6 ms.

## Manual test checklist

These areas are risky and are not covered by the Mac checks. Run them on the simulator or a separate test install, with
test notebooks only. Write down the device, iPadOS version and build you used.

### Sync between two iPads

Needs two iPads signed in to the same test iCloud account, both running a test install.

- [ ] Turn on sync on both iPads. A notebook created on one appears on the other.
- [ ] Write on the same page on both iPads while one is offline, then reconnect. Both versions are kept (one as a
      conflict copy). No strokes are lost.
- [ ] Delete a page on one iPad while editing it on the other. The edited page is rescued, not lost.
- [ ] Rename, favorite, move to a folder and trash a notebook on one iPad. The other iPad follows.
- [ ] Type quickly in a sticky note, then leave the app right away. The last characters reach the other iPad.
- [ ] Turn sync off and on again. Nothing is duplicated or deleted.
- [ ] Lock a whiteboard, create a conflict on it, and check that the conflict copy is locked too.

### Notebook lock, app lock and PIN

- [ ] Lock a notebook. Its title stays visible in the library, but pages, thumbnails and search results do not show its
      content until it is unlocked.
- [ ] Turn on app lock. Content is hidden after leaving and returning to the app, in the app switcher, and in every open
      window.
- [ ] Changing or removing the PIN asks for authentication first.
- [ ] A wrong PIN is refused and the attempt limit applies.
- [ ] Renaming, trashing or deleting a locked notebook asks to unlock first.
- [ ] Text copied from a locked notebook can be pasted on the same iPad, and expires after about two minutes.
- [ ] Open a locked notebook from the widget and from a Home Screen quick action. Each asks to unlock first.
- [ ] The widget, quick actions and App Shortcuts do not show locked notebook titles, and show no titles while the app
      lock is on.

Remember that locks hide content inside the app. Files on disk are not encrypted, and backups and sync include locked
notebooks.

### Backup and restore

Use an empty test folder or a test iCloud account as the destination.

- [ ] Turn on automatic backup. Change a page and check that only changed files are copied.
- [ ] Copy one notebook out of an automatic backup. It is added as a new notebook; the local notebook and the backup
      stay unchanged. A copy of a locked notebook stays locked.
- [ ] Restore from a backup in which a PDF notebook is missing its PDF. That notebook is not restored, and notebooks
      already in the library are not deleted or changed.
- [ ] Make a manual backup of a large library and restore it. A progress overlay shows and the interface stays
      responsive while it runs.
- [ ] Restore from a backup folder (not iCloud) while some notebooks are locked. Automatic backup to that folder is not
      turned on by itself.
- [ ] Permanent deletes (for example, emptying the trash) ask for confirmation.
- [ ] Make saving fail (for example, a full disk in the simulator) and check that the warning keeps showing while
      changes can't be saved.

### Several windows

- [ ] Open two or three OpenLeaf windows side by side (Split View, Stage Manager).
- [ ] Open the same notebook from a second window. It goes to the window that already shows it instead of opening twice.
- [ ] Write in one window while renaming, moving or deleting notebooks in another. Nothing is lost.
- [ ] Close a window while it is saving. The last change is kept.

Multi-window behavior has not been tested on a real iPad yet. This section needs a device run before release.

### Damaged data

- [ ] In a test library that has opened at least once, replace `index.json` with a damaged file. The damaged file is
      kept aside and the library opens from the last good copy of the index instead of an empty list. (When the index
      exists but can't be read at all, the app shows a "can't open your library" screen with Try Again and saves
      nothing.)
- [ ] Damage one page's ink file. The page opens blank; when you write on it, the original file is first moved aside
      next to it instead of being overwritten.
- [ ] Damage a notebook's PDF and try to add pages to it. The app refuses instead of overwriting it.

### PDF import and page turning

- [ ] Import a large lecture PDF (hundreds of pages), a scanned PDF and a PDF with a table of contents.
- [ ] Turn pages forward and backward quickly with page curl. Pages appear sharp after a short preview, and backward
      turns are not blurry.
- [ ] Reorder pages in the overview, then turn pages. The correct PDF page shows on each page.
- [ ] Zoom to 4x on a PDF page. It stays sharp.
- [ ] Export a notebook as a PDF and print it. Note how long the interface is blocked (see the known issues below).
- [ ] Bulk import a ZIP and a folder with subfolders. First-level subfolders become OpenLeaf folders.

### Large libraries

- [ ] Use a test library with at least 40 notebooks and 1000 pages (the benchmark seed is a good start).
- [ ] Library launch, search, scrolling and opening notebooks stay responsive.
- [ ] Typing in a sticky note with sync on does not stutter.
- [ ] Watch memory use in Xcode while turning through a long notebook.

## What is not covered

- There are no XCTest unit tests and no UI tests. The Mac checks cover only the logic that builds without UIKit.
- The CloudKit driver (`SyncController.swift`, `SyncApply.swift`) is only tested by hand. Real sync between two iPads
  has not been tested after the Phase 1 performance changes.
- Multi-window use has not been tested on a real iPad.
- VoiceOver has not been tested.
- Known issues that are not fixed yet, so tests may show them:
  - PDF export and printing render all pages on the main thread.
  - Library search extracts the text of scanned PDFs again on the main thread at each launch.
  - Automatic backup keeps a single mirror, with no history.
  - A sticky note, image or tape edited on two iPads: the server version wins and no copy is kept.
  - Signing out of iCloud or changing account discards the sync merge bases.
  - Secondary text in the light theme has too little contrast.
  - The wrong-PIN message is not announced to VoiceOver.
  - Pages can only be reordered by dragging.
  - The onboarding pages overflow at large text sizes.
  - French and Turkish texts mix formal and informal address.
  - Two counters have no plural forms.

## Reporting problems

Report bugs on GitHub: https://github.com/biggypanda/openleaf/issues. Do not attach real notebooks or backups; use a
small test notebook that shows the problem.

For a security problem, use GitHub's "Report a vulnerability" button on the Security tab if it is available. Otherwise
open an issue that only says you have a security report, without details.
