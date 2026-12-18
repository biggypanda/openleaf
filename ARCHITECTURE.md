# OpenLeaf architecture

This document explains how OpenLeaf is built: the targets, the main types and files, where data lives on disk,
which code runs on which thread, and how saving, iCloud sync, backups and the website generator work.

It describes the code on the `gelistirme/faz-1` branch (marketing version 1.1.5, build 14, not released).
The App Store version is 1.1.4. Type and file names below are the names used in the code. Many identifiers,
comments, file names on disk and source strings are in Turkish; English translations are given where it helps.

## Overview

OpenLeaf is an iPad handwriting note app for iPadOS 18 and later. It is written in Swift with SwiftUI for most
screens and UIKit where SwiftUI is not enough (the canvas, the paper view, scenes and quick actions). Apple
frameworks do the heavy lifting: PencilKit for ink, PDFKit for PDFs, CloudKit (`CKSyncEngine`) for iPad sync,
Vision for handwriting search, LocalAuthentication and Security (Keychain) for locks, WidgetKit and App Intents
for widgets and Shortcuts. The app has no third-party dependencies, no server of its own and no accounts.

The local store in the app's Documents folder is the single source of truth. Edits, manual backup and iCloud
sync go through the same `Library` object. Automatic backup reads the store's files directly (after waiting for
pending writes), and the widget reads only a small summary file that the app writes.

## Targets

| Target | Bundle identifier | Contents |
| --- | --- | --- |
| `OpenLeaf` | `io.github.biggypanda.openleaf` | The app: everything under `OpenLeaf/` plus `Shared/` |
| `OpenLeafWidgets` | `io.github.biggypanda.openleaf.widgets` | Widget extension: `OpenLeafWidgets/OpenLeafWidgets.swift` plus `Shared/` |

Both targets have a deployment target of iOS 18.0 and share the app group `group.io.github.biggypanda.openleaf`.
The app also uses the iCloud container `iCloud.io.github.biggypanda.openleaf` (CloudKit for sync, iCloud
Documents for automatic backup).

`Shared/WidgetShared.swift` is compiled into both targets. It holds:

- `WidgetShared`: the app group name, the widget kind and the location of `widget.json` in the app group.
- `WidgetSnapshot`: the small summary the widget shows (title, cover colors, page count, date, locked flag).
- `AppRoute`: the `openleaf://` URLs used by the widget, Control Center and Shortcuts
  (`openleaf://hizli-not` for a quick note, `openleaf://defter/<id>` to open a notebook).
- `QuickNoteIntent` and `IntentInbox`: the quick note intent; in the app, `IntentInbox.handler` delivers it.

The widget extension contains `RecentNotebooksWidget` (the last changed notebooks) and `QuickNoteControl`
(a Control Center control). The extension never reads the library itself, only `widget.json`.

## Main types and files

### App entry and windows

- `OpenLeafApp.swift`: `OpenLeafApp` creates one `Library`, one `AutoBackup`, one `SyncController` and one
  `AppLock`, and passes them to every window through the SwiftUI environment. It reacts to scene phase changes
  (flush and back up on background, retry a blocked index load on activation) and to
  `protectedDataDidBecomeAvailableNotification`. `WriteHealth` turns store write failures into a banner and an
  alert (shown at most every five minutes, only in the front window).
- `QuickActions.swift`: `LastOpened` (last notebook and last page per notebook, in `UserDefaults`), `QuickAction`
  (Home Screen quick actions) and the `AppDelegate`/`SceneDelegate` pair that receives them per scene.
