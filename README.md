<h1><img src="https://github.com/user-attachments/assets/086435ab-04c0-4df7-b486-24fef1df02de" alt="Cartuccia — for Mac" width="650"></h1>

**Cartuccia** is a native macOS app to manage your **AYN Thor** from the Mac, over USB or Wi‑Fi.<br>
Drop ROMs and they land in the right console folder with artwork; browse, clean up and back up the Thor like a Mac disk.<br>
Nothing on the Thor is deleted or overwritten unless you confirm it. English by default, Italian optional.

<a href="https://github.com/senzanomenero/Cartuccia/releases"><img src="https://github.com/user-attachments/assets/e8982aa4-47a4-4f7d-ae00-c3fc7850c0a1" alt="Download for macOS" height="44"></a>

Free. If you like it you can support it on [Ko-fi](https://ko-fi.com/senzanomenero) — donations are voluntary and
unlock nothing.

> **Status: 0.2.** Source-available, all rights reserved — see [LICENSE](LICENSE). What changed: [CHANGELOG](CHANGELOG.md).
> Questions and bug reports: [issues](https://github.com/senzanomenero/Cartuccia/issues).

**Contents:** [Screenshots](#screenshots) · [What it does](#what-it-does) · [FAQ](#faq) · [Safety](#safety) ·
[Privacy and network](#privacy-and-network) · [How it's made](#how-its-made) · [Install](#install) ·
[Optional tools](#optional-tools) · [Build](#build) · [Credits and licenses](#credits-and-licenses)

https://github.com/user-attachments/assets/601f5e63-62b7-44c9-9ba6-c1407155fcb2

## Screenshots

<img width="1467" alt="Cartuccia — screenshot 1" src="https://github.com/user-attachments/assets/1009fe3a-e43d-4db0-8a62-1ab66e78fe17">

<p>&nbsp;</p>

<img width="1467" alt="Cartuccia — screenshot 2" src="https://github.com/user-attachments/assets/ddd0abbf-25d6-44c4-a18d-fe77f2956e8d">

<p>&nbsp;</p>

<img width="1467" alt="Cartuccia — screenshot 3" src="https://github.com/user-attachments/assets/87ffdbd6-cd15-4b2b-b31e-1371b8573a62">

## What it does

- **File browser** for the Thor with icons, list and columns, drag and drop to and from the Finder, search, Quick Look,
  transfer queue with size (and optional SHA‑1) verification.
- **Sorting**: drop ROMs or archives, Cartuccia recognises the console and copies them to the right folder. APK files
  dropped here are installed on the Thor through the same transfer queue.
- **ROM folder** with console and game artwork, favourites and groups (kept only on the Mac).
- **Health**: BIOS check grouped by emulator (missing files can be copied from the Mac with *Copy BIOS from the Mac…*),
  ROM integrity, duplicates, misplaced files, missing emulators — read-only checks.
- **Cleanup**, **Saves**, **Apps and updates**: scan first, then you choose every single item.
- **Saves and backups**: play time and progress per game, a history of backups of saves **and save states** you can pin
  and restore, and one backup folder for everything — on the Mac or on an external drive.
- **Emulator catalog and updates**: the emulators installed on the Thor with their latest version (Stable or Beta
  channel), a catalog of the others with official download or Play Store, and a saved copy of every APK before an update.
  Cartuccia also checks for its own updates and shows what's new before installing one.
- **Per-game emulator**: when more than one installed emulator can run a game, *Launch with* lets you pick one for that
  game only, or keep the automatic choice. The choice follows the game when it is renamed or moved.
- **ROM patches**: apply IPS, UPS and BPS patches (translations, hacks). Each patch is checked against the ROM the moment
  you add it, several patches can be queued on the same ROM, and the result is a new file you send to *Sorting*. The
  original ROM is never modified.
- **Conversions**: CHD, RVZ, archives, and NSZ/XCZ with your own keys, dumped from your own console.
- **Play on Mac**: both of the Thor's screens on the Mac, in a large, small or free layout, with keyboard controls per
  game. scrcpy is included in the app, so it works on first launch with nothing to install. With the lid closed both
  panels of the Thor can be turned off while the game keeps going on the Mac (off by default); if the Thor gets too hot
  the session ends and the Thor goes to sleep. A small guard on the Thor restores the lid and display settings by itself
  if the cable is pulled out or Cartuccia quits unexpectedly.

It works with any emulator; artwork features are built for the Cocoon and ES‑DE frontends.

## FAQ

**Is it safe for my games and saves?**
Every tool scans first and changes nothing until you confirm, files are written under a temporary name and renamed only
once complete, and replacing a save first backs up the Thor's copy on the Mac. Details in [Safety](#safety).

**Why does macOS block it the first time?**
Cartuccia is not notarized by Apple (that needs a paid developer account). You allow it once, as explained in [Install](#install).

**Does it include or download ROMs, BIOS files or keys?**
No. It only manages files you already own.

**Do I need Cocoon or ES‑DE?**
No. Sorting, files, cleanup, saves and the other tools work with any emulator. Artwork features are made for Cocoon and ES‑DE.

**Does it work with other devices, like the AYN Odin?**
Not yet: Cartuccia is built and tested for the AYN Thor, and other Android devices are ignored.

**Is it open source?**
It is source-available: you can read the code, check what it does and build it yourself, but not redistribute or modify it.
See [LICENSE](LICENSE).

**Was it made with AI?**
Yes, see [How it's made](#how-its-made).

**How do I report a bug or suggest an idea?**
Open an [issue](https://github.com/senzanomenero/Cartuccia/issues/new/choose): the form asks for your setup. A diagnostic
log (Cartuccia → Other, then Help → Export Diagnostic Log…) helps a lot.

## Safety

**Cartuccia never includes, downloads or links to ROMs, BIOS files, firmware or encryption keys.** It only manages
files you already own. Please use it only with copies of games you own, as your local law allows.

**It does not delete, move, overwrite, install or convert anything on the Thor unless you ask for it.** The only thing it
adds on its own is default artwork for new games that have none (can be turned off, see below).

- Every tool works as *scan (read-only) → choose → Confirm or Cancel*. Deletions show a second, explicit summary,
  because Android has no Trash.
- **Cleanup** scans by itself when the Thor connects (read-only) and suggests items: caches, APKs of apps already installed in the same or a newer
  version, and copies interrupted by a disconnection. These start *ticked*; nothing is removed until you confirm. Artwork without a
  game is ticked only when there is a single storage **and** a single ROM folder, read completely; with a microSD or several ROM folders
  it is listed but never ticked, and if any ROM folder can't be read it isn't listed at all. Everything else (games, shaders, saves,
  firmware, large files) is never ticked. Right before acting, every item is checked again on the Thor, and the last copy of a game is never removed as a duplicate.
- Dragging, pasting or renaming a file is your own action and runs when you make it. Replacing existing files is always asked, names are compared
  as the Thor does (case-insensitive), and in *Sorting* only the files listed in the summary can be replaced (including what comes out of archives
  and conversions). If a destination can't be read, nothing is copied.
- A file is always written under a temporary name next to the destination, checked, and only then renamed: a cancelled or interrupted copy
  never damages the file that was there.
- **NSZ files already on the Thor** are converted on the Thor and stay there. Deleting the originals is a separate checkbox in *Sorting*,
  off every time, that says the deletion is permanent; it happens only after the NSP is in place with the right size.
- **Compress to CHD** deletes the ISO only after its copy on the Mac matches the original (size and SHA‑1), `chdman verify` passes and the CHD
  on the Thor matches (SHA‑1).
- **Artwork.** When a game you just copied has no artwork at all on the frontend, Cartuccia adds the default artwork from
  its built-in sources and shows a banner to keep or change it; a switch in the *Sorting* panel turns this off, and then it only
  asks and writes nothing unless you answer. The check runs on the Thor right before, existing files are never overwritten
  this way, and if the check fails nothing is written. Artwork that is already there is replaced only after you confirm it
  (no copy of the replaced image is kept), and the frontend's image cache is cleared only when you press *Apply now* or
  confirm it in *Cleanup*.
- Moving a folder to the Mac checks every file (path, exact size, SHA‑1) and then removes only the verified files, one by one;
  a folder is removed only if it is empty.
- Replacing a save first copies the Thor's save to the Mac (checked with SHA‑1); the new save is checked with SHA‑1 on the Thor **before** it is renamed
  into place.
- System folders, storage roots and folders such as `ROMs`, `DCIM`, `Download`, `RetroArch`, `ES-DE`, `Cocoon`… can never be deleted as a whole by any tool
  (`ADBClient.isProtected`).

For full transparency, these small things do happen as part of something you asked for, or of reading the device:

| When | What |
|---|---|
| Device connected | Read-only `adb shell` commands (file lists, battery, temperatures, installed apps and versions). To show play time and progress in *Saves*, game saves are copied to the Mac's cache (`~/Library/Caches/com.senzanomenero.cartuccia`), and the save folders of OpenEmu and DeSmuME on this Mac are read |
| Reading the screen in *Apply now* | A temporary screenshot on the Thor (`/sdcard/cartuccia-screen.png`), removed right after |
| Converting an NSZ on the Thor | `nszrs` is copied to `/data/local/tmp/cartuccia` and stays there (checked with SHA‑1 before each use); work files in `/sdcard/CartucciaTmp`, removed afterwards |
| Updating an emulator | The APK is copied to `/data/local/tmp` and removed after `pm install -r` (never a downgrade or uninstall) |
| Copying files | A hidden temporary name next to the destination (`.xxxxxxxx.cartuccia-tmp`), then a rename |
| *Play* / *Open on Thor* | Wakes the screen and starts the app you chose |
| *Play on Mac* with a static second screen | Android's `pointer_location` setting is switched on for 0.15 s to force a redraw and restored to its previous value |
| *Play on Mac* | scrcpy copies its own server to the Thor (`/data/local/tmp`) and removes it when it closes |
| *Play on Mac* with *Lid closed: keep playing on Mac* (off by default) | `lid_behavior`, `stay_on_while_plugged_in` and `display.power.state` are changed for the session and put back as they were when it ends. A guard shell waits on the Thor and restores them by itself if the connection drops; on a normal exit it closes without touching anything |
| *Apply now* for Cocoon artwork (button, with explanation) | Closes and reopens Android Settings on Cocoon's page, scrolls it, taps only *Storage & cache* and *Clear cache* after checking the exact texts on screen (if *Clear cache* isn't visible it stops), presses Home (or Back if an unexpected dialog appears), closes Settings and restarts Cocoon |
| Clearing app caches in Cleanup | Cocoon is restarted so it can rebuild its icons |

**If the cable is pulled out halfway**, some leftovers may stay on the Thor because Cartuccia can no longer reach it: a `.xxxxxxxx.cartuccia-tmp` file, the
temporary screenshot or the work files of a conversion in `/sdcard/CartucciaTmp`. The games and saves that were there are not affected.
*Cleanup* finds the `.cartuccia-tmp` leftovers on every storage (only names in that exact form, at least one hour old, never while a transfer or a conversion is running)
and removes them if you confirm.

**adb.** Cartuccia uses the official `adb` in its bundle. adb creates its own key pair in `~/.android` (`adbkey`, `adbkey.pub`) the first time, as it
does for any program. If an adb server is already running (Android Studio, a Terminal…) Cartuccia uses it and never stops or restarts it. If Cartuccia
started the server, it stops it when you quit, unless another program is connected to it. No LaunchAgent, login item or background service is installed.

**Wi‑Fi.** *Turn on Wi‑Fi over the cable* makes the Thor's adb listen on port 5555 until the Thor restarts or you turn it off in Cartuccia with the
cable connected. New computers still need to be allowed on the Thor's screen; on networks you don't trust prefer Android's *Wireless debugging* or the cable.

**Removable volumes.** When it starts, `adb` opens every USB device to look for an Android one; if an external drive is
connected, macOS treats that as access to a removable volume and asks on behalf of Cartuccia. For this reason Cartuccia
starts `adb` with its libusb backend (`ADB_LIBUSB=1`), which does not trigger that request in our tests. Cartuccia itself reads an external drive only when you pick
or drop something from it.

The Thor is accessed with standard `adb` as the normal `shell` user. No root, no exploits.

### Privacy and network

No telemetry, no analytics, no account needed. Connections are made only to:

| Host | What for | When |
|---|---|---|
| `raw.githubusercontent.com`, `api.github.com` | Console logos, libretro thumbnails, versions of emulators and of the Turnip driver | By itself, when a page needs them |
| `git.eden-emu.dev`, `www.ppsspp.org`, `dolphin-emu.org`, `buildbot.libretro.com` | Latest version of the emulators installed on the Thor | By itself, at most every few hours |
| `github.com` and the GitHub hosts it redirects to (`objects.githubusercontent.com`, `release-assets.githubusercontent.com`), the hosts above, and the download host given by each project's own release API | The APK of an emulator, the Turnip driver | Only when you press *Update* / *Add to Eden…* |
| `play.google.com` | Public page of the apps installed from the Play Store, to read their latest version. The names of those apps are sent to Google | Only when you press *Check now* in *Play Store updates* |
| `gamesdb.launchbox-app.com`, `images.launchbox-app.com` | Game database and artwork | Database only when you press *Download database* or *Refresh*; images when needed |
| `www.steamgriddb.com`, `cdn2.steamgriddb.com` | Game artwork | Only if you enter your own key |
| `retroachievements.org`, `media.retroachievements.org` | Achievements and badges | Only if you enter your own account and key |
| Homebrew's hosts, `pypi.org`, `files.pythonhosted.org` | Optional tools | Only when you confirm *Install…* (contacted by `brew` / `pip`) |

Artwork sources receive the name of the game being searched. Links (Ko‑fi, Homebrew, project pages) open in your browser only when you click them. Building from source also downloads
`adb` from `dl.google.com` and `7zz` and `scrcpy` from `github.com`.

Keys you enter stay on the Mac in `~/Library/Application Support/Cartuccia`, readable only by you (mode 0600).

### How external programs are run

- Every program on the Mac is started with an argument array (`Process.arguments`), never by building a shell command line.
  The one use of `/bin/sh` is a fixed script that reopens the app after a language change; its values are passed as positional parameters.
- Commands sent to Android go through `adb shell`, which only accepts text: every value that is not a constant is quoted by one shared helper
  (`AndroidShell.quote`), lists use numeric indexes instead of names, package names read from APK files are validated, and
  `Tests/CartucciaTests/ShellSafetyTests.swift` runs the commands in real shells with hostile file names.
- *Play on Mac* runs a private copy of the bundled scrcpy (in `~/Library/Caches/com.senzanomenero.cartuccia`) so that its window is called
  “AYN Thor”. A small library of ours, `Resources/thormenu/ThorMenu.m`, is loaded into that copy to add a *Screen* menu. The scrcpy inside the
  app is not modified.

## How it's made

Product direction, UI/UX design, workflows and hands-on testing on the AYN Thor are by `senzanomenero`. The code and automated test suite (420+ tests in `Scripts/test.sh`) were written with **Claude Code**, guided and verified step by step on real hardware.

## Install

1. Open the `.dmg` and drag **Cartuccia** to Applications.
2. Open it. The app is not notarized by Apple (it is a free project without a paid developer account), so macOS blocks it the first time:
   - **macOS 15 and later**: close the message, open **System Settings → Privacy & Security**, scroll down and press **Open Anyway** next to Cartuccia.
   - **macOS 14**: right-click (or Control-click) Cartuccia in Applications, choose **Open**, then **Open** again.

   Or run `xattr -dr com.apple.quarantine /Applications/Cartuccia.app` in Terminal.

   You only do this once. If you prefer, build it yourself from this source (below).
3. On the Thor: *Settings → About device* → tap **Build number** 7 times, then *System → Developer options* → **USB debugging**.
   Connect the cable and tap **Allow**.

**Requirements**: macOS 14 or later, Apple Silicon or Intel. `adb`, `7zz` and `scrcpy` are included: nothing else is needed to start, *Play on Mac* included.

### Optional tools

Cartuccia → Conversions shows which ones are missing and what each unlocks. **Install…** shows the exact command, runs it
only after you confirm and shows its live log. It never uses `sudo` and never downloads and runs scripts: without
[Homebrew](https://brew.sh) you get a short guide instead.

| Tool | Unlocks | Command |
|---|---|---|
| chdman | Disc images to CHD | `brew install rom-tools` |
| nsz | NSZ/XCZ to NSP/XCI, with your own keys, dumped from your own console | `pip install nsz==5.0.0` inside a private virtual environment in Cartuccia's data folder |

> [!TIP]
> **Optional tools** (`chdman`): installing it with Homebrew is fast on macOS 15+ (prebuilt bottles). On macOS 14 Homebrew may build it from source, which can take a long time.

## Build

Only the Xcode Command Line Tools are needed (`xcode-select --install`).

```bash
git clone https://github.com/senzanomenero/Cartuccia.git
cd Cartuccia
bash build.sh               # this Mac's architecture
bash build.sh --universal   # Apple Silicon + Intel
bash Scripts/make_dmg.sh    # universal app in dist/*.dmg
Scripts/test.sh             # tests
```

`build.sh` runs `Scripts/fetch_tools.sh`, which downloads the official `adb`, `7zz` and `scrcpy`, checks their pinned SHA‑256
(and Google's code signature on adb) and puts them in the bundle; the two official scrcpy builds are joined into one universal
executable. No binary is stored in the repository. `Scripts/build_thor_tools.sh` (optional,
needs Rust and Zig) builds the NSZ converter that runs on the Thor; without it the app works, minus that conversion.

### Layout

```
Sources/ADBKit/       ADB client (talks to the local adb server)
Sources/CartucciaCore/  console rules, recognition, conversions, cleanup rules (tested)
Sources/Cartuccia/      the app (SwiftUI and AppKit)
Sources/cartuccia-cli/  developer command line tool, not part of the app
Tests/                tests
```

Comments in the code are in Italian.

## Credits and licenses

Included in the app: **adb** (Google, Apache‑2.0), **7‑Zip** (Igor Pavlov, LGPL 2.1+ with unRAR restriction, parts BSD),
**scrcpy** (Genymobile, Apache‑2.0, with SDL (zlib), FFmpeg (LGPL 2.1+), dav1d (BSD‑2‑Clause), libusb (LGPL 2.1+) and zlib
inside), **nsz‑rs** (MIT) and **ES‑DE** launch definitions (MIT). Optional: **chdman / MAME** (BSD‑3‑Clause / GPL‑2.0+),
**nsz** (MIT). Console logos: **Canvas** by Siddy212 (CC0). Sources, versions and license texts: [THIRD_PARTY.md](THIRD_PARTY.md).

Cartuccia is an independent project, not affiliated with AYN, Nintendo, Sony, Sega, Google or the authors of the
emulators and frontends it works with. All trademarks belong to their owners.

<p>&nbsp;</p>

<p>
  <a href="https://ko-fi.com/senzanomenero"><img align="right" src="https://storage.ko-fi.com/cdn/kofi5.png?v=6" alt="Support me on Ko-fi" height="44"></a>
  <img src="https://github.com/user-attachments/assets/224efd27-515a-4eb6-bec9-2ac07e4a402b" alt="Developed by senzanomenero" height="44">
</p>
