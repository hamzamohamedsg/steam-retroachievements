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

Steam knows nothing about your retro games. This app fills in their pages with your achievements, leaderboards and activity, drawn with Steam's own styles. It works in the desktop library, the in-game overlay, Big Picture and Game Mode on Steam Deck.

| Big Picture | Achievements page |
|---|---|
| ![The game's achievements in Big Picture mode, the focused one showing its name, description and rarity](docs/screenshots/big-picture.png) | ![All of the game's achievements, with unlock dates and rarity](docs/screenshots/achievements.png) |

| Add Games | Game Mode |
|---|---|
| ![The Add Games dialog listing games, with a preview of how the picked one looks in Steam](docs/screenshots/add-games.png) | ![The in-game menu's Achievements page in Game Mode, with unlock dates and rarity](docs/screenshots/game-mode-achievements.png) |

## ⚡ Features

- **Achievements** with progress, rarity, subsets and Steam's own pop-ups when you unlock one
- **Leaderboards** with your rank and everyone's scores
- **Activity and community**: your unlocks by day, news about the game, comments and top players
- **Add Games**: scans your ROM folders, picks an emulator and adds the games to Steam, with artwork if you like
- **Your whole RetroAchievements library** in Steam, even games you haven't installed yet
- **ROM check**: warns you when your version of a game won't unlock achievements
- **Full controller support** in Big Picture and Game Mode

**Emulators:** RetroArch, DuckStation, PCSX2, PPSSPP, Dolphin, Flycast, SkyEmu and RPCS3. Shortcuts from Steam ROM Manager and EmuDeck work too.

Everything in detail: **[Guide](docs/guide.md)**

## 📥 Installation

1. Download the [**latest release**](../../releases/latest) and open the app:
   - **macOS:** unzip it, drag the app into **Applications** and open it. If macOS blocks it, click **Open Anyway** in **System Settings > Privacy & Security**.
   - **Windows:** unzip it and run `SteamRetroAchievements.exe`. If SmartScreen warns you, choose **More info > Run anyway**.
   - **Linux and Steam Deck:** unpack it and open `steam-retroachievements` (on a Steam Deck, in Desktop Mode).
2. Restart Steam if the app asks.
3. Sign in to the dialog that opens in Steam, with your RetroAchievements username and [Web API key](https://retroachievements.org/settings?tab=applications).
4. Sign in to RetroAchievements **in your emulators** too. They unlock the achievements; this app shows them.

Then click **Add Games** at the bottom of Steam's library. More ways to add games are in the [guide](docs/guide.md#adding-games-to-steam).

## 🎮 Community Achievements

Achievements for Steam games that never got the ones their console version had. The first is **LEGO® Star Wars™: The Complete Saga**, with 41. Turn it on in the app's settings, under **Community Achievements**. [More](docs/guide.md#community-achievements)

![LEGO Star Wars: The Complete Saga in Steam with 14 of 41 achievements unlocked (example progress)](docs/screenshots/community-achievements.png)

## 🧩 Recomp Achievements (RecompLauncher)

Recompiled games you play through [RecompLauncher](https://recomplauncher.com) show the achievements you've earned there. Open the game's **Achievements** tab in RecompLauncher once, then add it from **Add Games**. No RetroAchievements account needed. [More](docs/guide.md#recomp-achievements-recomplauncher)

![A recompiled PS3 game's page in Steam, with its achievements shown as trophies (example progress)](docs/screenshots/recomp-trophies.png)

## 🏆 PlayStation 3 Trophies (RPCS3)

Your RPCS3 games show their bronze, silver, gold and platinum trophies. Start each game once in RPCS3, then add it from **Add Games**. No RetroAchievements account needed. [More](docs/guide.md#playstation-3-trophies-rpcs3)

![A PS3 game's page in Steam with a Platinum and its trophies in the activity feed (example progress)](docs/screenshots/ps3-trophies.png)

## 🩺 Help

- **Something looks wrong?** See the [list of common problems](docs/guide.md#when-something-looks-wrong).
- **Report a problem:** click **Copy Diagnostics** in the **RetroAchievements** dialog and paste it into a [new issue](../../issues/new). Your username and keys are left out.
- **Uninstall:** click **Uninstall…** in the same dialog before you delete the app. Games you added stay in your library.

## 🔒 Privacy

No tracking and no analytics. Your Web API key is stored safely on your computer, and the app never changes your Steam account, your saves, or anything in RPCS3 and RecompLauncher. It works by turning on Steam's developer port, which only programs on your computer can reach. What it reads and which sites it contacts is in the [guide](docs/guide.md#how-it-works-and-privacy).

## 🛠️ Building

See [docs/building.md](docs/building.md).

## 📄 License

[MIT](LICENSE). Includes [rcheevos](https://github.com/RetroAchievements/rcheevos), also MIT; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

<sub>Not affiliated with or endorsed by Valve or RetroAchievements. Steam is a trademark of Valve Corporation.</sub>
