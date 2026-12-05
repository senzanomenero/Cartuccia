# Changelog

All notable changes to Cartuccia are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [0.2] — 2026-12-04

### Play on Mac and the closed-lid guard
- **scrcpy is included in the app** (official 5.0.1 build, universal): *Play on Mac* works on first launch, without
  Homebrew or anything else to install.
- Three layouts: **Large**, **Small** and **Free**. In *Free* the two screens are borderless windows you can place
  anywhere, with a drag handle at the top; the *Screen* menu can align them like the Thor or side by side, and send
  either screen to full screen on any monitor.
- **Keyboard controls**: play with the Mac keyboard, with profiles per game and per emulator, editable while you play
  (*Keyboard…*, ⌘K) and switchable on and off from the *Keyboard* menu.
- **Closed lid**: with *Lid closed: keep playing on Mac* (off by default) the stream keeps going on the Mac while
  **both** of the Thor's panels are turned off. The original lid and display settings are read before the session starts
  and put back on every exit.
- **Guard on the Thor**: a small shell waits on the device during the session. If the cable is pulled out or Cartuccia
  quits unexpectedly, it restores the lid and display settings by itself and puts the Thor to sleep if the lid is closed.
- **Heat protection**: with the lid closed the session ends and the Thor goes to sleep if the battery or the CPU gets too
  hot, with a notice on the Mac.
- Clicking the bottom screen no longer makes the windows flash, the scroll wheel no longer crashes scrcpy when the mouse
  is turned off, and the menu bar and Dock stay reachable with two screens.

### Emulator catalog and updates
- *Apps and updates* has an **Emulators** tab in three sections: installed on the Thor, other installed emulators, and the
  catalog of the ones you don't have yet, filtered by family (Nintendo, PlayStation, Sega, Arcade…).
- **Stable and Beta channels** for the emulators that publish both, with signatures checked and sources cached.
- Only entries with an official APK or a Play Store page appear in the catalog.
- A copy of the APK is saved on the Mac before every update or uninstall. Saved APKs (also `.apks`, `.xapk`, `.apkm`)
  can be installed again, and APKs dropped into *Sorting* are installed through the transfer queue.
- Installing an older version is stopped with an explanation of how to go back safely.
- Cartuccia checks for its own updates and shows *What's new* before installing.

### Per-game emulator picker
- When two or more installed emulators can run a game, double-click and ▶ open a **Launch with:** dialog with
  *Automatic* or a specific emulator, and *Don't ask again for this game*.
- Right-click on a game: **Launch With ›** and *Show confirmation at launch*.
- The choice is kept per game and follows renames, clean renames, moves and ⌘Z. If the emulator is uninstalled the game
  goes back to *Automatic*.
- PokeDaisy is used for GBA, GB, GBC and DS games even without Cocoon.

### Saves, backups and ROMs
- **Save backups**: a history of backups with pinned copies and an undoable restore, including the save states of every
  supported emulator.
- **One backup folder** for the whole *Backup* tab, on the Mac or on an external drive. Moving it is confirmed first and
  done safely (rename, or a verified copy with rollback); the cache can stay on the Mac.
- **ROM patches**: IPS, UPS and BPS, with instant verification, a queue for several patches and *Send to Sorting*.
- Cartridge games can be zipped; GBA and DS are excluded because their emulators can't read zipped games.
- **BIOS** grouped by emulator, with every expected file listed, and *Copy BIOS from the Mac…*.

### Reliability and UX fixes
- The bundled `7zz` is always preferred over other copies on the Mac.
- Game names are matched to the artwork databases more reliably (hacks, translations, regions, abbreviations), and a
  hack no longer falls back to the original game's artwork.
- Optional diagnostic log, with personal data removed, in *Cartuccia → Other*.
- Toggles drawn in Cartuccia's colours, independent of the macOS accent colour.
- Version tags such as `v01-beta` are no longer read as 1.0.

## [0.1] — 2026-11-30

First public beta.

- File browser for the Thor (icons, list and columns) with drag and drop, search, Quick Look and a verified transfer queue.
- **Sorting**: drop ROMs or archives and Cartuccia recognises the console and copies them to the right folder.
- ROM folder with console and game artwork, favourites and groups.
- **Health**, **Cleanup**, **Saves** and **Apps and updates**, all working as *scan → choose → confirm*.
- Conversions to CHD, RVZ and NSP, also on the Thor.
- *Play on Mac* through scrcpy.
- English and Italian.
