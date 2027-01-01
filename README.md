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
  <img src="docs/screenshots/rom-page.png" alt="A ROM's page in Steam's library: links to RetroAchievements under the play bar, the activity feed on the left, RetroAchievements progress on the right">
</p>

You play your retro games through Steam, but their achievements live on a website. Steam shows a dashed box saying it knows nothing about the game.

**Steam RetroAchievements** fills that page in: your progress, your unlocks, the game's leaderboards and your rank on them, the game's details and its full achievements list, and a way to add your ROMs to Steam with artwork. It's all drawn with Steam's own styles, in the desktop library, in Big Picture mode and in Game Mode on Steam Deck.

| Big Picture: Your Stuff | Big Picture: Activity |
|---|---|
| ![The game's achievements in Big Picture mode, the focused one showing its name, description and rarity](docs/screenshots/big-picture.png) | ![Unlocks and leaderboard scores in Big Picture mode's activity feed, grouped by day](docs/screenshots/big-picture-activity.png) |

| Big Picture: Community | Big Picture: Game Info |
|---|---|
| ![A wall of cards in Big Picture mode: players' comments, who mastered the game, best times, the set's badges and the game's pictures](docs/screenshots/big-picture-community.png) | ![The game's box art, developer to release date, features and links to RetroAchievements in Big Picture mode](docs/screenshots/big-picture-game-info.png) |