- `OpenEditors.swift`: multi-window support (see [Several windows](#several-windows)).
- `CoverWindow.swift`: shows lock screens in a separate window of the scene, above everything else, including
  sheets SwiftUI presents.

### Library and storage

- `Models.swift`: the data model and `Library`.
  - `Notebook` (id, title, cover, paper, size, kind, pages, favorite, trashed, dates, `pdfFile`, `pdfAspect`,
    `folder`, `locked`, `templatePages`) and `Page` (id, `pdfPage`, sticky `notes`, `images`, `tapes`,
    `bookmarked`, `syncMark`). Ink is not part of `Page`; it lives in its own file.
  - `LossyList` decodes a list and skips entries it can't decode, so one unknown notebook from a newer version
    does not make the whole index unreadable.
  - `Library` is a `@MainActor @Observable` class. It holds the notebooks and folders in memory, a
    `DrawingCache` (a size-limited LRU cache of page ink), text caches for search, and the hooks used by backup
    (`onChange`) and sync (`onSyncChanges`). All edits go through it: `create`, `update`, `deleteForever`,
    `duplicate`, `saveDrawing`, `setNotes`, `insertPage`, `movePage`, `duplicatePage`, `deletePage`, and so on.
- `Storage.swift`: `NotebookStore`, the file store under `Documents/OpenLeaf`, and `LegacyMigration`, which moves
  the single-file save of the first version (`yaprak-kutuphane.json`) into the current layout and keeps the old
  file as `yaprak-kutuphane.eski.json`. A folder from the app's old name (`Documents/Yaprak`) is renamed.
- `IndexFile.swift`: `IndexFile.load` reads `index.json` and tells four cases apart: `missing` (fresh install),
  `loaded`, `corrupt` (and no good copy), and `unreadable` (the file exists but can't be read right now, for
  example when the app was started in the background before the iPad was first unlocked). It depends only on
  Foundation so it can be checked on the Mac.

### Editing

- `DocumentView.swift`: the note-taking screen, the toolbar (`ToolbarCapsule`, `ToolMenu`, `MoreMenu`), sharing,
  printing and export actions. It registers the open notebook with `Library` for its window.
- `Canvas.swift`:
  - `PaperUIView` draws the paper pattern or the PDF page under the ink. PDF pages are shown as a screen-size
    bitmap, with vector tiles (`InstantTiledLayer`) on top when zoomed in.
  - `OpenLeafCanvas` is a `PKCanvasView` subclass. Ink is stored in canonical page coordinates and mapped to
    the screen, so pages look the same at any window size and zoom.
  - `CanvasRepresentable` and its `Coordinator` connect the canvas to SwiftUI, debounce saves and handle
    Apple Pencil, gestures and page changes. `CanvasController` exposes undo, redo, flush and text recognition
    to the toolbar. `PageCurl` is the book-style page turn.
- Page content: `StickyNotes.swift`, `PageImages.swift` (images stored as `img-<id>.jpg`), `Tapes.swift`,
  `DateStamp.swift`, `Highlighter.swift`, `PenColors.swift`, `QuickPalette.swift` (Apple Pencil Pro squeeze menu),
  `PageOverview.swift` (thumbnail grid with drag-to-reorder).
- Paper: `Templates.swift` (built-in templates drawn as patterns), `UserTemplates.swift` (`TemplateShelf`: the
  user's own templates, see [On-disk layout](#on-disk-layout)).

### PDF

- `PDFSupport.swift`:
  - `Library.importPDF`, `insertPDF`, `appendPDF`: import a PDF as a notebook or add its pages to one. PDF
    additions to the same notebook run one after another (`pdfAppendTail`). Searchable text is extracted on a
    serial background queue and written to `text.txt`.
  - `PDFRender` and `PageRenderer`: draw a PDF page, or a full page with paper, PDF, ink and items.
  - `PageThumbRenderer`, `ThumbCache`, `NotebookThumb`: thumbnails.
  - `PDFExporter`: exports a notebook or a single page as PDF or image, and prints.
- `PDFContents.swift`: reads a PDF's outline as a flat table of contents.

### Search

- `Library.matches` and `Library.searchText` (`Models.swift`): search in title, subtitle, PDF text and
  handwriting. Locked notebooks are found only by title and subtitle.
- `InkIndex.swift`: `InkIndex`, the per-notebook handwriting search index (`ink.json`). Each page entry is keyed
  by the ink file's size and modification date, so stale pages are found without reading the ink.
- `InkSearch.swift`: `InkRecognizer` renders a page's ink and reads it with Vision on the device.
  `Library.scheduleInkIndex` and `indexAllInk` update the index in the background; the full scan starts once,
  about five seconds after launch.
- `HandwritingText.swift`: "copy as text" for handwriting. On iPadOS 27 it uses PencilKit's recognizer;
  otherwise Vision.

### Locks

- `PinCode.swift`: `PinCode` (six ASCII digits), `PinHash` (salted PBKDF2-SHA256), `PinAttempts`.
- `PinLock.swift`: `PinKeychain` stores the PIN hash in the Keychain with
  `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, so it stays on this iPad and is not part of backups or sync.
  `PinGate` is the single place that asks for authentication: the OpenLeaf PIN if it is turned on, otherwise
  Face ID, Touch ID or the iPad passcode. `PinPadHost` is the PIN pad.
- `AppLock.swift`: `AppLock` asks for authentication on launch and when the app returns from the background.
- `NotebookLock.swift`: `NotebookLock` and `NotebookLockCover` for single-notebook locks.

Locks hide content inside the app. They do not encrypt files. The notebook's files on disk, its automatic and
manual backups and its sync records are the same whether it is locked or not. `Notebook.locked` is stored in
`index.json` and synced as a flag. Locked notebook titles stay visible in the library by design; on the Home
Screen quick actions and in widgets, titles of locked notebooks (and of all notebooks while the app lock is on)
are hidden. Shortcuts, Siri and Spotlight are offered no locked notebooks, and no notebooks at all while the app
lock is on. Text copied from a locked notebook goes on the pasteboard as local-only with a
two-minute expiry.

### Import

- `ZipReader.swift`: a streaming ZIP reader (stored and deflate, ZIP64) built on Foundation and Compression.
  Entries are unpacked to disk piece by piece, not loaded into memory. Encrypted entries and unsafe paths are
  refused.
- `BulkImport.swift`: `ImportPlan` maps a ZIP, a folder or a set of PDFs to notebooks and OpenLeaf folders (the
  first subfolder level becomes a folder). `Library.importBatch` imports the plan and holds sync notifications
  until the end (`beginSyncBatch` / `endSyncBatch`).
- `MigrationGuide.swift`: the "Move from another app" guide.

### Backup and sync

- `BackupEngine.swift`: the file-by-file mirror used by automatic backup, and per-notebook restore. Foundation
  only.
- `AutoBackup.swift`: `AutoBackup` (destination, triggers, status, restore, copy one notebook out of a backup)
  and `DeletedNotebooks`. `AutoBackupView.swift` is its settings sheet.
- `Backup.swift`: `LibraryBackup`, the single-file manual backup (`.openleafyedek`), and restore.
- `SyncMerge.swift`: pure sync logic (data model, diff, three-way merge, delete and rescue rules). Foundation and
  CryptoKit only.
- `SyncState.swift`: `SyncStateStore`, the sync state kept on the device.
- `SyncRecords.swift`: conversion between sync metadata and `CKRecord`. The only file that builds records.
- `SyncController.swift`: `SyncController`, the `CKSyncEngine` driver.
- `SyncApply.swift`: applies fetched and sent changes to the library.
- `LibrarySync.swift`: the `Library` side of sync (snapshot, diff, remote apply, conflict copies, rescue).
- `SyncView.swift`: sync section of the backup menu and sync notices.

### System integration

- `AppIntents.swift`: `NotebookEntity`, `NotebookQuery`, `OpenNotebookIntent`, `OpenLeafShortcuts` (App Shortcuts
  for quick note and open notebook) and `WidgetSnapshotWriter`, which writes the four most recently changed
  notebooks to `widget.json` (only when it changed) and reloads the widget timeline.
- Intents, quick actions and widget links all end up in `QuickAction.deliver`, which opens the right window.
  `OpenLeafApp.refreshHomeScreen` updates quick actions, the widget snapshot and App Shortcut parameters when the
  app goes to the background and whenever a lock changes.

### Other screens and support

`LibraryView.swift` (library), `NewNotebookSheet.swift`, `CoverView.swift`, `Theme.swift` (design tokens `Y`),
`Onboarding.swift`, `WhatsNew.swift`, `PrivacyView.swift`. String catalogs: `Localizable.xcstrings`,
`InfoPlist.xcstrings`, `AppShortcuts.xcstrings`. `PrivacyInfo.xcprivacy` is the privacy manifest.

### Measurement

- `Perf.swift`: one `OSSignposter` named `perf` (Points of Interest). Intervals: `Library.save`,
  `Sync.snapshotDiff`, `Index.write`, `PDF.render` (tagged main or background, with the pixel size).
- `Benchmark.swift`: compiled only in Debug builds for the simulator. Launch argument `-OLBenchSeed` adds
  synthetic notebooks and a generated PDF to the simulator library (meant for an empty one; it does nothing if
  the benchmark notebooks are already there); `-OLBench` runs the measurements and
  logs `OLBENCH ...` lines.

## On-disk layout

### Local store

```
Documents/OpenLeaf/
  index.json                    library index: notebooks, page lists, notes, tapes, image positions (no ink)
  index-onceki.json             copy of the last index that decoded completely (this device only)
  index-kurtarma-<time>.json    copy of an index that could not be fully decoded (kept aside, never deleted)
  folders.json                  folders
  Defterler/<notebook-id>/
    <page-id>.drawing           a page's ink (PencilKit data, canonical coordinates)
    <page-id>.drawing.okunamadi-<time>   ink that could not be read, moved aside before a new save
    source.pdf                  the notebook's PDF (imported PDF, PDF pages added later, user template pages)
    text.txt                    the PDF's searchable text
    img-<id>.jpg                images placed on pages
    thumb.png                   library thumbnail
    ink.json                    handwriting search index (this device only, excluded from iCloud device backup)
  Sablonlar/
    index.json                  the user's template list
    <template-id>.pdf           one single-page PDF per template
```

Notes:

- A user template applied to a notebook is copied into that notebook's `source.pdf`, so sync, backups and PDF
  export carry it without extra work. The `Sablonlar` shelf itself stays on this iPad.
- `thumb.png` and `ink.json` are left out of automatic and manual backups. After a restore, thumbnails are
  drawn again and the handwriting index is rebuilt on the device by the background scan.

### Outside Documents

```
Library/Application Support/
  OpenLeaf-Esitleme/            sync state: meta.json, notebooks.json, pages.json, folders.json, fields.json,
                                engine.json, refetch.json, placeholders.json, redirects.json
  yedek-durum-icloud.json       what automatic backup already copied (one file per destination)
  yedek-durum-folder.json
App group container:
  widget.json                   widget summary (no content; no titles for locked notebooks)
UserDefaults:                   settings, last opened notebook and page, the list of permanently deleted
                                notebooks (`yedek.silinenler`), backup destination and folder bookmark
Keychain:                       the PIN hash (this device only)
```

### Automatic backup destination

Each device writes to its own folder, so two iPads never overwrite each other:

```
<iCloud container>/Yedekler/<device-id>/           iCloud (not under the container's Documents, hidden from Files)
<chosen folder>/OpenLeaf Yedekleri/<device-id>/    a folder picked in Files
  cihaz.json                device id, name, app version, last change, notebook count
  index.json, folders.json
  Defterler/<notebook-id>/  ink, PDF, text and images (no thumbnails, no ink.json)
```

## Threading model

- **Main actor.** `Library`, `SyncController`, `AutoBackup`, `AppLock`, `TemplateShelf` and all views are
  `@MainActor`. All in-memory library state changes on the main thread.
- **Store queue `openleaf.depo`.** `NotebookStore` owns one serial queue (QoS user-initiated). Every file write
  is queued there and written atomically. Reads that the UI needs right away (`loadIndex`, `readDrawing`,
  `readText`) run synchronously on the same queue, so a read always sees earlier writes and never a half-written
  file. `flush()` waits for the queue to drain. The failure counter and failing paths are touched only on this
  queue; the write generation numbers below are guarded by a lock.
- **Superseded index writes.** `writeIndex` and `writeFolders` take a generation number under a lock. When a
  queued write's turn comes and a newer one is already waiting, the older one is skipped: in-between states are
  not encoded, and the newest still runs in order after the earlier file writes.
- **Other serial queues.**
  - `openleaf.paper.render`: full-size PDF page bitmaps for the canvas, one at a time.
  - `openleaf.kucukresim`: page thumbnails for the overview.
  - `openleaf.kapak`: library cover thumbnails.
  - `openleaf.pdf-text`: PDF text extraction on import.
  - `openleaf.el-yazisi`: handwriting recognition for the search index (QoS utility).
  - `openleaf.yedek`: automatic backup runs.
  - `openleaf.sync.state`: `SyncStateStore` reads and writes.
- **Detached tasks.** Manual backup (`makeBackup`) and manual restore (`restoreBackup`) read and write files in
  `Task.detached`; only the final move into place and the library update happen on the main actor.
- **CloudKit.** `CKSyncEngine` calls the delegate off the main actor. `SyncController.handleEvent` turns each
  event into a `Sendable` summary (`SyncPrepared`, `SyncFetched`, `SyncSent`) and applies it on the main actor.

### PDF rendering while turning pages

`PaperUIView` keeps a small cache (three bitmaps) for the open page and its neighbors. The neighbors are the
PDF pages of the notebook's previous and next pages (`neighbors`), not the next pages in the PDF file, because
notebook order can differ from file order. When a page turn finds no cached bitmap, it draws a 0.3x preview on
the main thread and renders the full-size bitmap on `openleaf.paper.render`. Backward page curls set
`sharpOnMiss`, which renders full size right away so the animation is not blurry.

## Save flow

1. A stroke changes the canvas. The canvas coordinator waits 0.4 seconds after the last change, then calls
   `Library.saveDrawing` with the page's canonical ink data. Pending ink is also flushed before page changes,
   before sync applies remote changes, when the document closes and when the app goes to the background.
2. `saveDrawing` ignores saves for pages that no longer exist. If the page's ink file could not be read
   earlier (`damagedInk`), the original file is first moved aside; if that fails, nothing is written.
3. The ink goes into `DrawingCache` and is queued as one file write for that page only. The notebook's
   `modified` date changes through `update`, which calls `save()`.
4. `save()` does nothing while the index is unavailable. Otherwise it queues `writeIndex`, calls `onChange`
   (automatic backup) and `requestSync()`.
5. Thumbnail (1.2 s) and handwriting index (4 s) updates are scheduled after the change.

On background, `Library.flush()` flushes all open editors, takes the pending sync diff, renders pending
thumbnails and waits for the store queue.

### Protected start

If `index.json` exists but can't be read, `Library` sets `indexUnavailable`. The library looks empty, but no
index or folder file is written, sync does not start and automatic backup does not run. `reloadIfUnavailable()`
tries again when protected data becomes available and when the app becomes active. When the index is corrupt,
it is copied aside and the app opens from `index-onceki.json`; if there is no good copy, the library opens
empty while the notebook folders stay on disk. An index that only partly decoded is copied aside
and does not replace the good copy.

### Write failures

`NotebookStore.attempt` records failing paths. A failure posts `writeFailed`; when every failing path has been
written again, `writeRecovered` posts and the banner goes away. Sync reads `failureCount` and does not move its
base or engine state forward if a change it applied could not be written.

## Sync flow

Sync is off by default. When on, it uses a `CKSyncEngine` on the user's private CloudKit database, in a zone
named `OpenLeaf`, with four record types: `Notebook`, `Page`, `Folder` and `File` (PDFs and images; file record
names are `<notebook-id>/<file name>`). Ink travels as an asset of the page record. The rule that guides the
design is that no ink is lost silently.

### Local changes out

1. `SyncController` sets `Library.onSyncChanges` when it starts and seeds `lastSnapshot` with
   `seedSyncBaseline()`. While sync is off, the hook is nil and no snapshots are taken.
2. A `SyncSnapshot` holds metadata for every notebook (trashed included), page and folder, plus hashes of ink
   and files. Hashes are cached (ink by cache version, files by path, size and date).
3. `save()` and `saveFolders()` call `requestSync()`, which marks a change as pending and starts a single
   0.4-second timer (`Library.syncDelay`). Later saves do not push the timer back, so continuous writing still
   sends a diff at regular intervals.
4. `flushPendingSync()` takes the diff now. It runs when the timer fires, before every remote change is applied,
   when sync stops, and in `Library.flush()`.
5. `notifySync()` builds a new snapshot, computes `SyncMerge.diff(old:new:)`, stores the new snapshot as
   `lastSnapshot` and passes the changes to `SyncController.enqueue`, which adds pending saves and deletes to the
   engine. Records are built only when the engine asks for a batch (`nextRecordZoneChangeBatch`).
6. Bulk operations wrap their work in `beginSyncBatch` / `endSyncBatch` and send one diff at the end.

### Echo rule

Everything applied from the server is also written into `lastSnapshot` (`patchSync`), so the next local diff
does not send the same change back. Because `flushPendingSync()` runs before each remote apply, `lastSnapshot`
matches the local state when it is patched, and a pending local change is not swallowed.

### Remote changes in

`applyFetched` first flushes open editors, then applies deletions, then folders, notebooks and pages, then
rescued orphans, then files. Each record is merged three ways against the base stored in `SyncStateStore`:

- Notebook and folder metadata: field-by-field merge (`mergeNotebook`, `mergeFolder`, `mergeOrder` for page
  order).
- Page ink: `resolveInk` compares base, local and server hashes. If both sides changed, this device's ink goes to
  a conflict copy page and the server's ink goes on the page (`insertConflictCopy`). A locked notebook's conflict
  copy stays locked.
- Sticky notes, images and tapes: merged per item; when the same item changed on both sides, the server wins.
- A page edited on one iPad and deleted on another is rescued; pages written into a notebook that was deleted
  here are gathered into a new notebook.

Bases only move forward after the local write succeeded. Placeholders, held records, refetch names and
redirects in `SyncStateStore` handle records that arrive out of order or can't be read yet.

### Start and stop

`startIfEnabled()` does nothing while the index is unavailable. On start the controller checks the iCloud
account (a different account stops sync), fixes duplicate page ids left by older versions, seeds the baseline,
and enqueues what changed since the stored bases. A resume that would delete a suspiciously large share of
notebooks holds the deletes. Deletes are not sent until a fetch has completed. Turning sync off keeps the engine
state and bases; an account change or deleted cloud data stops sync and resets its state, keeping local data.

## Backup flow

### Automatic backup

- `Library.onChange` calls `AutoBackup.noteChange()`. A backup runs 60 seconds after the last change, or at the
  latest 300 seconds after the first change during continuous writing, and when the app goes to the background
  (inside a background task that can be cancelled).
- `backUpNow()` does nothing while the index is unavailable. It runs `BackupEngine.backUp` on `openleaf.yedek`
  after `store.flush()`.
- `BackupEngine.backUp` only reads the local store. It copies files whose size or date changed since the last
  run (recorded in `yedek-durum-*.json`), through a staging folder, with file coordination for iCloud. A
  notebook is removed from the backup only if it is in `DeletedNotebooks`, the list of notebooks the user deleted
  permanently. Notebooks in the backup but not on the device are kept and merged into the backup index.
  `index.json` is written last, so an interrupted backup leaves the previous one valid. `cihaz.json` is written
  only when something changed.
- The backup is a single mirror per device; it keeps no history.
- Restore (`AutoBackup.restore`) adds only notebooks that are missing locally. Each notebook is copied with
  `BackupEngine.restoreNotebook`, which refuses a notebook whose required files are missing and never overwrites
  an existing local file. A notebook that fails to restore is not added, and a notebook directory created for it
is removed.
- `restoreCopy` copies one notebook out of a backup as a new notebook with new notebook and page ids and a
  "(from backup)" title suffix, and keeps it locked if the original is locked here.
- After a restore, folder backup is not turned on by itself while locked notebooks exist.

### Manual backup

`Library.makeBackup()` flushes, then packs the index, folders and each notebook's files into one binary property
list (`LibraryBackup`, extension `.openleafyedek`) off the main thread. Notebooks with unreadable files are
reported as incomplete. `restoreBackup(from:)` decodes in the background, stages each new notebook in a hidden
folder, and moves it into place only when all its files were written. Existing notebooks and files are never
overwritten. Restored notebooks whose PDF was missing from the backup are counted and reported.

## Several windows

The app supports several iPad windows (Split View, Stage Manager). All windows share one `Library`. Each window
shows at most one document. `Library.openEditors` maps a scene's persistent identifier to the open notebook and
a flush closure. When a notebook is already open in another connected window, that window is brought to the
front instead of opening a second copy (`scene(showing:except:)` and `SceneActivation.activate`). This prevents
one window's stale canvas from overwriting another's ink. `flushOpenEditors()` saves pending ink in every window
before sync applies remote changes. PIN prompts appear only in the window that asked; the write-failure alert
appears only in the front window, while the banner shows in every window.

Multi-window behavior has not been tested on a real iPad.

## Website generator

The website lives in `website/` and is separate from the app.

- `build.mjs` is a small static site generator in Node.js. It renders `src/templates/index.html` and
  `privacy.html` with the partials `_head.html`, `_bar.html` and `_foot.html` for three languages (English at
  `/`, Turkish at `/tr/`, German at `/de/`), using texts from `src/i18n/<lang>.json`.
- The template syntax is minimal: `{{key}}` (escaped), `{{{key}}}` (raw HTML), `{{#each list}}...{{/each}}` and
  `{{> partial}}`. A missing text key stops the build with an error.
- The home page gets a JSON-LD `SoftwareApplication` block. `sitemap.xml` lists every page with hreflang
  alternates and a `lastmod` taken from the last git commit touching `src/` (today's date if git is not
  available). `robots.txt` is generated.
- CSS, JS, images, static files, GSAP and two font families (from npm) are copied into `dist/`, which is
  uploaded to the web host.
- `serve.mjs` serves `dist/` on `http://localhost:4321` and rebuilds when `src/` changes.

Use `npm run build` and `npm run dev`.

## Checks

There are no XCTest or UI test targets. Logic that does not need UIKit is kept in Foundation-only files and
checked by small command-line programs in `Tests/`, built with `swiftc` on the Mac:

| Check | What it covers |
| --- | --- |
| `BackupEngineCheck` | Backup mirror and restore rules |
| `IndexFileCheck` | Index loading when `index.json` is missing, damaged or unreadable |
| `SyncCheck` | Sync diff and merge logic |
| `SyncRecordsCheck` | CloudKit record conversion round trips |
| `ZipReaderCheck` | ZIP reader |
| `ImportPlanCheck` | Bulk import plan |
| `InkIndexCheck` | Handwriting index updates |
| `PDFContentsCheck` | PDF table of contents |
| `PinCheck` | PIN format, hashing and the wait after wrong attempts |

Example:

```bash
swiftc OpenLeaf/BackupEngine.swift Tests/BackupEngineCheck/main.swift -o /tmp/backup-check && /tmp/backup-check
```

`README.md` lists the commands for five checks. The comment at the top of `BackupEngineCheck`,
`ImportPlanCheck`, `IndexFileCheck`, `PinCheck`, `SyncCheck` and `ZipReaderCheck` also gives the command;
`InkIndexCheck`, `PDFContentsCheck` and `SyncRecordsCheck` have no written command yet. On this branch the app builds
for the simulator and all nine checks pass. Real two-iPad sync after the latest sync changes, multi-window on a
device, and VoiceOver have not been tested.

## Known limits

Architecture-related issues that are known and not fixed yet (accessibility and translation issues are tracked
separately):

- PDF export and printing render all pages on the main thread.
- Library search extracts text again from scanned PDFs (no text layer) on the main thread on each launch.
- Automatic backup is a single mirror without history.
- When the same sticky note, image or tape is edited on two iPads, the server's version wins and no copy is kept.
- Signing out of iCloud or changing account discards the merge bases.
