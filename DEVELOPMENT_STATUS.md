# Development status

Last updated: 18 December 2026.

This file describes where OpenLeaf stands today: what is released, what is merged but not released, what the current
development branch contains, what was verified and what was not, and what comes next.

## Versions

| Version | Build | State |
| --- | --- | --- |
| 1.1.4 | | Released on the App Store on 6 December 2026. iPadOS 18 or later. |
| 1.1.5 | 14 | Version number set in the Xcode project. Not released. |

1.1.4 is the version people can download today. Everything below describes work that is not in any released build.

## Branches

### `main` (a822e67, 12 December 2026)

`main` matches `origin/main`. It already contains the 1.1.5 feature work, merged through pull requests #29 and #31, but
that work has not shipped yet. It includes:

- a recent notebooks widget, a Control Center quick note control, and Shortcuts actions for a quick note and opening a
  notebook
- user templates and changing the paper of a page
- copying handwriting as text
- PDF table of contents and links
- finger undo, new pens and a date stamp
- a privacy page in the app

### `gelistirme/faz-1` (current, local only)

This branch starts at `main` a822e67 and holds the Phase 1 work: 20 commits, made between 17 and 18 December 2026. None
of it has been pushed to GitHub, merged into `main` or released. The one exception is the website (batch 5), which was
deployed to the live site with approval; the site code changes themselves are still only on this branch.

## Phase 1: trust and stability

Phase 1 came out of an audit of the code on `main`. The goal was to fix data loss, lock and backup problems before adding
new features. It is split into seven batches. This document is part of batch 7.

### Batch 1: data safety core (done)

Commits 953c81e, a3189e0, 9ebb85a, ac0b66d.

- If the library index (`index.json`) can't be read, the app no longer opens an empty library that would later overwrite
  it. It starts in a protected state and keeps the previous good index aside.
- Adding pages to a notebook refuses to overwrite a notebook PDF that can't be opened.
- Page ink that can't be read is moved aside instead of being overwritten.
- `BackupEngineCheck` builds on its own again. It had not built since 1.1.4.

### Batch 2: locks and PIN (done)

Commits ea99950, 70f9f75, 142428e, 1c82b64.

- Changing the OpenLeaf PIN now requires authentication.
- Known ways around the app lock, notebook locks and the PIN were closed.
- Locked notebook titles stay visible in the library. This was a deliberate decision; only the content is hidden.
- When the same locked whiteboard is edited on two iPads, the sync conflict copy stays locked.
- Text copied from a locked notebook stays on this iPad (it is not offered to other devices) and is removed from the clipboard after two minutes.
- After a restore, folder backups are not turned on automatically when the library has locked notebooks.

What locks do and don't do:

- The app lock and notebook locks hide content inside OpenLeaf. They do not encrypt files on disk.
- Backups and iPad sync include locked notebooks.
- The OpenLeaf PIN is stored as a hash in this iPad's Keychain, marked as available on this device only.

### Batch 3: backup safety (done)

Commits 8674c36, 06c3697, e3b3281, d77693c.

- You can copy a single notebook out of the automatic backup.
- Notebook restores refuse incomplete copies, and nothing is deleted before its replacement is in place.
- Manual backup and restore run off the main thread.
- Permanent deletes ask for confirmation.
- The app keeps warning while changes can't be saved, instead of warning only once per launch.

### Batch 4: several windows (done in code, not tested on a device)

Commit b0ca9b0.

- Several OpenLeaf windows can be open on an iPad at the same time. Opening a notebook that is already open in another
  window brings that window forward instead of opening a second copy.
- This was not tested on a real iPad.

### Batch 5: website (done and deployed)

Commits bd2a346, a292388.

- Site and privacy texts brought up to date with 1.1.4 in English, Turkish and German.
- `SoftwareApplication` structured data (JSON-LD), `og:image:alt` and `lastmod` dates in the sitemap.
- Deployed to the live site with approval.

### Batch 6: performance (done)

Commits 8e961b0, 1899395, 11f1ed1, 9a77e44.

- Index and folder writes that a newer write has already replaced are skipped on the store queue.
- Sync snapshot comparisons are grouped while you edit. They run at most 0.4 seconds later, and always before a remote
  change is applied, when sync stops and when the library is flushed.
- PDF prefetching uses the real neighboring pages of the notebook. When a page is not in the cache, a 0.3x preview is
  drawn on the main thread and the full image is rendered in the background. Curling back a page renders it at full size.