| Achievements page | Add Games |
|---|---|
| ![All of the game's achievements, with unlock dates and rarity](docs/screenshots/achievements.png) | ![The Add Games dialog listing the games played on RetroAchievements, with a checkbox to show each one in the library and a preview of how the picked one looks in Steam](docs/screenshots/add-games.png) |

| Games you've played, not installed yet | Names and artwork |
|---|---|
| ![The page of a game without a ROM: Steam's Install button, news about the game and its achievements](docs/screenshots/install-button.png) | ![Picking a cover for a game in Add Games, with its name, sort name, wide cover, hero, logo and icon also editable](docs/screenshots/edit-artwork.png) |

| In-game menu: Achievements | In-game menu: Subsets |
|---|---|
| ![The in-game menu's Achievements page in Game Mode, with unlock dates and rarity](docs/screenshots/game-mode-achievements.png) | ![The same page switched to a subset's achievements with the icons above the list, here a recompiled game's bonus trophies (example progress)](docs/screenshots/game-mode-subset.png) |

---

## ⚡ Features

- **Achievements on the game page**: your progress bar, your latest unlock, and rows of unlocked and locked icons with hover cards. Complete a set and it gets Steam's trophy: by the progress bar on the game page, on the achievements page and in the overlay. Sort the library by achievements and your games show their % complete and sort with the rest, trophy included. Big Picture keeps non-Steam games out of **All Games**; press **X** on its **Non-Steam** tab to show your RetroAchievements games there too. An **Achievements** stat sits in the play bar next to Play.
- **Missable achievements and awards**: achievements you can permanently miss are marked **Missable** until you unlock them, and your award for the game (**Mastered**, **Completed**, **Beaten (Hardcore)** or **Beaten**) shows by your progress.
- **Achievements page**: **View My Achievements** opens Steam's own achievements page with your RetroAchievements progress: unlock dates, points, global stats, filters, search and pinned achievements.
- **Activity feed**: a feed like a Steam game's, day by day: your unlocks, leaderboard scores and awards, and news about the game (new achievement sets, achievements added later, its release). On the desktop you can also switch on players who just mastered it and the latest comments, and everywhere RetroAchievements' site news. Choose what shows under **Activity** in Settings, or with **Activity Settings** at the end of the feed, which works with a controller too.
- **Community in Big Picture**: the **Community** tab is a wall of cards like a Steam game's: players' comments, who mastered the game, the best times and scores, the rarest achievement, the set's badges and the game's pictures. Every game has it. Comments can contain spoilers.
- **Links to RetroAchievements**: under the play bar, where a Steam game has its store page and community links: **Game Page**, **Subsets**, **Discussions**, **Comments**, **Guide**, **Top Players**, **Similar Games** and **Supported ROMs**. In Big Picture they're under **Game Info**. A link only shows when the game has that page.
- **Game details behind the (i) button**: box art, console, developer, publisher, genre, release date and points. In Big Picture they fill **Game Info**, laid out like a Steam game's.
- **In-game overlay**: press Shift+Tab while playing and the **Achievements** button opens Steam's own achievements window with your RetroAchievements progress, fetched fresh each time the overlay opens. Unlocks that under 10% of players have get Steam's gold glow, and the icons above the list switch to a subset. In Game Mode (Steam Deck) and Big Picture, the in-game menu's **Achievements** shows the same. Recent unlocks show in **Game Overview** too.
- **Unlock pop-ups**: while you play, each new achievement pops up as Steam's own achievement notification, with its badge and sound, a second or two after the emulator's: in the game's overlay or the desktop corner, and in Game Mode (Steam Deck) and Big Picture.
- **Big Picture mode** with **full controller support**: the D-pad moves through the achievements like any Steam game, and **A** opens the achievements page.
- **RetroAchievements pages one click away**: click an achievement on the game page to open its page on retroachievements.org. In Big Picture (Steam Deck too), press **X** (□ on PlayStation) on an achievement or subset; it opens in Steam's own browser.
- **Subsets** (Bonus, Time Attack…) all show on the game page. Click one, started or not, to open Steam's achievements page on that subset, with its own progress bar and trophy; the icons above the list switch between the game and each subset. Your totals and 100% are the game's own set, never the subsets. It works with a mouse, a keyboard and a controller: in the library, the in-game overlay, Big Picture and Game Mode.
- **Leaderboards**: every RetroAchievements leaderboard for the game and its subsets, with your rank, your score and how you place (Top 12%). The game page lists your best placings; **View All Leaderboards** opens each board's standings with the top three, your neighbours and **Jump to My Rank**. In Big Picture and in Game Mode's in-game menu (the **Achievements** page), the boards sit above the achievements and the controller shows any board's standings, including the score to beat for the next place up. Beat your best while playing and Steam pops up a **New best** notification with your new rank. Don't want them? Turn off **Show leaderboards** in the app's settings, under **Account**.
- **Add Games**: scan your ROM folders (add as many as you like, or **Browse…** for one), pick an emulator for each game, and add them all to Steam in one go. You see how each game will look in Steam before you add it.
- **Your whole RetroAchievements library**: set **Show in library** to **All RetroAchievements games** in Add Games, and every game you've played on RetroAchievements shows in Steam, even without the ROM, with its achievements, leaderboards and activity. Games you don't have get Steam's **Install** button: click it, pick the ROM, and the game is ready to play. Add Games lists them all, so you can choose which ones show.
- **Names and artwork, your way**: change a game's name, sort name, cover, wide cover, hero, logo and icon, one by one, with images from SteamGridDB or your own files, before or after you add it. Turn on **Download artwork for games** in Settings and every game you add gets matching artwork by itself. It's off to start with, and images you've set yourself are never replaced.
- **Knows your exact ROM**: it fingerprints ROMs with RetroAchievements' own code and warns you when a version won't unlock achievements.
- Works with **RetroArch**, **DuckStation** (PS1), **PCSX2** (PS2), **PPSSPP** (PSP), **Dolphin** (GameCube/Wii), **Flycast** (Dreamcast) and **SkyEmu** (Game Boy family).
- **PS3 trophies from RPCS3**: your RPCS3 games show the trophies you've earned in the same places, read from RPCS3's own files on this computer. No RetroAchievements account needed. See [PlayStation 3 trophies](#-playstation-3-trophies-rpcs3).
- **Recomp achievements from RecompLauncher**: recompiled games you start through RecompLauncher show the Recomp Achievements you've earned in the same places, read from its files on this computer. No RetroAchievements account needed. See [Recomp achievements](#-recomp-achievements-recomplauncher).
- **Stays out of the way**: a menu bar app on macOS, a tray icon on Windows, a background program on Linux. Signing in and adding games happen inside Steam.
- **Updates** with one click: when a new version is out, click **Update Now** (macOS menu bar, Windows tray, or the **RetroAchievements** dialog in Steam). The download is checked against GitHub's fingerprint before anything is replaced, and your sign-in and data stay as they are. If it can't install where the app is, the release page opens instead.

---

## 📥 Installation

1. Download your platform's file from the [**latest release**](../../releases/latest) and start the app:
   - **macOS:** unzip `steam-retroachievements-macos.zip`, drag **Steam RetroAchievements** into your **Applications** folder and open it. If macOS says it can't check the app for malicious software, go to **System Settings > Privacy & Security**, click **Open Anyway**, then **Open**. You only do this once.
   - **Windows:** unzip `steam-retroachievements-windows.zip` and run `SteamRetroAchievements.exe`. It shows a trophy in the notification area (the tray); click it to see the status or quit. Keep all the files in the folder together. If SmartScreen warns, choose **More info → Run anyway** (the program isn't signed).
   - **Linux** (Steam Deck, Bazzite and other distributions): unpack `steam-retroachievements-linux.tar.gz` and open `steam-retroachievements`, by double-clicking it or from a terminal. Keep `inject.js` and `icon.png` next to it. On a Steam Deck, do this in Desktop Mode. It runs in the background with no window. The first run also adds **Steam RetroAchievements** to your app menu, so after that you can start it from there. To update, unpack the new version and open it the same way; it replaces the running copy.
2. **Restart Steam** if asked. Steam only reads the developer switch when it starts. On macOS, the menu bar shows **Restart Steam to finish setup** with a button. On Windows the tray menu has a **Restart Steam** item. On Linux a notification says so; quit Steam and open it again yourself. On a Steam Deck, going back to Game Mode restarts Steam.
3. When Steam connects, a **Steam RetroAchievements** dialog opens in Steam's library. Enter your RetroAchievements username and Web API key; the key is on [retroachievements.org/settings](https://retroachievements.org/settings?tab=applications). Click **Sign In**. Signing in also turns on **Open at login**: a login item on macOS, a systemd user service on Linux (it runs in Steam Deck's Game Mode too), a Run registry entry on Windows.
4. **Sign in to RetroAchievements inside each emulator** you play with. The emulator is what unlocks achievements; this app only shows them.

You can open the dialog again from the **RetroAchievements** button at the bottom of Steam's library, next to **Add a Game**.

Keep your ROMs in the `ROMs` folder in your home folder (`~/ROMs`), or EmuDeck's ROM folder (`~/Emulation/roms`, or wherever EmuDeck put it, such as the SD card). Games kept elsewhere work too: add more folders in Add Games. On macOS, background apps can't read the Desktop, Documents, Downloads, iCloud Drive, or external drives without extra permission.

**Why the downloads differ in size:** the macOS download is under 1 MB because macOS already includes Swift and the libraries the app uses. Linux and Windows don't, so their downloads (about 25 MB each) carry them along: the Swift runtime, Foundation, networking, and Unicode data (ICU), which is the largest part. The Linux program has them built in; on Windows they're the DLL files next to the `.exe`, which is why every file in that folder has to stay together.

---

## 🎮 Adding Games to Steam

You can add games any of these ways:

- **Add Games dialog:** click the **Add Games** button next to Steam's own "Add a Game" (or **Add Games…** in the macOS menu bar). It scans a folder (the one you scanned last, until you type another), using one subfolder per console (`snes`, `psx`, `gba`, …), picks an installed emulator for each game, and adds the games to Steam in one go.
  - On Linux it finds emulators on your `PATH`, in `~/.local/bin`, `~/bin` and `/opt`, Flathub installs, and AppImages in `~/Applications` (where EmuDeck puts them), `~/AppImages`, `~/Downloads` or on the Desktop.
  - On Windows it looks in `Program Files`, `AppData`, your user folder, folders like `D:\Emulators`, `D:\Games\PCSX2` or `D:\PCSX2`, EmuDeck, RetroBat, LaunchBox, Scoop, Steam's own RetroArch, and on your `PATH`. The program can have any of its usual names (`pcsx2.exe`, `pcsx2-qtx64-avx2.exe`, …), and inside an `Emulators` folder its own folder can be called anything (`D:\Emulators\PS2`).
  - An emulator one of your Steam games already uses is found wherever it is. For any other place, or a program you renamed to something else, click **Locate…** next to the emulator in Settings.
- **Edit a game:** pick it in the list to see how it looks in Steam, then change its name or any image. **Wrong game?** looks for another match on SteamGridDB, **Use my own image…** takes a file of yours, and **Leave empty** keeps a place empty. Games already in Steam and the RetroAchievements games you don't have yet are in the same list, and **Get missing artwork for games in Steam** fills only what they don't have. **Remove from Steam** takes a game out of your library again; the ROM file and your RetroAchievements progress stay.
- **Install button:** with **Show in library** set to **All RetroAchievements games** (in Add Games; it starts on **Installed only**), a game you've played but don't have in Steam shows an **Install** button. Click it and pick the ROM: the likely ones from your ROM folders come first, or use **Browse…** for any file. The app checks that it's the right game before adding it. If it isn't, you can still add it, but its achievements may not unlock.
  - In Big Picture and Game Mode you pick from the ROM folders only; **Browse…** needs the desktop library.
  - These games are there while the app is running, and nothing is saved to Steam until you install one. Add Games lists them under **RetroAchievements**: clear a game's checkbox to hide it from your library, check it to bring it back. Removing one from its menu in Steam hides it too. You can edit its name and images there as well, and it keeps them when you install it.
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

## 🏆 PlayStation 3 Trophies (RPCS3)

RetroAchievements doesn't cover the PS3, but RPCS3 keeps the trophies you earn. The app reads them and shows them in Steam: on the game page, in the activity feed, on Steam's achievements page, in the overlay and in Big Picture. This works without signing in to RetroAchievements, so with RPCS3 games in your library you can close the sign-in dialog.

![A PS3 game's page in Steam with a Platinum, its trophies in the activity feed, and links to RPCS3's compatibility, forum and wiki pages (example progress)](docs/screenshots/ps3-trophies.png)

**Setting up**

1. Start each game once in RPCS3. That installs its trophy set; until then the app shows the list from the game's own files, with nothing earned.
2. Open the **RetroAchievements** dialog. RPCS3 is found in the usual places, and in any folder on macOS, in your Downloads or on your Desktop. If it still says **Not found** under **Emulators**, click **Locate…** and pick the program.
3. Under **PlayStation 3 trophies**, check the data folder: the one with `dev_hdd0` or `config` in it. It's found by itself for a standard RPCS3 and for one with a `portable` folder next to it. **Choose folder…** picks another and **Automatic** goes back. This only tells the app where to read: RPCS3 itself has to be set up to use that folder too.
4. **Trophy profile** is whose trophies you see. **Follow RPCS3** uses the user that's active in RPCS3; pick one to always show that user's.
5. **Use the PS3's own trophy icons** shows the console's bronze, silver, gold and platinum trophies instead of the app's drawn ones. They're read from the PS3 firmware installed in RPCS3; the app doesn't come with them. Without firmware the switch is greyed out and the drawn ones stay.

**Adding games**

- **Add Games** lists RPCS3's games next to your ROMs: the ones RPCS3 has registered, those installed in `dev_hdd0`, and game folders and disc images (`.iso`, `.chd`) inside the folders you scan. Each is there once, however many places it's in. Without artwork downloads, games get covers made from their own pictures. With them, SteamGridDB is searched by the name in RPCS3's compatibility list, so games with a Japanese or unusual title are found too.
- **Steam ROM Manager**, RPCS3's own **Create Steam Shortcut** and hand-made shortcuts work too, by the game's folder, its `EBOOT.BIN`, its `.iso` or `.chd`, or RPCS3's game ID. Target is the RPCS3 program and Launch Options are:

  ```
  --no-gui "<full path to the game>\USRDIR\EBOOT.BIN"
  ```

**What else its page shows**

- **Activity**: the trophies you earn by day, and how well RPCS3 runs the game, such as **Playable**.
- **Community in Big Picture**: the game's trophies and artwork, its RPCS3 status, your four newest RPCS3 screenshots of it, and its RPCS3 forum topic and wiki page.
- **Compatibility**, **Forum** and **Wiki** links, where other games have their RetroAchievements links. What the app can't find isn't shown.

**Good to know**

- **Read-only:** the app never changes RPCS3's files, your saves or your trophies.
- **Which trophies are a game's:** the set named in the game's own `TROPDIR` folder, never a guess from its title. There's no **Wrong game?** for PS3 games because there's nothing to match.
- **Progress is all trophies**, DLC groups included. The Platinum only needs the base game, so its trophy can show next to less than 100%.
- **Trophies instead of words:** each trophy's grade is its bronze, silver, gold or platinum icon, on the game page, Steam's achievements page and the pop-ups. Where Steam shows its own badge or trophy for a complete game, a PS3 game shows the Platinum.
- **Prefer achievements?** Turn on **Show trophies as Steam achievements** in **Settings → PlayStation 3**, and PS3 games look and read like your Steam games: no grades, and Steam's own badge once everything is earned. It's off at first and changes nothing in RPCS3.
- **Hidden trophies** look like hidden achievements on Steam: a "?" on the game's page, and a group of their own on the achievements page, where you can click one to see what it is.
- **Pop-ups** come from trophies earned while the game runs from Steam. On macOS that's a game added here: RPCS3's own Steam shortcut there only opens RPCS3, so Steam doesn't know the game is running. Ones that arrive in RPCS3 some other way, such as a sync or a restored save, show up without a pop-up.
- A trophy without a saved date counts, but has no day in the activity feed.
- **How rare a trophy is** is an estimate: "About 7% of players have this trophy (estimate)". The app comes with a list for about 1,000 PS3 games, worked out from the public trophies of 5,000 players and corrected to match Sony's own numbers for PS4 and PS5 games. It's often about 6 points off, and sometimes 20 or more. Trophies you've earned that under 10% have get Steam's gold glow. Games that too few of those players have show no percentages.
- There are no points, leaderboards or players' comments for PS3 games: RPCS3 doesn't have them. Steam's own achievements page still says "achievements" for trophies.
- **Encrypted disc images** show their trophies once you've started the game in RPCS3, which needs the disc's key. Decrypted ones show them right away.

---

## 🧩 Recomp Achievements (RecompLauncher)

[RecompLauncher](https://recomplauncher.com) installs recompiled and decompiled console games and has its own achievements for many of them. The app reads the ones you've earned and shows them on the game's page, in the activity feed, on Steam's achievements page, in the overlay and in Big Picture. This works without signing in to RetroAchievements.

![A recompiled PS3 game's page in Steam, with its achievements shown as bronze, silver and gold trophies, its bonus set under Subsets and links to the project (example progress)](docs/screenshots/recomp-trophies.png)

**Setting up**

1. Sign in to RecompLauncher, then play the game once from it or open its Achievements tab. That's when it loads the game's achievements.
2. Add the game to Steam from **Add Games** (or from RecompLauncher). A hand-made shortcut works too: Target is the RecompLauncher program and Launch Options are `--play <game id>`.

**Good to know**

- **Read-only:** the app never changes RecompLauncher's files or your achievements, and never contacts its website.
- **Game names:** games are named after the original game rather than the recomp project. When RecompLauncher doesn't list it, the app asks GitHub for the project's description once per game and remembers it for 30 days. Turn on **Use the recomps’ own names** in Settings to switch back.
- **PS3 trophies:** turn on **Show PS3 games’ achievements as trophies** in **Settings → RecompLauncher**, and recompiled PS3 games show bronze, silver and gold trophies, with a Platinum for a complete game, like RPCS3 games do. It's off at first.
- **Ranked and Casual** are RecompLauncher's versions of hardcore and softcore. Both count toward your progress; the page also says how many are Ranked.
- **Bonus achievements** are a subset, like RetroAchievements' subsets: their icon on the game's page opens them on Steam's achievements page, where the icons above the list switch between them and the game. They don't count toward the game's 100%.
- **Progress** toward locked achievements shows on the hover card, in Big Picture and on Steam's achievements page when RecompLauncher tracks it.
- **This computer only:** achievements you earned on another one don't show, and neither does how many players have each.
- **Pictures:** when a game's achievements are the original game's, they get their original pictures. The app looks in your own game files first, then in RPCS3, on Microsoft's image server (Xbox 360 games), RetroAchievements and Steam, and remembers what it found. Encrypted game files can't be read. Without a picture, an achievement shows this app's own drawing of its RecompLauncher icon, or a star.
- **Pop-ups** come from achievements earned while the game runs from Steam. RecompLauncher shows its own as well, which can't be turned off there. To see only that one, turn off **Show unlocks as Steam pop-ups** in Settings.
- **Activity and Community:** the game's page shows when you installed and updated the game, what changed in each update, and links to the project (updates, GitHub, reporting a problem). In Big Picture, the Community tab shows the project's own screenshots, its latest updates and its guide. They come from the project's public GitHub page.
- **Leaderboards** show your own best results on the game's page, in Big Picture and in the activity feed. There are no ranks, other players or players' comments for these games.

---

## 🩺 When Something Looks Wrong

- **"Couldn't check this ROM version":** the app couldn't fingerprint this file, so it matched the game by name. This happens with a Wii `.rvz`, a `.rvz` packed with bzip2, a `.chd` it can't read, and a `.zip` or `.7z` that is damaged, password-protected or over 512 MiB unpacked. Your emulator can still unlock achievements.
- **"RetroAchievements doesn't recognize this ROM version":** this exact ROM isn't one RetroAchievements supports, so the emulator won't unlock achievements for it.
- **Subsets:** when a game has RetroAchievements subsets (Bonus, Time Attack…), the achievements panel shows an icon for each under "Subsets", and clicking one opens Steam's achievements page with only that subset. The icons above the list switch between the game and each subset. A subset never counts toward the game's totals: 100% is the game's own set.
- **"Trophy data is incomplete or busy" or "Trophy information unavailable" (PS3):** the app couldn't read this game's trophy files. Start the game in RPCS3 once and quit it, then click **Try Again**.
- **"Couldn't locate the PS3 game":** the shortcut points to a folder that isn't there, or the RPCS3 data folder in Settings is the wrong one.
- **Wrong game:** in the desktop library, click the (i) button next to the heart, then **Wrong game?**, and pick the right one. The app remembers your choice.
- **Buttons or panel missing:** look at the status in the menu bar (macOS) or tray (Windows).
  - **Connected to Steam**, but no buttons in the library: open **Add Games** or **Settings** from that same menu. After a Steam update, some parts can be missing until the app is updated.
  - **Another program is using port 8080:** Steam needs that port. Close the other program (often a local web server), then restart Steam.
  - **Can't write to Steam's folder:** the app couldn't create the file that turns on Steam's developer switch. Check that your user can write to Steam's install folder.
- **Log file:** `~/Library/Logs/steam-retroachievements.log` on macOS, `~/.local/share/steam-retroachievements/steam-retroachievements.log` on Linux, `%LOCALAPPDATA%\steam-retroachievements\steam-retroachievements.log` on Windows. **Open Log** in the **RetroAchievements** dialog opens it.
- **Reporting a problem:** click **Copy Diagnostics** in the **RetroAchievements** dialog and paste the result into your report. It has the app, system and Steam versions, whether you're signed in, the emulators found and the last 100 log lines, with your username, keys, URL query strings and home folder removed.

---

## 🧹 Uninstalling

In Steam, open the **RetroAchievements** dialog, click **Uninstall…**, and confirm. You can also choose **Uninstall…** from the menu bar (macOS), the tray (Windows) or a right-click on the app's entry in the app menu (Linux), or run `steam-retroachievements --uninstall` in a terminal (Linux). These work without Steam. This removes:
- the developer switch
- your saved sign-in
- cached data and the log
- open at login
- the app-menu entry (Linux)

On macOS it then moves the app to the Trash; on Linux and Windows, delete the program's folder yourself. Uninstall before you delete the folder: deleting it alone leaves the rest behind. Restart Steam afterwards. Games the app added stay in your library.

---

## 🔒 How It Works and Privacy

- The app turns on Steam's built-in developer switch: an empty file named `.cef-enable-remote-debugging` in Steam's install folder (inside Steam's app bundle on macOS, `~/.steam/steam` and any Flatpak or Snap install on Linux, the folder with `steam.exe` on Windows). With it, Steam opens port 8080 on this computer (`127.0.0.1` only) and lets local programs talk to its interface there, for as long as Steam runs.
- By default the switch stays on after the app quits. To have the app remove it when it quits, turn off **Keep Steam's debug port on after quitting** in Settings, or choose **Quit and Close Steam's Debug Port** from the menu bar (macOS) or tray (Windows). Steam closes the port the next time it starts, and the app turns the switch back on (asking you to restart Steam) the next time it runs.
- The app adds one small script to Steam's interface. The script draws the panel, and the app does everything else:
  - fingerprints your ROMs with RetroAchievements' own code (rcheevos)
  - talks to the RetroAchievements API
  - reads RPCS3's trophy files, which stay on this computer
  - reads RecompLauncher's achievement files, which stay on this computer too
  - keeps your Web API key: in the macOS Keychain, on Linux in a file only your user account can read, or on Windows encrypted with your Windows account (DPAPI), so other users and other PCs can't read it. You type the key into a dialog inside Steam, so Steam's interface sees it once while you sign in.
- The app itself opens no network ports (the one above is Steam's) and never changes anything in your Steam account. It only adds library shortcuts when you ask it to.
- It goes online only to talk to RetroAchievements, to check GitHub for a newer release, to look up a PS3 game's forum and wiki pages on rpcs3.net (when you open its page; it sends only the game's serial, such as `BLUS31175`, and keeps the answer for a week), to read a RecompLauncher game's project description on GitHub for its name (it sends only the project's address, once per game a month), to read that project's updates, description page and screenshots on GitHub for the game's page (when you open it; the text is kept for a day), to find the pictures of a RecompLauncher game's achievements (it sends the game's title to Steam's store search, and downloads the pictures from Steam, Microsoft or RetroAchievements, usually once per game), and, if you turn on artwork downloads or edit a game's artwork, to fetch images from SteamGridDB (it sends the games' titles). No tracking, no analytics.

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
