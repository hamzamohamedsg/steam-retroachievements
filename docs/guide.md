# Guide

The details behind the [README](../README.md).

- [Features](#features)
- [More about installing](#more-about-installing)
- [Adding games to Steam](#adding-games-to-steam)
- [Settings and storage in Big Picture](#settings-and-storage-in-big-picture)
- [Community Achievements](#community-achievements)
- [PlayStation 3 trophies (RPCS3)](#playstation-3-trophies-rpcs3)
- [Recomp achievements (RecompLauncher)](#recomp-achievements-recomplauncher)
- [When something looks wrong](#when-something-looks-wrong)
- [Uninstalling](#uninstalling)
- [How it works and privacy](#how-it-works-and-privacy)

## Features

- **Achievements on the game page**: your progress bar, your latest unlock, and rows of unlocked and locked icons with hover cards. Complete a set and it gets Steam's trophy: by the progress bar on the game page, on the achievements page and in the overlay. Sort the library by achievements and your games show their % complete and sort with the rest, trophy included. Big Picture keeps non-Steam games out of **All Games** and **Installed**; press **X** on its **Non-Steam** tab to show your RetroAchievements games in the first and every installed non-Steam game in the second. An **Achievements** stat sits in the play bar next to Play.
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
- **PS3 trophies from RPCS3**: your RPCS3 games show the trophies you've earned in the same places, read from RPCS3's own files on this computer. No RetroAchievements account needed. See [PlayStation 3 trophies](#playstation-3-trophies-rpcs3).
- **Recomp achievements from RecompLauncher**: recompiled games you start through RecompLauncher show the Recomp Achievements you've earned in the same places, read from its files on this computer. No RetroAchievements account needed. See [Recomp achievements](#recomp-achievements-recomplauncher).
- **Stays out of the way**: a menu bar app on macOS, a tray icon on Windows, a background program on Linux. Signing in and adding games happen inside Steam.
- **Updates** with one click: when a new version is out, click **Update Now** (macOS menu bar, Windows tray, or the **RetroAchievements** dialog in Steam). The download is checked against GitHub's fingerprint before anything is replaced, and your sign-in and data stay as they are. If it can't install where the app is, the release page opens instead.

## More about installing

- **Linux:** keep `inject.js` and `icon.png` next to the program. The first run adds **Steam RetroAchievements** to your app menu. To update by hand, unpack the new version and open it the same way; it replaces the running copy.
- **Windows:** keep all the files in the folder together.
- **Restarting Steam:** Steam only reads its developer switch when it starts. The macOS menu bar and the Windows tray have a button for it. On Linux, quit Steam and open it again. On a Steam Deck, going back to Game Mode restarts Steam.
- **Open at login** turns on when you sign in: a login item on macOS, a systemd user service on Linux (it runs in Game Mode too), a Run registry entry on Windows.
- Keep your ROMs in the `ROMs` folder in your home folder (`~/ROMs`), or EmuDeck's ROM folder (`~/Emulation/roms`, or wherever EmuDeck put it, such as the SD card). Games kept elsewhere work too: add more folders in Add Games. On macOS, background apps can't read the Desktop, Documents, Downloads, iCloud Drive, or external drives without extra permission.
- **Why the downloads differ in size:** the macOS download is about 2.5 MB because macOS already includes Swift and the libraries the app uses. Linux and Windows don't, so their downloads (25 to 30 MB) carry them along: the Swift runtime, Foundation, networking, and Unicode data (ICU), which is the largest part. The Linux program has them built in; on Windows they're the DLL files next to the `.exe`, which is why every file in that folder has to stay together.

## Adding games to Steam

You can add games any of these ways:

- **Add Games dialog:** click the **Add Games** button next to Steam's own "Add a Game" (or **Add Games…** in the macOS menu bar). It scans your ROM folders (starting with `~/ROMs` or EmuDeck's folder, plus any others you add), using one subfolder per console (`snes`, `psx`, `gba`, …), picks an installed emulator for each game, and adds the games to Steam in one go.
  - On Linux it finds emulators on your `PATH`, in `~/.local/bin`, `~/bin` and `/opt`, Flathub installs, and AppImages in `~/Applications` (where EmuDeck puts them), `~/AppImages`, `~/Downloads` or on the Desktop.
  - On Windows it looks in `Program Files`, `AppData`, your user folder, folders like `D:\Emulators`, `D:\Games\PCSX2` or `D:\PCSX2`, EmuDeck, RetroBat, LaunchBox, Scoop, Steam's own RetroArch, and on your `PATH`. The program can have any of its usual names (`pcsx2.exe`, `pcsx2-qtx64-avx2.exe`, …), and inside an `Emulators` folder its own folder can be called anything (`D:\Emulators\PS2`).
  - An emulator one of your Steam games already uses is found wherever it is. For any other place, or a program you renamed to something else, click **Locate…** next to the emulator in Settings.
- **Add one game or program:** click **Add game…** in Add Games and pick any file: a ROM from anywhere on your computer, a PC game or an app.
  - For a ROM, the app fills in the console, the emulator and RetroArch's core. Change any of them, or choose **Another program…** to open it with an emulator the app doesn't know.
  - **Launch settings** shows the exact target, launch options and start folder Steam gets, and you can edit all three.
  - The form tells you whether achievements can show. A program, or a game opened in a way the app doesn't recognize, becomes a regular non-Steam game without them.
- **From Big Picture or Game Mode:** open **Settings > RetroAchievements > Add Games**, or press **X** on the library's **Non-Steam** tab. It does the same with a controller: scan, choose what to add, add one game by hand, and add or remove ROM folders. Press **X** on a game to change its name or emulator. Images are edited in the desktop window.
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

## Settings and storage in Big Picture

**Settings > RetroAchievements** has the app's settings: your account, what shows on game pages, emulators and their folders, PlayStation 3, RecompLauncher and starting at login. The log, diagnostics and **Uninstall…** stay in the **RetroAchievements** dialog of Steam's desktop library.

**Settings > Storage** lists the emulated games you have in Steam next to your Steam games, with the space they take: every disc and track of a game, or a PS3 game's whole folder.

- Steam only shows drives that have a Steam library on them, so a game on any other drive isn't listed. Programs and PC games you added yourself aren't either.
- **Uninstall** asks what you want. **Remove from Steam** keeps the files. **Delete the files too** shows each file first and moves them to the Trash (the Recycle Bin on Windows); the space is free once you empty it. If a drive has no Trash, the app asks again before it deletes anything for good.
- In Game Mode (Steam Deck, Bazzite) nothing can empty the Trash, so **Delete the files too** asks one thing more: **Move to the Trash**, which frees the space once you empty it in desktop mode, or **Delete for good**, which frees it now.
- Some files can't be deleted from here: games that are a folder of loose files, PS3 discs in a folder with other things in it, files another game in Steam uses too, and games RecompLauncher installed. The dialog says why.
- Steam can't move these games to another drive. Move the files yourself and add the games again.

**Your achievements in the Friends tab.** The **Friends** tab on Big Picture's home shows what you unlocked in RetroAchievements, PlayStation 3, Recomp and community games in the last year, in between your and your friends' Steam activity. Choose an achievement to open its game's achievements page.

- Only you see them, on this device. Nothing is sent to Steam, so your friends don't see them in theirs.
- Games you hid in Steam are left out.
- It's on by default. Turn it off in **Settings > RetroAchievements > On the home page**, or in **RetroAchievements > Library** in the desktop library.

If a Steam update changes the parts these pages are made of, they disappear until the app is updated; the desktop windows keep working.

## Community Achievements

Some Steam games never got the achievements their console version had. The app adds them. The first is **LEGO® Star Wars™: The Complete Saga**, with 41 achievements from its Xbox 360 version.

![LEGO Star Wars: The Complete Saga in Steam with 14 of 41 achievements unlocked (example progress)](screenshots/community-achievements.png)

- **Turn it on:** open the **RetroAchievements** dialog, go to **Community Achievements** and click the game. It has to be installed. Its achievements are downloaded at that point, not before. Click it again to stop tracking and keep your progress.
- **Your old saves count:** what you've already done is unlocked right away, without a pop-up or a made-up date.
- **Rarity:** **Show Global Stats (Xbox)** on the achievements page shows how many Xbox players have each one.
- **Read-only:** the app only reads the game and its saves. Progress stays on this computer, and nothing is unlocked on Xbox, your Steam profile or RetroAchievements.

## PlayStation 3 trophies (RPCS3)

RetroAchievements doesn't cover the PS3, but RPCS3 keeps the trophies you earn. The app reads them and shows them in Steam: on the game page, in the activity feed, on Steam's achievements page, in the overlay and in Big Picture. This works without signing in to RetroAchievements, so with RPCS3 games in your library you can close the sign-in dialog.

![A PS3 game's page in Steam with a Platinum, its trophies in the activity feed, and links to RPCS3's compatibility, forum and wiki pages (example progress)](screenshots/ps3-trophies.png)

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

## Recomp achievements (RecompLauncher)

[RecompLauncher](https://recomplauncher.com) installs recompiled and decompiled console games and has its own achievements for many of them. The app reads the ones you've earned and shows them on the game's page, in the activity feed, on Steam's achievements page, in the overlay and in Big Picture. This works without signing in to RetroAchievements.

![A recompiled PS3 game's page in Steam, with its achievements shown as bronze, silver and gold trophies, its bonus set under Subsets and links to the project (example progress)](screenshots/recomp-trophies.png)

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

## When something looks wrong

- **"Couldn't check this ROM version":** the app couldn't fingerprint this file, so it matched the game by name. This happens with compressed or encrypted formats rcheevos doesn't hash directly (Wii `.rvz` / `.wbfs`, bzip2 `.rvz`, `.gcz`/`.ciso`/`.nkit.iso`, `.cso`/`.zso`, `.iso.gz`, PS1 `.pbp`, encrypted 3DS ROMs, unreadable `.chd`), and `.zip` or `.7z` archives that are damaged, password-protected, or over 512 MiB unpacked. Your emulator can still unlock achievements.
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

## Uninstalling

In Steam, open the **RetroAchievements** dialog, click **Uninstall…**, and confirm. You can also choose **Uninstall…** from the menu bar (macOS), the tray (Windows) or a right-click on the app's entry in the app menu (Linux), or run `steam-retroachievements --uninstall` in a terminal (Linux). These work without Steam. This removes:
- the developer switch
- your saved sign-in
- cached data and the log
- open at login
- the app-menu entry (Linux)

On macOS it then moves the app to the Trash; on Linux and Windows, delete the program's folder yourself. Uninstall before you delete the folder: deleting it alone leaves the rest behind. Restart Steam afterwards. Games the app added stay in your library.

## How it works and privacy

- The app turns on Steam's built-in developer switch: an empty file named `.cef-enable-remote-debugging` in Steam's install folder (inside Steam's app bundle on macOS, `~/.steam/steam` and any Flatpak or Snap install on Linux, the folder with `steam.exe` on Windows). With it, Steam opens port 8080 on this computer (`127.0.0.1` only) and lets local programs talk to its interface there, for as long as Steam runs.
- By default the switch stays on after the app quits. To have the app remove it when it quits, turn off **Keep Steam's debug port on after quitting** in Settings, or choose **Quit and Close Steam's Debug Port** from the menu bar (macOS) or tray (Windows). Steam closes the port the next time it starts, and the app turns the switch back on (asking you to restart Steam) the next time it runs.
- The app adds one small script to Steam's interface. The script draws the panel, and the app does everything else:
  - fingerprints your ROMs with RetroAchievements' own code (rcheevos)
  - talks to the RetroAchievements API
  - reads RPCS3's trophy files, which stay on this computer
  - reads RecompLauncher's achievement files, which stay on this computer too
  - for a game you picked under **Community Achievements**, reads the running game and its saves, and keeps your progress on this computer
  - keeps your Web API key: in the macOS Keychain, on Linux in a file only your user account can read, or on Windows encrypted with your Windows account (DPAPI), so other users and other PCs can't read it. You type the key into a dialog inside Steam, so Steam's interface sees it once while you sign in.
- The app itself opens no network ports (the one above is Steam's) and never changes anything in your Steam account. It only adds library shortcuts when you ask it to.
- It goes online only to talk to RetroAchievements, to check GitHub for a newer release, to look up a PS3 game's forum and wiki pages on rpcs3.net (when you open its page; it sends only the game's serial, such as `BLUS31175`, and keeps the answer for a week), to read a RecompLauncher game's project description on GitHub for its name (it sends only the project's address, once per game a month), to read that project's updates, description page and screenshots on GitHub for the game's page (when you open it; the text is kept for a day), to find the pictures of a RecompLauncher game's achievements (it sends the game's title to Steam's store search, and downloads the pictures from Steam, Microsoft or RetroAchievements, usually once per game), and, if you turn on artwork downloads or edit a game's artwork, to fetch images from SteamGridDB (it sends the games' titles), and to download a game's package from GitHub when you pick it under **Community Achievements**. No tracking, no analytics.