- A benchmark for debug simulator builds: launch arguments `-OLBenchSeed` and `-OLBench` (`OpenLeaf/Benchmark.swift`),
  and `os_signpost` intervals `Library.save`, `Sync.snapshotDiff`, `Index.write` and `PDF.render`
  (`OpenLeaf/Perf.swift`).

Measurements on a real iPad Pro 11-inch (M4), using a test copy of a library with 45 notebooks and 1,234 pages:

| Measurement | Before | After |
| --- | --- | --- |
| 20 saves, sync on | 277 ms | 14.6 ms |
| Main thread cost of one save, sync on | 13.6 ms | 0.03 ms |
| Full-page PDF render | about 22 ms | about 22 ms, now off the main thread during page turns |

In the simulator, the save measurement went from 358 ms to 11.6 ms.

### Batch 7: documentation (done)

This file, `ROADMAP.md`, `CHANGELOG.md`, `ARCHITECTURE.md`, `TESTING.md` and `SECURITY.md`.

## Verification

Verified during the Phase 1 work:

- The app builds for the simulator and for a real iPad (as a separate test copy).
- All 9 Mac check programs in `Tests/` pass: `BackupEngineCheck`, `ImportPlanCheck`, `IndexFileCheck`, `PinCheck`,
  `SyncCheck`, `ZipReaderCheck`, `InkIndexCheck`, `PDFContentsCheck` and `SyncRecordsCheck`.
- The batch 6 measurements above, on a real iPad and in the simulator.

There are no XCTest or UI tests in the project.

Not tested:

- iCloud sync between two real iPads after the batch 6 changes
- several windows on a real iPad (batch 4)
- VoiceOver

## Known remaining issues

These were found in the audit and are not fixed yet.

Performance:

- PDF export and printing render every page on the main thread.
- Library search extracts the text of scanned PDFs again on the main thread at every launch.

Backup and sync:

- The automatic backup is a single mirror with no history of older versions.
- When a sticky note, image or tape is edited on two iPads, the server's version wins and no copy is kept.
- Signing out of iCloud or changing the account discards the saved sync merge bases.

Accessibility and localization:

- Secondary text in the light theme has too little contrast.
- The wrong-PIN message is not announced to VoiceOver.
- Pages can only be reordered by dragging.
- The first-launch tour overflows at large text sizes.
- French mixes "tu" and "vous", and Turkish mixes "sen" and "siz".
- Two counters have no plural forms.

## Next steps

Open items for Phase 1:

1. Several windows and two-iPad iCloud sync are still untested on real devices (see "Not tested" above).
2. When to push this branch and release 1.1.5 is not decided yet. Pushing, App Store submission and site deployment
   happen only with the maintainer's approval.

Later phases (from the development plan, open to change):

- **Phase 2, most requested:** true continuous scrolling (GitHub issues #13 and #30), starting with a prototype and memory
  tests on notebooks of 10, 100, 500 and 1,000 pages, while keeping page curl mode. Image crop, rotate and opacity that
  keep the original. Highlighter opacity. PDF page rotation, exporting selected pages, exporting without background or ink,
  and true A4 and Letter sizes. More templates where they don't overlap with existing ones.
- **Phase 3, professional note taking:** a text box editor, advanced search, tags and nested folders, keyboard shortcuts,
  shape recognition, a left-handed mode.
- **Phase 4, website and discovery:** a site refresh, press page, changelog, roadmap, help center, comparison pages and
  French, Spanish, Italian and Brazilian Portuguese site languages.
- **Phase 5, study and advanced features:** flashcards with spaced repetition, an exam countdown, optional audio
  recording, and WebDAV (issue #28). For WebDAV, first try Nextcloud through the existing folder backup in Files.
- **Phase 6, more platforms:** an architecture proposal for iPhone and Mac comes first.

Encryption of notebooks is a separate design question. Real encryption means a lost key or PIN could mean lost notes, so
it needs its own design before any work starts.

Principles that stay the same: free, no ads, no in-app purchases, no accounts, no trackers, works offline first, and
existing notes stay compatible.

## Reporting problems

Use GitHub: https://github.com/biggypanda/openleaf. For security problems, use GitHub's "Report a vulnerability" button
on the Security tab if it is available. Otherwise open an issue that only says you have a security report, without
details.
