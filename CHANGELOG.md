# Changelog

All notable changes to OpenLeaf are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). OpenLeaf uses plain version numbers (1.1.4, 1.1.5 and so on). The App Store version is the reference.

About dates: the only App Store release date recorded here is for 1.1.4 (6 December 2026). Release dates for earlier versions are not kept in the repository. For those versions, the date shown is the day the version number was set in git, not the day the version reached the App Store. Version 1.1.3 also has a git tag (`v1.1.3`).

## Unreleased

This is the work on the local branch `gelistirme/faz-1` (Phase 1 of the development plan), branched from `main` at a822e67. It has not been pushed or released. The project version is still 1.1.5 (build 14), so these changes will ship together with the 1.1.5 changes listed in the next section, or in a later version.

The work covered data safety, locks, backups, multiple windows and performance.

### Added

- A "can't open your library" screen with a Try Again button. It appears when the library index can't be read, and the app tries again on its own when the iPad's protected data becomes available and when the app becomes active.
- Each automatic backup that the app finds now lists its notebooks. You can copy one of them back as a new notebook. The local notebook and the backup both stay as they are. Copies of locked notebooks stay locked.
- Saving and restoring a backup file (`.openleafyedek`) shows a progress overlay.
- Deleting a notebook forever from the trash now asks first and says where else the notebook disappears (automatic backup, iCloud).
- A banner that stays visible while any change can't be saved (usually because storage is full). It goes away once every affected file has been written again.
- Developer tools: a benchmark for Debug simulator builds (`-OLBenchSeed` creates test notebooks and a test PDF, `-OLBench` prints timings), in `OpenLeaf/Benchmark.swift`. Also `os_signpost` intervals for `Library.save`, `Sync.snapshotDiff`, `Index.write` and `PDF.render`, in `OpenLeaf/Perf.swift`.
- A new Mac check program, `Tests/IndexFileCheck`, for reading the library index.

### Changed

- Several iPad windows can be used at once. A notebook opens in only one window: if it is already open somewhere else, that window comes forward. Sync saves every open editor, not only the last one opened. Quick actions, widget links and app links go to the window that received them. Onboarding, What's New and backup prompts appear in one window per launch.
- An open notebook closes in its window (after its last stroke is saved) when another window or sync moves it to the trash.
- Saving and restoring backup files now runs in the background instead of on the main thread.
- The restore offer names the backup folder when the backup is not in iCloud.
- Performance: the library index and folder list skip writes that a newer write will replace anyway. The latest list is always written.
- Performance: while you edit, sync compares library snapshots at most every 0.4 seconds instead of on every save. A pending comparison is always finished before a remote change is applied, when sync stops, and when the library is flushed.
- Performance: PDF notebooks prepare the PDF pages of the real previous and next notebook pages, even when the page order differs from the PDF file. If a page is not ready during a page turn, a quick preview is drawn first and the full page follows in the background. Turning back with the page curl still draws the full page at once.
- Measured on a test copy (45 notebooks, 1234 pages) on an iPad Pro 11-inch (M4), with sync on: 20 saves went from 277 ms to 14.6 ms, and the main-thread cost of one save went from 13.6 ms to 0.03 ms. A full-page PDF render still takes about 22 ms, but it no longer runs on the main thread during page turns. In the simulator, the same 20 saves went from 358 ms to 11.6 ms.
- Website: the FAQ and privacy texts (English, Turkish, German) now describe the 1.1.4 features. They no longer say that iPad sync is coming soon, and they state that a lock hides a notebook but does not encrypt it. The site build adds app data in JSON-LD format, image alt text for link previews and a `lastmod` date in the sitemap. This website update is already live.

### Fixed

