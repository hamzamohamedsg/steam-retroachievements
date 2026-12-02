<p align="center">
  <img src="docs/icon.png" width="96" height="96" alt="Steam RetroAchievements Icon">
  <h1 align="center">Steam RetroAchievements</h1>
  <p align="center">
    <strong>Your RetroAchievements inside Steam: achievements, leaderboards and more, drawn like they belong there.</strong>
  </p>
  <p align="center">
    <a href="../../releases/latest"><img src="https://img.shields.io/github/v/release/hamzamohamedsg/steam-retroachievements?label=Download&color=1a9fff" alt="Download the latest release"></a>
    <img src="https://img.shields.io/badge/macOS-14.0+-black.svg?logo=apple" alt="macOS 14.0+">
    <img src="https://img.shields.io/badge/Windows-11-0078d4.svg" alt="Windows 11">
    <img src="https://img.shields.io/badge/Linux-Steam%20Deck-1793d1.svg?logo=linux&logoColor=white" alt="Linux and Steam Deck">
    <img src="https://img.shields.io/badge/Swift-6-orange.svg?logo=swift" alt="Swift 6">
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-green.svg" alt="MIT License"></a>
  </p>
</p>

---

<p align="center">
  <img src="docs/screenshots/rom-page.png" alt="A ROM's page in Steam's library: the activity feed on the left, RetroAchievements progress and leaderboards on the right">
</p>

You play your retro games through Steam, but their achievements live on a website. Steam shows a dashed box saying it knows nothing about the game.

**Steam RetroAchievements** fills that page in: your progress, your unlocks, the game's leaderboards and your rank on them, the game's details and its full achievements list, and a way to add your ROMs to Steam with artwork. It's all drawn with Steam's own styles, in the desktop library, in Big Picture mode and in Game Mode on Steam Deck.

| Big Picture: Your Stuff | Big Picture: Activity |
|---|---|
| ![The game's achievements in Big Picture mode, the focused one showing its name, description and rarity](docs/screenshots/big-picture.png) | ![Unlocks in Big Picture mode's activity feed, grouped by day](docs/screenshots/big-picture-activity.png) |

