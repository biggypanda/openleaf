# Roadmap

This is the plan for OpenLeaf's next steps, grouped into phases. It is a direction, not a promise. There are no dates,
and the order may change as we learn more or as people ask for different things. If something here matters to you,
add your voice on the matching GitHub issue or open a new one at https://github.com/biggypanda/openleaf/issues.

## Principles

These stay the same in every phase:

- **Free.** No price, no subscription.
- **No ads and no in-app purchases.**
- **No accounts.** You never sign up for OpenLeaf.
- **No trackers.**
- **Offline-first.** Note taking works without a network. iCloud sync and automatic backup are optional. Sync uses
  your own iCloud account, and automatic backups go to your own iCloud or a folder you choose.
- **Data compatibility.** New versions aim to keep reading notebooks and backups made by earlier versions.

## Phase 1: trust and stability

Status: most of this work is done on a development branch for version 1.1.5, which is not released yet. The current
App Store version is 1.1.4.

- **Data safety:** if the library index can't be read, the app no longer opens an empty library that could overwrite it;
  it starts in a protected state and keeps the previous good index aside. Unreadable page ink and notebook PDFs are kept
  instead of being overwritten.
- **Locks:** changing the PIN needs authentication, and notebook lock, app lock and the PIN were made harder to get around.
  Locked notebook titles stay visible in the library on purpose. Notebook lock and app lock hide content inside the
  app; they do not encrypt files.
- **Backups:** restores refuse incomplete copies and never delete anything before the replacement is in place; manual
  backup and restore no longer block the app; permanent deletes ask for confirmation; repeated save failures show a
  warning.
- **Several windows:** OpenLeaf can be used in more than one iPad window at once, and the same notebook is sent to one
  window. This has not been tested on a real iPad yet.
- **Speed:** saving with sync turned on is much cheaper, and full-size PDF page rendering during page turns moved off
  the main thread (a small preview is shown first if the page is not cached yet).
- **Website:** site and privacy texts updated for 1.1.4 in English, Turkish and German.

Still to do in this area:

- Render PDF export and printing without blocking the app.
- Stop re-reading the text of scanned PDFs for library search on every launch.
- Keep more than one version in automatic backup, instead of a single mirror.
- Keep a copy when the same sticky note, image or tape is edited on two iPads before they sync. Today the iCloud
  version wins.
- Keep the information sync uses to merge changes when you sign out of iCloud or switch accounts.
- Accessibility: better contrast for secondary text in the light theme, a VoiceOver announcement for a wrong PIN, a way
  to reorder pages without dragging, and an onboarding tour that fits at large text sizes.
- Translation polish: consistent formal or informal address in French and Turkish, and plural forms for two counters.

## Phase 2: most requested

- **True continuous scrolling** ([#13](https://github.com/biggypanda/openleaf/issues/13),
  [#30](https://github.com/biggypanda/openleaf/issues/30)). This is the biggest piece of work. It starts with a prototype
  and memory tests on generated notebooks of 10, 100, 500 and 1000 pages. The book-style page curl stays as a mode.
- **Images:** crop, rotate and change opacity, keeping the original image.
- **Highlighter:** adjustable opacity and better colors.
- **PDF:** rotate pages, export selected pages, export without the paper background or without ink, and true A4 and
  Letter page sizes.
- **Templates:** more paper templates, where they don't duplicate the ones already in the app.

## Phase 3: note taking for heavier use

- A text box editor
- Advanced search
- Tags and nested folders
- Keyboard shortcuts
- Shape recognition
- Left-handed mode

## Phase 4: website and discoverability

- A refreshed website
- A press page
- A public changelog and roadmap on the site
- A help center
- Comparison pages
- The website in French, Spanish, Italian and Brazilian Portuguese (the app already supports these languages)

## Phase 5: study tools and advanced features

- Flashcards with spaced repetition
- An exam countdown
- Optional audio recording
- WebDAV backup ([#28](https://github.com/biggypanda/openleaf/issues/28)). The first step is to try Nextcloud through
  the existing "back up to a folder" option, since the Nextcloud app can provide a folder in Files. A direct WebDAV
  client would be considered only after that.

## Phase 6: other devices

- iPhone and Mac. The first step is a written architecture proposal, not an app.

## Separate question: encryption

Locked notebooks are not encrypted today, and backups and sync include them. Real encryption is a separate design
question, because losing the key or PIN would mean losing the notes. It is not scheduled in any phase yet.