- If the library index (`index.json`) could not be read, for example right after a restart before the iPad was unlocked, the library opened empty and the next save could replace the real index with an empty list. Now the app keeps the last fully read index aside and restores from it when the index is damaged. While the index can't be read, the app does not save, and sync and automatic backup do not start. The folder list gets the same treatment.
- Adding pages from a PDF or a custom template could replace a notebook's PDF with a nearly empty file if the existing PDF couldn't be opened (still downloading from iCloud, damaged or locked). The app now stops with a message and leaves the notebook unchanged. Two quick adds to the same notebook now run one after another, so neither loses pages.
- A page whose ink file couldn't be read opened blank, and the first new stroke overwrote the original file. The original file is now moved aside within the notebook folder before the first save. If it can't be moved, nothing is written.
- Restoring a notebook no longer deletes the old file before the new one is in place. If replacing a file fails, the old file is put back. Restores from an automatic backup refuse incomplete copies, such as a PDF notebook without its PDF.
- Backup files (`.openleafyedek`) now name notebooks with missing files instead of leaving them out without a word. Restoring a backup file reports notebooks that could not be written and keeps the handwriting when the PDF is missing.
- A write failure showed one alert per launch and then nothing. The alert now repeats at most every five minutes while the problem lasts. Adding a PDF on a full disk now says so instead of calling the file damaged.
- A deleted notebook's folder is no longer recreated when an image or PDF insert finishes after the deletion.
- Starting a restore while another one runs now reports that a restore is busy instead of saying everything is already there.
- Deleting a backup now reports errors. The background task for backups ends when its time runs out.
- `Tests/BackupEngineCheck` builds on its own again. It had stopped compiling in 1.1.4.

### Security

These changes tighten the app lock, notebook locks and the OpenLeaf PIN. As before, a lock hides content inside the app. Notebook files are not encrypted, and backups and sync include locked notebooks.

- Lock screens and the PIN pad now sit above everything else in the app, including sheets and file pickers.
- Setting or changing the OpenLeaf PIN now needs authentication. Without a device passcode, setting a first PIN is refused while something is already locked.
- Turning off the app lock, saving a backup that holds locked notebooks, folder backups, deleting another device's backup, and renaming, trashing or deleting a locked notebook now ask you to unlock first. Without a device passcode, the app tells you why instead of doing nothing.
- Home Screen quick actions, the widget and Shortcuts no longer show locked notebook titles, and show no titles at all while the app lock is on. In the library, locked notebook titles stay visible on purpose.
- Lock settings are read only after the iPad's first unlock after a restart. A Keychain read that fails for the moment no longer turns the PIN off. If the PIN is missing on this iPad (for example after restoring a backup), locks fall back to device authentication.
- A locked whiteboard's sync conflict copy is now locked too.
- Text copied from a locked notebook stays on this iPad (no Universal Clipboard) and is removed from the clipboard after two minutes.
- After a restore, automatic backup to a folder is turned on only if no notebook is locked. Backup to iCloud is not affected.
- The privacy screen in the app says plainly that locks hide content but don't encrypt it.

### Testing status

- The app builds for the simulator.
- All 9 Mac check programs in `Tests/` pass: BackupEngineCheck, ImportPlanCheck, IndexFileCheck, PinCheck, SyncCheck, ZipReaderCheck, InkIndexCheck, PDFContentsCheck and SyncRecordsCheck. The project has no XCTest or UI tests.
- Not tested yet: iCloud sync between two real iPads after the performance changes, several windows on a real iPad, and VoiceOver.

### Known issues

These were found in the Phase 1 audit and are not fixed yet:

- PDF export and printing draw all pages on the main thread.
- Library search extracts the text of scanned PDFs again on the main thread at each launch.
- Automatic backup is a single mirror without older versions.
- If the same sticky note, image or tape is edited on two iPads, the iCloud copy wins and no conflict copy is kept.
- Signing out of iCloud or changing the account discards the saved sync merge state.
- Secondary text in the light theme has too little contrast.
- VoiceOver does not announce the wrong-PIN message.
- Pages can be reordered only by dragging.
- The first-launch tour overflows at large text sizes.
- The French and Turkish translations mix formal and informal address.
- Two counters lack plural forms.

