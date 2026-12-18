# Security policy

OpenLeaf is a free, open-source handwriting note app for iPad. It has no accounts and no analytics, and the developer runs no server. This page explains how to report a security problem and what the app does, and does not, do to protect your notes.

## Supported versions

Only the latest version on the App Store gets security fixes. Right now that is 1.1.4.

| Version | Supported |
| --- | --- |
| Latest App Store release (1.1.4) | Yes |
| Older releases | No, please update |
| Unreleased builds from this repository | Best effort |

There are no separate security releases for older versions. Fixes ship in the next App Store update.

## Reporting a vulnerability

Please report security problems privately, so they can be fixed before details are public.

1. Go to the repository on GitHub: https://github.com/biggypanda/openleaf
2. Open the **Security** tab. If you see a **Report a vulnerability** button, use it and describe the problem there.
3. If that button is not available, open a normal issue that only says you have a security report to share. Do not put any details, steps or proof-of-concept code in the issue. We will reply there and agree on a private way to continue.

GitHub is the only contact channel for this project. Please do not post details in public issues, pull requests or discussions until a fix has been released.

A useful report includes:

- the OpenLeaf version and iPadOS version
- what an attacker needs (for example, the iPad in hand and unlocked, or access to a backup folder)
- what they can see or change that they should not
- steps to reproduce

OpenLeaf is maintained in spare time, so there is no fixed response time.

### In scope

- Getting into a locked notebook, or past the app lock or the OpenLeaf PIN, without the right Face ID, Touch ID, iPad passcode or PIN
- Changing or turning off the app lock, a notebook lock or the PIN without authenticating first
- Locked notebook content (pages, handwriting text, PDF exports) leaking outside the app, for example through widgets, quick actions, Shortcuts, the clipboard or share sheets
- OpenLeaf sending data anywhere other than the user's own iCloud account or the backup folder they chose
- Malformed files (backup files, PDFs, imported notebooks) that crash the app in a way that could be abused, or that damage or delete existing notes
- Backup or restore paths that can destroy notes the user did not ask to delete

### Out of scope

- The fact that notebook files are not encrypted. This is a known design limit, described below.
- Anyone who knows the iPad passcode. The passcode can reset the OpenLeaf PIN by design.
- Problems in iPadOS, iCloud, CloudKit or third-party storage apps (Google Drive, Dropbox, OneDrive and so on). Please report those to the vendor.
- Jailbroken devices
- The project website, unless the problem affects app users directly

## Security model

This section describes how OpenLeaf handles your data today. It is meant to be honest about the limits.

### Where your data goes

- Notebooks, pages, handwriting and images are stored in the app's own storage on your iPad.
- The app has no accounts, no ads, no analytics and no tracking. The developer runs no server and cannot see your notes.
- Automatic backup is off by default. If you turn it on, notebooks are copied to your own iCloud account or to a folder you pick in the Files app. Moving the data to iCloud or another service is done by Apple or by that service's app.
- iPad sync is off by default. If you turn it on, notes are sent only to the private CloudKit database in your own iCloud account.
- Unless you turn on automatic backup or iPad sync, the app sends no data over the internet.
- Handwriting search reads your writing on the iPad. Nothing is sent anywhere for it. The search index is marked so it is not included in the iPad's own iCloud backup.
- Manual backup files are created by you and saved where you choose.
- OpenLeaf does not add its own encryption to sync data or backups. Protection in transit and at rest for iCloud and other services is whatever Apple or that service provides.

### App lock and notebook locks

OpenLeaf has two kinds of lock:

- **App lock**: covers the whole app every time it opens or comes back from the background.
- **Notebook lock**: covers a single notebook. Opening it, sharing it as a PDF, duplicating it, renaming it, moving it to the trash, deleting it or removing its lock asks for authentication first. There is no grace period: leaving the notebook or sending the app to the background locks it again.

Both locks are opened with Face ID, Touch ID or the iPad passcode. If you set an OpenLeaf PIN, the locks are opened with the PIN only, and Face ID or the iPad passcode no longer open them. Locks can only be set up if the iPad has a passcode or an OpenLeaf PIN is set.

Other things the locks do:

- Lock screens and the PIN pad are drawn in their own window above the rest of the app, including sheets and file pickers. They also stay up while the app is not in front, so the app switcher does not show your notes.
- Turning off the app lock requires authentication.
- Widgets, Home Screen quick actions and App Shortcuts do not show the titles of locked notebooks. While the app lock is on, they show no notebook titles at all.
- Text copied from the handwriting of a locked notebook stays on this iPad (it is not shared through Universal Clipboard) and is removed from the clipboard after two minutes.
- Saving a manual backup that contains locked notebooks, pointing automatic backup at a folder while notebooks are locked, and copying a locked notebook out of a backup all ask you to unlock first.
- If a locked whiteboard gets a sync conflict copy, the copy is locked too.
- Titles of locked notebooks stay visible in the library. This is a deliberate choice so you can find them. Only the content is hidden.

### Locks hide content, they do not encrypt it

This is the most important limit to understand.

- The app lock and notebook locks control what the app shows. They do not encrypt your notebook files.
- Locked notebooks are stored in the same format as other notebooks.
- Locked notebooks are included in automatic backups, folder backups, manual backup files and iPad sync, in the same readable form.

If you need your notes to be unreadable without a key, OpenLeaf does not provide that today. Encryption is being considered as a separate design question, because a lost key would mean lost notes.

### The OpenLeaf PIN

- The PIN is 6 digits.
- The PIN itself is never stored. OpenLeaf keeps only a salted PBKDF2-SHA256 hash of it.
- The hash is kept in this iPad's Keychain with "this device only" access. It is readable only while the iPad is unlocked, it is not synced through iCloud Keychain, it is not part of OpenLeaf backups and it does not move to another device.
- Setting a PIN for the first time asks for Face ID, Touch ID or the iPad passcode. If the iPad has no passcode, a PIN can only be set while nothing is locked yet. Changing or turning off the PIN asks for the current PIN.
- After several wrong PINs in a row, the app makes you wait before trying again. The wait gets longer with further mistakes, up to a fixed limit.
- If you forget the PIN, you can reset it with the iPad passcode (not Face ID or Touch ID). This needs the iPad to have a passcode. After a reset, the locks open with Face ID, Touch ID or the iPad passcode again.
- If the iPad is restored from a device backup, the PIN hash is not there. The locks then fall back to Face ID, Touch ID or the iPad passcode.

### What someone else can see

**Someone holding your unlocked iPad, without your passcode or PIN:**

- With no locks: everything in OpenLeaf.
- With the app lock on: the lock screen only. Widgets and quick actions show no notebook titles.
- With notebook locks but no app lock: all unlocked notebooks, plus the titles (not the content) of locked notebooks.
- Anything you shared or exported earlier, such as PDFs or manual backup files saved in Files, is outside OpenLeaf's control.

**Someone who knows your iPad passcode:** they can open the locks, or reset the OpenLeaf PIN and then open them. The PIN protects against someone who can use your iPad but does not know your passcode; it does not protect against someone who does.

**Someone with access to your files rather than the app**, for example your iCloud account, your backup folder or its cloud service, a manual backup file, or the iPad's storage outside the app: they can read all notebooks, including locked ones, because the files are not encrypted by OpenLeaf. Keep your Apple Account and any backup service protected with a strong password and two-factor authentication.

## Known limits

- Notebook files, backups and sync data are not encrypted by OpenLeaf.
- Locked notebook titles are visible in the library by design.
- Anyone with the iPad passcode can reset the OpenLeaf PIN by design.
