# Third-party components

## Included in the distributed app

The app bundle contains the full license texts in `Contents/Resources/licenses` (and `Contents/Resources/esde/LICENSE`).
Binaries are **not** stored in this repository: `Scripts/fetch_tools.sh` downloads them from the official sources and
checks their SHA-256; `Scripts/build_thor_tools.sh` builds `nszrs` from source.

| Component | Version | License | Official source | How it is used |
|---|---|---|---|---|
| adb (Android SDK Platform-Tools) | 37.0.3 | Apache-2.0 (Google's `NOTICE.txt` included) | https://developer.android.com/tools/releases/platform-tools | Unmodified, with Google's own code signature. Starts the local adb server |
| 7zz (7-Zip) | 26.06 | GNU LGPL 2.1+, partly with the unRAR restriction; some parts BSD 2/3-clause | https://www.7-zip.org · https://github.com/ip7z/7zip | Separate program. The two official builds (arm64, x64) are joined with `lipo`. Lists and extracts archives |
| nszrs (nsz-rs) | 0.3.0 | MIT (plus the crates listed in `Resources/thor/nszrs-LICENSES.txt`) | https://github.com/alucryd/oxyromon | Separate program that runs on the Thor, only when you ask to convert an NSZ there |
| ES-DE launch definitions (`es_systems.xml`, `es_find_rules.xml`) | — | MIT | https://gitlab.com/es-de/emulationstation-de | Data files: how each Android emulator is started |

Cartuccia uses no third-party Swift package: apart from the components above it is linked only with Apple's frameworks.
License texts online: [adb / Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0) ·
[adb source](https://android.googlesource.com/platform/packages/modules/adb/) ·
[7-Zip](https://www.7-zip.org/license.txt) · [nsz-rs](https://github.com/alucryd/oxyromon/blob/master/LICENSE) ·
[ES-DE](https://gitlab.com/es-de/emulationstation-de/-/blob/master/LICENSE).

The 7-Zip source code is available at https://github.com/ip7z/7zip/releases/tag/26.06. The unRAR code may not be used to
recreate the RAR compression algorithm.

## Optional, installed only if you ask for it

| Tool | License | Source | How it is installed |
|---|---|---|---|
| scrcpy | Apache-2.0 | https://github.com/Genymobile/scrcpy ([license](https://github.com/Genymobile/scrcpy/blob/master/LICENSE)) | `brew install scrcpy` |
| chdman (MAME `rom-tools`) | BSD-3-Clause / GPL-2.0+ | https://www.mamedev.org · https://github.com/mamedev/mame ([license](https://github.com/mamedev/mame/blob/master/COPYING)) | `brew install rom-tools` |
| nsz | MIT | https://github.com/nicoboss/nsz ([license](https://github.com/nicoboss/nsz/blob/master/LICENSE.md)) | `pip` in a private virtual environment inside Cartuccia's data folder |
| dolphin-tool | GPL-2.0+ | https://dolphin-emu.org | Never installed by Cartuccia; used only if it is already on the Mac |

nsz brings its own Python dependencies into the same private environment: pycryptodome (BSD-2-Clause,
Unlicense and MIT), zstandard (BSD-3-Clause), enlighten and prefixed (MPL-2.0), blessed and wcwidth (MIT). They are installed from https://pypi.org
and are not distributed with Cartuccia. Homebrew (BSD-2-Clause, https://brew.sh) is never installed by Cartuccia.

## Downloaded at run time (not included)

| What | Terms | Source |
|---|---|---|
| Console logos: "Canvas" theme by Siddy212 | CC0 | https://github.com/Siddy212/canvas-es-de |
| Game images | Belong to their owners; fetched only for your own library | libretro-thumbnails, LaunchBox Games DB, SteamGridDB (with your own key) |
| Emulator updates (APK) | License of each emulator; downloaded only when you press *Update* | The emulator's own GitHub / Forgejo releases or official site |
| Turnip GPU driver for Eden | Build of Mesa (MIT); the repository declares no license of its own. Downloaded only when you ask | https://github.com/MrPurple666/purple-turnip |
| Achievements | RetroAchievements API, with your own account | https://retroachievements.org |

## Trademarks

| Mark | Owner | How it is used |
|---|---|---|
| Ko-fi logo (`Resources/Kofi/kofi_symbol.png`) | Ko-fi Labs Ltd | The official symbol from Ko-fi's brand assets, unmodified and only scaled in proportion, following the [Ko-fi Brand Guidelines](https://more.ko-fi.com/brand-assets). It appears only on the buttons that open the author's donation page. It is **not** covered by the *All Rights Reserved* terms of Cartuccia's own artwork, and no endorsement by Ko-fi is implied |

Apart from the marks above, sounds, icons, drawings and animations are original works by the author.