| Achievements page | Add Games |
|---|---|
| ![All of the game's achievements, with unlock dates and rarity](docs/screenshots/achievements.png) | ![The Add Games dialog listing the ROM folders and the games found in them](docs/screenshots/add-games.png) |

| In-game menu: Achievements | In-game menu: Subsets |
|---|---|
| ![The in-game menu's Achievements page in Game Mode, with unlock dates and rarity](docs/screenshots/game-mode-achievements.png) | ![The same page switched to a subset's achievements with the icons next to Search](docs/screenshots/game-mode-subset.png) |

---

## ⚡ Features

- **Achievements on the game page**: your progress bar, your latest unlock, and rows of unlocked and locked icons with hover cards. Complete a set and it gets Steam's trophy: by the progress bar on the game page, on the achievements page and in the overlay. Sort the library by achievements and your games show their % complete and sort with the rest, trophy included. Big Picture keeps non-Steam games out of **All Games**; press **X** on its **Non-Steam** tab to show your RetroAchievements games there too. An **Achievements** stat sits in the play bar next to Play.
- **Missable achievements and awards**: achievements you can permanently miss are marked **Missable** until you unlock them, and your award for the game (**Mastered**, **Completed**, **Beaten (Hardcore)** or **Beaten**) shows by your progress.
- **Achievements page**: **View My Achievements** opens Steam's own achievements page with your RetroAchievements progress: unlock dates, points, global stats, filters, search and pinned achievements.
- **Activity feed**: your unlocks grouped by day ("you achieved…"), like a Steam game's.
- **Game details behind the (i) button**: box art, console, developer, publisher, genre and points.
- **In-game overlay**: press Shift+Tab while playing and the **Achievements** button opens Steam's own achievements window with your RetroAchievements progress, fetched fresh each time the overlay opens. Hardcore unlocks get RetroAchievements' gold frame, and each subset is its own achievement set in the list. In Game Mode (Steam Deck) and Big Picture, the in-game menu's **Achievements** shows the same. Recent unlocks show in **Game Overview** too.
- **Unlock pop-ups**: while you play, each new achievement pops up as Steam's own achievement notification, with its badge and sound, a second or two after the emulator's: in the game's overlay or the desktop corner, and in Game Mode (Steam Deck) and Big Picture.
- **Big Picture mode** with **full controller support**: the D-pad moves through the achievements like any Steam game, and **A** opens the achievements page.
- **RetroAchievements pages one click away**: click an achievement on the game page to open its page on retroachievements.org. In Big Picture (Steam Deck too), press **X** (□ on PlayStation) on an achievement or subset; it opens in Steam's own browser.
- **Subsets** (Bonus, Time Attack…) are Steam achievement sets: each has its own progress bar and trophy on the achievements page, and the set filter shows one at a time. A subset counts toward your totals once you unlock something in it, so mastering the game alone still reads 100%.
- **Leaderboards**: every RetroAchievements leaderboard for the game and its subsets, with your rank, your score and how you place (Top 12%). The game page lists your best placings; **View All Leaderboards** opens each board's standings with the top three, your neighbours and **Jump to My Rank**. In Big Picture and in Game Mode's in-game menu (the **Achievements** page), the boards sit above the achievements and the controller shows any board's standings, including the score to beat for the next place up. Beat your best while playing and Steam pops up a **New best** notification with your new rank.
- **Add Games**: scan your ROM folders (add as many as you like, or **Browse…** for one), pick an emulator for each game, and add them all to Steam in one go, with library artwork from SteamGridDB.
- **Choose artwork**: the best SteamGridDB match is picked by title, and a game it isn't sure about gets no artwork rather than the wrong one. **Choose artwork** (behind the (i) button) lets you search SteamGridDB and pick each cover, wide cover, hero, logo and icon yourself, or **Use All Best**.
- **Knows your exact ROM**: it fingerprints ROMs with RetroAchievements' own code and warns you when a version won't unlock achievements.
- Works with **RetroArch**, **DuckStation** (PS1), **PCSX2** (PS2), **PPSSPP** (PSP), **Dolphin** (GameCube/Wii), **Flycast** (Dreamcast) and **SkyEmu** (Game Boy family).
- **Stays out of the way**: a menu bar app on macOS, a tray icon on Windows, a background program on Linux. Signing in and adding games happen inside Steam.
- **Updates** with one click: when a new version is out, click **Update Now** (macOS menu bar, Windows tray, or the **RetroAchievements** dialog in Steam). The download is checked against GitHub's fingerprint before anything is replaced, and your sign-in and data stay as they are. If it can't install where the app is, the release page opens instead.

---

## 📥 Installation

1. Download your platform's file from the [**latest release**](../../releases/latest) and start the app:
   - **macOS:** unzip `steam-retroachievements-macos.zip`, drag **Steam RetroAchievements** into your **Applications** folder and open it. If macOS says it can't check the app for malicious software, go to **System Settings > Privacy & Security**, click **Open Anyway**, then **Open**. You only do this once.
   - **Windows:** unzip `steam-retroachievements-windows.zip` and run `SteamRetroAchievements.exe`. It shows a trophy in the notification area (the tray); click it to see the status or quit. Keep all the files in the folder together. If SmartScreen warns, choose **More info → Run anyway** (the program isn't signed).
   - **Linux** (Steam Deck, Bazzite and other distributions): unpack `steam-retroachievements-linux.tar.gz` and open `steam-retroachievements`, by double-clicking it or from a terminal. Keep `inject.js` and `icon.png` next to it. On a Steam Deck, do this in Desktop Mode. It runs in the background with no window. The first run also adds **Steam RetroAchievements** to your app menu, so after that you can start it from there. To update, unpack the new version and open it the same way; it replaces the running copy.
2. **Restart Steam** if asked. Steam only reads the developer switch when it starts. On macOS, the menu bar shows **Restart Steam to finish setup** with a button. On Windows the tray menu says so, on Linux a notification; quit Steam and open it again yourself. On a Steam Deck, going back to Game Mode restarts Steam.
3. When Steam connects, a **Steam RetroAchievements** dialog opens in Steam's library. Enter your RetroAchievements username and Web API key; the key is on [retroachievements.org/settings](https://retroachievements.org/settings?tab=applications). Click **Sign In**. Signing in also turns on **Open at login**: a login item on macOS, a systemd user service on Linux (it runs in Steam Deck's Game Mode too), a Run registry entry on Windows.
4. **Sign in to RetroAchievements inside each emulator** you play with. The emulator is what unlocks achievements; this app only shows them.

You can open the dialog again from the **RetroAchievements** button at the bottom of Steam's library, next to **Add a Game**.

Keep your ROMs in the `ROMs` folder in your home folder (`~/ROMs`), or EmuDeck's ROM folder (`~/Emulation/roms`, or wherever EmuDeck put it, such as the SD card). Games kept elsewhere work too: add more folders in Add Games. On macOS, background apps can't read the Desktop, Documents, Downloads, iCloud Drive, or external drives without extra permission.

**Why the downloads differ in size:** the macOS download is under 1 MB because macOS already includes Swift and the libraries the app uses. Linux and Windows don't, so their downloads (about 25 MB each) carry them along: the Swift runtime, Foundation, networking, and Unicode data (ICU), which is the largest part. The Linux program has them built in; on Windows they're the DLL files next to the `.exe`, which is why every file in that folder has to stay together.

---

## 🎮 Adding Games to Steam

You can add games any of these ways:

- **Add Games dialog:** click the **Add Games** button next to Steam's own "Add a Game" (or **Add Games…** in the macOS menu bar). It scans a folder (the one you scanned last, until you type another), using one subfolder per console (`snes`, `psx`, `gba`, …), picks an installed emulator for each game, and adds the games to Steam in one go.
  - On Linux it finds emulators on your `PATH` (`retroarch`, `duckstation-qt`, `pcsx2-qt`, `PPSSPPSDL`, `dolphin-emu`, `flycast`, `SkyEmu`), Flathub installs, and AppImages in `~/Applications` (where EmuDeck puts them).
  - On Windows it looks on your `PATH`, in `C:\RetroArch-Win64`, and in `Program Files` / `AppData\Local\Programs\<emulator>`.
- **Steam ROM Manager:** shortcuts it creates work as they are, including EmuDeck's, as long as they launch the emulator directly or through EmuDeck's launchers (`retroarch.sh`, `duckstation.sh`, `pcsx2-qt.sh`, …); other wrapper scripts aren't recognized. Launch Options like `gamemoderun %command%` or `mangohud %command%` are fine. On macOS, with Steam ROM Manager closed, `scripts/srm-parsers.py` sets it up with one parser per console, reading the same `~/ROMs/<console>` folders and pulling artwork from SteamGridDB. Re-run it after downloading new RetroArch cores.
- **Steam's "Add a Non-Steam Game" (macOS):** pick the emulator app, then open the shortcut's **Properties**:
  - Set **Target** to `"/usr/bin/arch"`. Steam on macOS starts games as Intel apps, which can't load Apple Silicon cores; `arch -arm64` keeps the emulator native.
  - Set **Launch Options** to `-arm64 "<emulator executable>"` followed by the emulator's arguments:

  | Emulator | Launch Options |
  |---|---|
  | RetroArch | `-arm64 "/Applications/RetroArch.app/Contents/MacOS/RetroArch" -L "/Users/<you>/Library/Application Support/RetroArch/cores/<core>_libretro.dylib" "/Users/<you>/ROMs/<console>/<game file>"` |
  | DuckStation, PCSX2 | `-arm64 "<emulator executable>" -batch -- "/Users/<you>/ROMs/<console>/<game file>"` |
  | Dolphin | `-arm64 "<emulator executable>" -b -e "/Users/<you>/ROMs/<console>/<game file>"` |
  | PPSSPP, Flycast, SkyEmu | `-arm64 "<emulator executable>" "/Users/<you>/ROMs/<console>/<game file>"` |

  The emulator executable is inside its app, for example `/Applications/DuckStation.app/Contents/MacOS/DuckStation`.

A shortcut with no ROM in its launch options just opens the emulator's menu, so it gets no panel.

---

## 🩺 When Something Looks Wrong

- **"Couldn't check this ROM version":** the app couldn't fingerprint this file, so it matched the game by name. This happens with a Wii `.rvz`, a `.rvz` packed with bzip2, a `.chd` it can't read, and a `.zip` or `.7z` that is damaged, password-protected or over 512 MiB unpacked. Your emulator can still unlock achievements.
- **"RetroAchievements doesn't recognize this ROM version":** this exact ROM isn't one RetroAchievements supports, so the emulator won't unlock achievements for it.
- **Subsets:** when a game has RetroAchievements subsets (Bonus, Time Attack…), the achievements panel shows an icon for each under "Subsets", and Steam's achievements page lists each as its own set. A subset you haven't started shows there as a bare heading and stays out of your totals; its icon opens it on RetroAchievements. Once you unlock something in it, it lists its achievements and counts like the game's own set.
- **Wrong game:** in the desktop library, click the (i) button next to the heart, then **Wrong game?**, and pick the right one. The app remembers your choice.
- **Panel gone after a Steam update:** restart Steam (macOS: **Restart Steam** in the menu bar). If it's still missing, Steam changed something inside and the app needs an update.
- **Log file:** `~/Library/Logs/steam-retroachievements.log` on macOS, `~/.local/share/steam-retroachievements/steam-retroachievements.log` on Linux, `%LOCALAPPDATA%\steam-retroachievements\steam-retroachievements.log` on Windows. **Open Log** in the **RetroAchievements** dialog opens it.
- **Reporting a problem:** click **Copy Diagnostics** in the **RetroAchievements** dialog and paste the result into your report. It has the app, system and Steam versions, whether you're signed in, the emulators found and the last 100 log lines, with your username, keys, URL query strings and home folder removed.

---

## 🧹 Uninstalling

In Steam, open the **RetroAchievements** dialog, click **Uninstall…**, and confirm. This removes:
- the developer switch
- your saved sign-in
- cached data and the log
- open at login
- the app-menu entry (Linux)

On macOS it then moves the app to the Trash; on Linux and Windows, delete the program's folder yourself. Restart Steam afterwards. Games the app added stay in your library.

---

## 🔒 How It Works and Privacy

- The app turns on Steam's built-in developer switch: an empty file named `.cef-enable-remote-debugging` in Steam's install folder (inside Steam's app bundle on macOS, `~/.steam/steam` on Linux, the folder with `steam.exe` on Windows). With it, Steam opens port 8080 on this computer (`127.0.0.1` only) and lets local programs talk to its interface there, for as long as Steam runs.
- By default the switch stays on after the app quits. To have the app remove it when it quits, turn off **Keep Steam's debug port on after quitting** in Settings, or choose **Quit and Close Steam's Debug Port** from the menu bar (macOS) or tray (Windows). Steam closes the port the next time it starts, and the app turns the switch back on (asking you to restart Steam) the next time it runs.
- The app adds one small script to Steam's interface. The script draws the panel, and the app does everything else:
  - fingerprints your ROMs with RetroAchievements' own code (rcheevos)
  - talks to the RetroAchievements API
  - keeps your Web API key: in the macOS Keychain, on Linux in a file only your user account can read, or on Windows encrypted with your Windows account (DPAPI), so other users and other PCs can't read it. You type the key into a dialog inside Steam, so Steam's interface sees it once while you sign in.
- The app itself opens no network ports (the one above is Steam's) and never changes anything in your Steam account. It only adds library shortcuts when you ask it to.
- It goes online only to talk to RetroAchievements, to check GitHub for a newer release, and to fetch artwork from SteamGridDB for games you add (it sends their titles). No tracking, no analytics.

---

## 🛠️ Building (for Developers)

You need Apple's Command Line Tools (no Xcode required).

```bash
scripts/test.sh          # run the tests
scripts/build-app.sh     # build, sign ad-hoc, install to ~/Applications and open
scripts/build-linux.sh   # cross-build build/steam-retroachievements-linux.tar.gz (x86_64)
node scripts/steam-eval.mjs 'MainWindowBrowserManager.m_lastLocation'   # poke at Steam's UI
```

`build-linux.sh` needs the swift.org toolchain from [swiftly](https://www.swift.org/install/macos/) and the matching Static Linux SDK (`swift sdk install <bundle URL> --checksum <sum>`, both listed on swift.org). For ARM Linux, run it with `SDK=aarch64-swift-linux-musl`.

**Releases:** publishing a GitHub release runs `.github/workflows/macos.yml`, `linux.yml` and `windows.yml`, which build each platform's file and attach it to the release (or run one by hand with a tag). They need the `STEAMGRIDDB_API_KEY` repository secret. Builds without that key work, but add no artwork; to include it locally, set the variable before running `build-app.sh` or `build-linux.sh`.

**Windows:** to build on Windows yourself with the Swift toolchain (the linker flags make it a windowless program, so no console opens at login):

```bash
rc.exe /fo .build\AppIcon.res Resources\AppIcon.rc
swift build -c release --product SteamRetroAchievements -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup -Xlinker .build\AppIcon.res
```

`rc.exe` comes with the Windows SDK that the Swift toolchain already needs; the first line puts the icon on the `.exe`. Copy `.build\release\SteamRetroAchievements.exe` and `steam\inject.js` into one folder.

The icons come from `scripts/make-icon.swift` (`swift scripts/make-icon.swift`), which writes the macOS `.icns`, the Windows `.ico` and `docs/icon.png`.

`docs/steam-internals.md` records what was verified about Steam's interface on macOS. Read it first when a Steam update breaks something.

---

## 📄 License

Steam RetroAchievements is free and open source under the [MIT License](LICENSE). It includes [rcheevos](https://github.com/RetroAchievements/rcheevos), also MIT licensed; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

---

<sub>Not affiliated with or endorsed by Valve or RetroAchievements. Steam is a trademark of Valve Corporation.</sub>