## 1.1.5 (not released)

These changes are on `main` (pull requests #27, #29 and #31) but have not been released. App Store version 1.1.4 does not include them. The project sets version 1.1.5 (build 14).

### Added

- A "Recent notebooks" widget (small and medium) and a Control Center control that starts a quick note.
- App Intents and App Shortcuts for a quick note and for opening a notebook.
- An `openleaf://` URL scheme for a quick note and for opening a notebook.
- Your own templates from a PDF page or an image. "Change Paper" applies a built-in paper or template to every page of a notebook. You can add a page with the same template or from a template.
- Copy handwriting as text from the share menu. On iPadOS 27 this also works for a lasso selection. Recognition uses PencilKit on iPadOS 27 and falls back to the Vision framework on earlier versions.
- A table of contents for PDFs in the page overview.
- PDF links work: page links jump to the page, and web links ask before opening. Links in PDF pages added to an existing notebook point to the right pages.
- Tap with two fingers to undo and with three fingers to redo. A percentage badge shows the zoom level.
- Felt-tip and crayon pens, shown in a pen grid. Each notebook remembers the last pen you used.
- Insert today's date as a stamp in the ink color.
- Six highlighter colors (yellow, green, pink, blue, orange, purple). Tap the active highlighter to choose. Yellow stays the default.
- A "Privacy and your data" screen, and the last backup time in the backup menu.
- A privacy manifest (`PrivacyInfo.xcprivacy`).
- Entry points for moving from another app in the first-launch tour and in the empty library.
- A What's New screen for 1.1.5. All new text is translated into the seven app languages.

### Changed

- The handwriting search index is excluded from the iPad's device backup.
- Locked notebooks show no title in the widget.

### Fixed

- An open page now redraws when its paper or template changes.

## 1.1.4 - 2026-12-06

Released on the App Store on 6 December 2026. The version number (build 14) was set in git on 2026-11-29.

### Added

- Sync across iPads with iCloud, using CKSyncEngine. It is off until you turn it on from the menu. Changes from two iPads are merged. When the same page's ink changes on both, a conflict copy is kept instead of losing either version.
- Handwriting search. The Vision framework reads each page's ink on the iPad, in the background, and library search finds those words too. The text stays on the iPad: it is not synced and not included in OpenLeaf backups. Locked notebooks are left out of search.
- Lock a single notebook with Face ID, Touch ID or the iPad passcode (#18). Touch and hold the notebook and choose "Lock Notebook". Locked notebooks need authentication to open, share as PDF, duplicate or unlock. The lock state syncs.
- OpenLeaf PIN (#19). If you like, locks open with your own 6-digit PIN instead of the iPad passcode. The PIN is stored as a hash in this iPad's Keychain and does not leave the device. Wrong attempts lead to growing delays. "Forgot PIN" resets it with the iPad passcode.
- Vertical page turning, an option in the notebook's ⋯ menu (related to #13). Pull up past the end of a page to open the next one, and pull down past the top to open the previous one.
- A Seyès paper template, the large grid used in French school notebooks.

## 1.1.3

Tagged `v1.1.3` in git on 2026-11-28 (build 13).

### Added

- Move all your notebooks from GoodNotes, Notability or any app that exports PDFs in one go. Send the exported ZIP, folder or PDFs to OpenLeaf from the share sheet, and your folders are kept.
- "Import" takes several PDFs, ZIPs and folders at once and shows progress and a summary. "Move from another app" in the menu walks you through it.
- Rename a notebook: touch and hold it and choose "Rename" (#14).
- Lock an image in place on a page, so it doesn't move or resize while you write on it.
- A What's New window, shown once to people who update.
- A "Rate on the App Store" link in the feedback menu.

### Changed

- The rating prompt now appears to people with at least one notebook who have closed a notebook three times. It still appears at most once per version.

### Fixed

- PDF pages looked pixelated and page turns stuttered on slower iPads. Each PDF page is now drawn once at screen resolution, and the previous and next pages are prepared in the background.

### Security

- The ZIP reader used for imports protects against archive entries that try to write outside the import folder.

## 1.1.2

The version number (build 11) was set in git on 2026-11-21.

### Added

- Add pages from a PDF to an existing notebook from the "Add page" menu. The pages go right after the current page.
- Share a single page as an image or PDF, or print it.
- Bookmark pages, and show only bookmarked pages in the page overview.
- Drag an image from Files or Safari onto a page, or paste a copied image.
- Go to page: tap the title or press ⌘G. Every notebook opens where you left off.
- Lock the app with Face ID, Touch ID or the iPad passcode.
- Home Screen quick actions: your last notebook and a quick note.
- Report a bug on GitHub or visit the Reddit community from the menu.

### Changed

- Smoother page overview and page turning in long notebooks. Thumbnails are drawn in the background and drawings are cached in memory.

## 1.1.1

The version number was set in git on 2026-11-17 (build 9, then build 10).

### Fixed

- A notebook card stayed lifted for a few seconds after choosing an action from its long-press menu in the library.
- Your last stroke is saved right away when the app goes to the background.
- If the iPad runs out of storage and a change can't be saved, you now see a warning.
- If the library file gets damaged, every readable notebook still opens and nothing is deleted. Damaged entries are skipped and the original file is copied aside.
- Duplicating a page now copies its images too.
- Ink sometimes looked half drawn the first time a notebook opened.
- Rotating the iPad no longer marks a notebook as changed.
- Permission for an outdated backup folder is renewed.
- The library subtitle is no longer cut off in long translations.
- No more wrong save warning for a deleted notebook.
- Titles and labels follow the iPad's text size setting.

## 1.1

The version number was set in git on 2026-11-17 (build 7, then build 8).

### Added

- Automatic backup to your own iCloud or to a folder you choose in Files (for example Google Drive, Dropbox, OneDrive or a USB drive). It is off until you turn it on. Only changed files are copied, and each device has its own backup folder.
- On a new iPad or after reinstalling, the app finds your backup and asks whether to restore it.
- A first-launch tour, which can be opened again from the menu.
- A theme setting (system, light, dark), so you can write on white pages even when the iPad is in dark mode.
- Six holiday covers: tartan, snowflake, pine forest, kraft stars, gold polka dot and candy cane.
- Any pen color from a grid, a spectrum or a hex code, with five favorite colors of your own.
- Spanish, French, Italian and Brazilian Portuguese.

### Changed

- The toolbar moved to the top of the page, away from your writing hand, and can be hidden.
- Focus mode is now "Full screen", with a visible button.

## 1.0.3

The version number (build 6) was set in git on 2026-11-13.

### Added

- Tape: cover parts of a page with a strip or a box and tap to reveal them.
- Page templates: Cornell, graph paper, music staves, weekly plan, timetable, topic tracker and mock exam review.
- A ruler in the toolbar.
- A request for an App Store rating, at most once per version.

### Changed

- Searchable PDF text is extracted in the background, so large PDFs import without blocking the app.

## 1.0.2

The version number (build 5) was set in git on 2026-11-11.

### Added

- German.

### Changed

- Long cover titles shrink to fit the label.

## 1.0.1

The version number (build 4) was set in git on 2026-11-10.

### Changed

- New installs start with an empty library instead of sample notebooks. The empty library has buttons to create a notebook or import a PDF.

## 1.0

The version number was set in git on 2026-11-09.

### Added

- The first version, for iPad only: notebooks and folders stored on the device, Apple Pencil writing with PencilKit (ballpoint, pencil and other tools), a real eraser for partial erasing, sticky notes, images on pages, PDF import, a page overview with thumbnails, drag to reorder and duplicate, a page curl animation, two-finger zoom (1x to 4x), a radial quick menu for Apple Pencil Pro, and backup and restore.
- Turkish and English.
- GPL-3.0 license and a privacy policy.
