# File Lock

<img src="docs/icon.png" width="128" align="right" alt="File Lock icon">

**Lock any file or folder on your Mac with a right-click, and open it only with your fingerprint.**

<a href="https://macnative.io/apps/file-lock?utm_source=macnative-badge&utm_medium=referral" target="_blank" rel="noopener"><img src="https://macnative.io/badge?kind=listed&theme=default&slug=file-lock" alt="Listed on MacNative" width="212" height="58" /></a> <a href="https://www.producthunt.com/posts/file-lock?embed=true&utm_source=badge-featured&utm_medium=badge&utm_campaign=badge-file-lock" target="_blank" rel="noopener"><img src="https://api.producthunt.com/widgets/embed-image/v1/featured.svg?post_id=1361049&theme=light" alt="File Lock on Product Hunt" width="250" height="54" /></a> <a href="#tip-jar"><img src="docs/bitcoin-badge.svg" height="58" alt="Tip in Bitcoin"></a>

File Lock is a small menu-bar app for macOS. It encrypts files and folders with AES-256 and unlocks them with Touch ID (or your Mac password).

<p align="center"><img src="docs/screenshot.png" width="720" alt="Right-click a folder in Finder and choose Lock with Touch ID"></p>

## Tip jar

<img src="docs/bitcoin-qr.svg" width="150" align="right" alt="Bitcoin QR code: scan to tip">

**Your files are locked tight. The tip jar is wide open.**

File Lock is free and open source, with no ads and no tracking. If it earned a spot on your Mac, drop a few sats in the jar <img src="docs/bitcoin-coin.svg" height="20" alt="₿" align="top">

```
bc1qzr9dywd2un4ff2xuhyqak0gs779cdrrfvsah9f
```

<sub>Click the copy icon on the address, or scan the code. Prefer fiat? [Buy me a coffee on Ko-fi](https://ko-fi.com/daniel553).</sub>

<br clear="right">

## Features
- **Right-click → “Lock with Touch ID”** on any file or folder. The item is encrypted in place.
- **Locked items keep their own icon** – a document still looks like a document, a folder like a folder – with a small lock badge in the corner.
- **Double-click to open.** Touch ID appears, and the file opens in its usual app.
- **Quick Look (Space) works too** – it asks for your fingerprint first.
- **Re-locks automatically** when you close the file, including any changes you saved.
- **Moving, renaming, trashing or deleting a locked item asks for Touch ID** – the normal way, in Finder. If you cancel, the item goes right back where it was.
- **Lock apps too.** Right-click an app → “Lock with Touch ID”. The app isn’t changed – it just asks for your fingerprint every time it opens.
- Works with every kind of file: documents, images, video and whole folders.
- **Right-click → “Remove Lock Permanently”** turns a locked item back into a regular one.

## How it works
- Locking replaces the item with `Name.ext.filelock`, encrypted with AES-256-GCM in 1 MB chunks (folders are archived first with `ditto`).
- The 256-bit key is created on first launch and stored in your login keychain. You can back it up and restore it from the menu-bar icon.
- Opening decrypts a temporary copy to `~/Library/Application Support/local.filelock/open.noindex/`. When no app is using it anymore (checked via Accessibility window info and `lsof`), changes are encrypted back and the copy is deleted.
- A crash journal makes sure open copies are re-locked on the next launch.
- Locked apps are not encrypted. When one launches, File Lock pauses it right away (`SIGSTOP`), asks for Touch ID, then resumes it or closes it (`Sources/App/AppLock.swift`). Manage them from the menu-bar icon → “Locked Apps”.
- Locked items are watched with kqueue (`Sources/App/Guard.swift`). A move or rename asks for Touch ID and is undone if you cancel. To make deletion undoable too, each locked item has a hidden APFS clone (`clonefile`, no extra disk space) that is used to restore it.

## Download
**[⬇︎ Download File Lock 1.3 (DMG)](https://github.com/daniel-trackpad-apps/FileLock/releases/latest/download/File.Lock.1.3.dmg)** – macOS 14 or later. All versions: [Releases](https://github.com/daniel-trackpad-apps/FileLock/releases).

## Install
1. Open `File.Lock.1.3.dmg` and drag the app into **Applications**.
2. Open it once from Applications. If macOS warns you: **System Settings → Privacy & Security → Open Anyway**.
3. Allow **Accessibility** when asked – it lets the app know when you close a file.

From then on, File Lock runs in the background with a lock icon in the menu bar.

## Important
- **Back up your encryption key** (menu-bar icon → “Back Up Encryption Key”) and keep the file somewhere safe. Without the key, locked files can’t be opened if your Mac is reset.
- A locked file opens only on the Mac that locked it, or on another Mac after “Restore Key from Backup”.
- If the right-click item doesn’t appear: menu-bar icon → “Enable Right-Click Menu”.
- No Touch ID? Your Mac password works too.

## Build from source
Requirements: macOS 14 or later, Xcode Command Line Tools, and an **Apple Development** signing certificate (sign in with any Apple ID in Xcode → Settings → Accounts; a free account works). The certificate’s team ID is used for the app group that connects the app and its Quick Look extension.

```bash
./build.sh
```

The script compiles the app and its two extensions (Finder Sync and Quick Look) with `swiftc`, signs them, and creates `dist/File Lock 1.3.dmg`. It does not install anything.

## Project layout
| Path | What it is |
|---|---|
| `Sources/App` | The main menu-bar app (Swift) |
| `Sources/FinderExt` | Finder Sync extension – the right-click menu |
| `Sources/PreviewExt` | Quick Look extension – preview with Touch ID |
| `Sources/Resources` | Info.plist files and entitlements |
| `Sources/Tools` | Scripts that draw the app icon and the DMG background |

## License
MIT – see [LICENSE](LICENSE).
