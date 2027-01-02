# Steam internals on macOS (verified 2026-10-31)

Steam client build 1792618285, macOS 27.0.1, arm64. All expressions run in `SharedJSContext` (`node scripts/steam-eval.mjs '<expr>'`).

## Open
- None.

**Steam's achievements update (client 1794536281, 2026-11-11) replaced what Q13's achievements page and perfect-game notes, Q16's window data and Q18's entries describe: see Q20.**

**Client 1797451042 (2026-12-16) replaced Q8's webpack modules with a Vite bundle, and renamed one of Q20's queries: see Q21.**

## Q1 Bundle id, port, target
- `osascript -e 'id of app "Steam"'` → `com.valvesoftware.steam`
- With the marker present, Steam Helper starts with `--remote-debugging-address=127.0.0.1 --remote-debugging-port=8080`. `http://127.0.0.1:8080/json` answered 4 s after `open -a Steam`, with a `page` target titled `SharedJSContext` that has a `webSocketDebuggerUrl`.

## Q2 Desktop window document
- `g_PopupManager.GetExistingPopup("SP Desktop_uid0").m_popup.document` → title `"Steam"`.
- Other popups (from `g_PopupManager.m_mapPopups`): `friendslist_uid0` and `contextmenu_N_uid0`.
- `g_PopupManager.AddPopupCreatedCallback` exists, but the heartbeat re-reads `GetExistingPopup` instead.

## Q3 Route
- `MainWindowBrowserManager.m_lastLocation.pathname` → `/library/home`, or `/library/app/2903182577` on a game page.
- Navigating for tests: `MainWindowBrowserManager.m_history.push("/library/app/<id>")`.

## Q4 Shortcut detection and details
- `appStore.GetAppOverviewByAppID(id)` → `{display_name, app_type: 1073741824}` for shortcuts.
- `appDetailsStore.GetAppDetails(id)` returns **null** for a shortcut until something subscribes. Use the subscription instead:

```js
new Promise(res => { const h = SteamClient.Apps.RegisterForAppDetails(id, d => { res(d); h?.unregister?.(); }); setTimeout(() => res(null), 3000); })
```

- The details have `strShortcutExe` (quoted, e.g. `"\"/Applications/RetroArch.app/Contents/MacOS/RetroArch\""`), `strShortcutStartDir`, `strShortcutLaunchOptions` (same as `strLaunchOptions`), and `bShortcutIsVR`.

## Q5 All shortcuts
- `[...appStore.m_mapApps.values()].filter(a => a.app_type === 1073741824).map(a => ({appid: a.appid, name: a.display_name}))`. Read exe and launch options for each one through Q4's subscription.

## Q6 Adding and removing shortcuts
- `await SteamClient.Apps.AddShortcut(name, exe, "", "")` resolves to the new appid (e.g. `2903182577`).
  - **It rejects with `{result: 2}` when the exe file doesn't exist.**
  - **It ignores `name`:** the new shortcut is named after the app.
- After adding, set every field explicitly:
  - `SteamClient.Apps.SetShortcutName(id, name)`
  - `SetShortcutExe(id, "\"<exe>\"")`, which accepts a path that doesn't exist yet
  - `SetShortcutStartDir(id, "\"<dir>/\"")`
  - `SetShortcutLaunchOptions(id, opts)`
- To remove: `SteamClient.Apps.RemoveShortcut(id)`.
- Test shortcut kept for later tasks: appid **2903182577**, name `Super Mario Bros.`, exe `"/Applications/RetroArch.app/Contents/MacOS/RetroArch"`, start dir `"/Applications/RetroArch.app/Contents/MacOS/"`, launch options `-L "/Users/mmtechstore/Library/Application Support/RetroArch/cores/fceumm_libretro.dylib" "/Users/mmtechstore/ROMs/nes/Super Mario Bros. (World).nes"`. It was created from `/System/Applications/Calculator.app` and then re-pointed with the setters.

## Q7 Lifetime notifications
- `SteamClient.GameSessions.RegisterForAppLifetimeNotifications(cb)` returns `{unregister}`.
- The callback shape (`unAppID`, `bRunning`) is unconfirmed until an emulator can actually launch. Check it in Task 13.

## Q8 Class maps and insertion points
- Webpack runtime: `webpackChunksteamui.push([[Math.random()], {}, r => { req = r }])`. It has no `req.c`. Call `req(id)` inside try/catch for each key of `req.m`. 499 modules export class maps (objects whose values are all strings).
- `findClass(key)`: build `key → Set(first hash of value)` across every map, then `document.querySelector([...set].map(h => "." + CSS.escape(h)).join(","))`. Keys repeat across maps, so always use the set.
- Game page keys seen: `AppDetailsMain`, `AppDetailsOverviewPanel`, `ColumnContainer`, `LeftColumn`, `RightColumn`, `RightColumnSection`, `SectionHeader`, `AppDetailsSection`, `PlayBar`.
  - **Panel goes at the top of `RightColumn`.**
  - Steam's own achievements keys for styling reference: `RightAchievementSection`, `AchievementProgress`, `AchievementProgressContainer`, `AchievementCarouselItem`, `AchievementHoverContainer`.
- Library "Add a Game" button: key `AddGameButton`, text `Add a Game`. Our button goes right after it.

## Q9 Steam styles
- Font: `"Motiva Sans", Arial, Helvetica, sans-serif`.
- Section header: 14px, `rgb(148, 161, 166)`, uppercase, letter-spacing 1px, padding-left 10px.
- Body text: `rgb(150, 150, 150)`. Section corner radius 2px. Backgrounds are transparent over the page's dark gradient.

## Q10 Images
- `https://media.retroachievements.org/Badge/250336.png` loads in the desktop document (`naturalWidth` 64). **Not blocked**, so the `image` bridge method isn't needed.

## Q11 Binding
- `node scripts/steam-eval.mjs --binding-test` → `ok`.

## Extra
- `SP_REACT` is **undefined** on this client. The panel uses plain DOM, not Steam's React.

## Q12 Big Picture (verified 2026-10-31)
- To enter: `SteamClient.UI.SetUIMode(4)`. To go back to desktop: `SetUIMode(7)`. Read the current mode with `await SteamClient.UI.GetUIMode()`.
- Window: `g_PopupManager.GetExistingPopup("SP BPM_uid0").m_popup.document`, titled `Steam Big Picture Mode`. While Big Picture is on, it's the only popup.
- Route: `SteamUIStore.GetFocusedWindowInstance().m_history.location.pathname` → `/library/app/<id>`. To navigate: `SteamUIStore.Navigate(path)`.
- Insertion point: class key `AppDetailsContent`, the tab content under ACTIVITY / YOUR STUFF / COMMUNITY / GAME INFO. The block goes at its top.

## Q13 Steam's achievements UI, reused (verified 2026-11-01)
The panel, its hover card and the View My Achievements page are built from Steam's own class names, so they look like a Steam game's. `steamUI.classes(...keys)` returns the class-map module that has all the given keys (module ids change per build; keys don't). Modules, by the keys that pick them:
- Section shell: `SectionHeader, PadLeft, LabelText` (heading) and `AppDetailsSectionContainer, AppDetailsSectionHasLabel, RightColumnSection` (`AppDetailsSection`, `Highlight`, `Body`).
- Right-column achievements: `RightAchievementSection, UnachievedSection`: `HighlightDiv, UnlockedLabel, UnlockedLabelPercent, AchievementProgressContainer, AchievementProgress, Achieved, Featured, AchievementHoverContainer, Icon, TextSection, Name, Desc, ShowDivider, Label, Additional, AdditionalItem, NotAchieved, RemainderContainer, Remainder, RemainderText`, plus the hover card's `Hover, TopSection, TopSectionAchievementIcon, Unlocked`. Icons: `AchievementIconWrapper, Icon`. Button: `AppDetailsButton, BottomRight` with the global `DialogButton _DialogLayout Secondary Focusable`.
- Hover card: `HoverPositionOuter, HoverPosition` (`Ready`; the outer node is a `popover="manual"` shown with `showPopover()`), `AppDetailsHover, BlurContainer` (`Background`).
- Achievements page (Steam's route `/library/app/<id>/achievements/my/individual`, mounted inside `AppDetailsMain`): `AchievementsOverlayContainer, AchievementsPageContainer, CloseButton`; `GamepadPage, Flexed, OverflowHidden`; `HeaderContainer, AchievementTabs, MyAchievementsHeader` (`Page, Background, Blur, HeaderImage, Container, List`); `StatsBlock, BigStat, AchievementSearchHeader` (`Title, GameIcon, Stat, StatLabelAndValue, ProgressLabel, Label, Progress, LeftContent, SearchField`); `GamepadTabbedPage, TabRow, TabTitle` (`Tab, Selected, RightAddon, TabContents, TabContentsScroll`); `AchievementListItemBase, AchievementTitle, UnlockDate` (rows); `GreyBackground, Visibility, Visible` (images).
- Perfect game (verified 2026-11-04): Steam's game page adds `AllAchieved` to `HighlightDiv`, says `#AppDetails_PlayerUnlockedPercentAll` ("You've unlocked all achievements! n/n") and appends its full-colour achievement icon with class `Ribbon` (same module); its CSS pads the box and puts the 72px icon on the left (48px on the right under `.BasicUI`). The achievements page adds `PerfectGame` to `HeaderContainer` and puts the icon, class `Ribbon` of `StatsBlock, BigStat, AchievementSearchHeader`, first in `BigStat`. Steam's own page (overlay, in-game menu) decides it from its store data: earned = achieved, total = achieved + unachieved + hidden. Library tiles mark it only when sorted by achievement %, from `m_achievementProgress.mapCache` (fetched from Steam's servers).
- Progress bars: `ProgressBar, Percent, Indeterminate, TimeRemaining`. `ProgressBar, Percent` alone matches the achievement-list module first and draws nothing. Steam sets the fill colour inline: `background: var(--gpColor-Blue, #1a9fff)`.
- Unlisted helpers recreated in our CSS: the heading's reset (`margin: 0; font: unset` under `:where`) and the icon row's flex wrapper.
- A non-Steam game's left column holds a dashed notice: `AppDetailsSection` containing `Body` of the module with `OfflineButton, InnerContainer, Body`. The Details section replaces it (hidden, restored when the panel goes).

## Q14 Big Picture game page, native markup (verified 2026-11-01)
- Route: `SteamUIStore.WindowStore.GamepadUIMainWindowInstance.m_history` (`GetFocusedWindowInstance()` is null while another app has focus). Tabs show in the path: `/library/app/<id>/tab/WhatsNew` (ACTIVITY), `/tab/YourStuff`.
- Both tabs render into `AppDetailsContent > SeekTarget`. A shortcut's SeekTarget is empty on ACTIVITY and holds Media and Notes on YOUR STUFF; our sections go at its top.
- YOUR STUFF Achievements: section shell (Q13) + `Highlight HighlightDiv`, then `Body` + `BodyStopJiggle BasicAppDetailsAchievementsSectionBody` (module `RightAchievementSection, UnachievedSection`). Rows are `BoxCarousel, BoxCarouselContents, ListElement` carousels (inline: wrapper `margin: 0 -10px`, contents `padding/scroll-padding: 0 10px`, list and items `display: contents`), items `AchievementCarouselItem` > `Achieved|NotAchieved` > `AchievementHoverContainer` > `AchievementIconWrapper Icon CarouselIcon [Prioritized]`. The **focused** item gets `Detailed` plus `AchivementCarouselItemDetails` (`Name, Description, Achieved`). Labels: `h3.LockedAchievementsLabel`.
- ACTIVITY: `AppDetailsSection ActivityFeedContainer` > `Body InnerContainer` > `AppActivityDay` (`h4.AppActivityDate` + `Rule`) > `Event` > `EventHeadline` (`EventActorAvatar` with `avatarHolder/avatarStatus/avatar`, `SpanEvent > ActorName > playerName`) + `EventBody` > carousel `ActivityAchievementUnlocked` of `PrimaryAchievement Achieved Featured` (`TextSection Name Desc`). Modules: `AppActivityDay, EventHeadline`; `ActivityFeedContainer, Rollup, FetchMoreContainer`; `avatarHolder, avatarStatus, avatarFrame`; `playerName, statusAndName`.
- Own persona: `friendStore.m_FriendsUIFriendStore.self.persona` (`m_strPlayerName`, `avatar_url_full`).
- Controller: nav nodes take `actionDescriptionMap` (`{1: "View My Achievements"}` puts that on the footer's A). Buttons (`OK 1, CANCEL 2, BUMPER_LEFT 5, BUMPER_RIGHT 6, DIR_UP 9 … DIR_RIGHT 12`) reach the focused element as `vgp_onbuttondown` (`detail.button`), then `vgp_onok`/`vgp_oncancel`; `stopPropagation()+preventDefault()` claims one. Steam's focus ring comes from its React Focusable, not the nav tree, so our items style `:focus` themselves. Children are ordered by Steam (DOM/geometry), not registration order.
- Testing without a controller: `FocusNavController.DispatchVirtualGamepad("vgp_onbuttondown", {button, source: 1})` then `"vgp_onbuttonup"`; the focused node is `context.m_LastActiveNavTree.GetLastFocusedNode()`. Screenshots: CDP `Page.captureScreenshot` on the "Steam Big Picture Mode" target (only while the window is visible).
- Desktop game page: the same Activity section sits in `LeftColumn > SeekTarget`. No carousel: `ActivityAchievementUnlocked Panel` with inline `grid-template-columns: repeat(auto-fit, [col-start] minmax(49%, 260px) [col-end])`, items wrapped in `role=listitem` `display: contents`. The name is blue through the global `online` class on `ActorName`.
- Desktop (i) game details: a `MenuButton` (`DotDotDot` > `SVGIcon_Information`) in each `AppButtonsContainer` (in-page play bar and its sticky copy), before `FavoriteButton`; `MenuActive` while open. It toggles `AppGameInfoContainer` (module `AppGameInfoContainer, AppDetailsCollapsed`), placed right after the in-page play bar: `AppDetailsCollapsed` + `height: 0px`, or `AppDetailsExpanded` + the content's height. Content module `AssociationList, GameDescription, Portrait` (`Container > InnerContainer > Portrait | Description SectionContainer | Stats SectionContainer > AssociationList(Label, Association > Name)`). A shortcut has none of this; its portrait art is `appStore.GetCustomVerticalCapsuleURLs(overview)` (jpg, png). Steam's button only reacts to trusted clicks (CDP `Input.dispatchMouseEvent`), not `el.click()`.

## Q15 Playtime and Last Played (verified 2026-11-02)
- The play bar's stats (`GameStatsSection`, module keys `GameStatsSection, PlaytimeLabel`) draw for shortcuts too, in this order: Cloud Status, Last Played, Play Time, then Achievements. Last Played reads `details.rtLastTimePlayed` and shows only while `details.nPlaytimeForever` (minutes) isn't 0; Play Time reads `details.nPlaytimeForever`. A shortcut has both at 0, so the section is empty.
- Details: `appDetailsStore.m_mapAppData.get(appid).details`, a plain object. Assigning a new object redraws the play bar; changing a field doesn't. Steam replaces it whenever it hears about the app again.
- Overview (`appStore.GetAppOverviewByAppID`): `minutes_playtime_forever` (Hours Played sort and its sections), `rt_last_time_played` (Last Played sort and sections; a shortcut keeps the time Steam last launched it), `rt_recent_activity_time` (Recent Games), `minutes_playtime_last_two_weeks` (the Recent Games card's "Last two weeks"). All MobX observables.
- `appStore.UpdateAppOverview` is a bound action (not writable), and Steam rebuilds changed overviews with `InitFromProto`, on the overview base class's prototype (writable): that's the hook for putting values back.
- RA side: `API_GetGameInfoAndUserProgress` has `UserTotalPlaytime` (seconds); `API_GetUserRecentlyPlayedGames` (`c` up to 50, `o` offset) has `LastPlayed` per game, newest first.

## Q16 In-game overlay achievements (verified 2026-11-04)
- Each running game gets an overlay popup: `SteamUIStore.WindowStore.OverlayWindows` (from `m_mapOverlayPopupByPID`), titled `SP Overlay: <pid>/<browser>/…`. `w.params.appid` is the game; `w.m_DesktopOverlay.overlay_active` is true while Shift+Tab is open.
- Testing without a game: `SteamUIStore.WindowStore.OnOverlayBrowserCreated({m_unPID: 0, m_nBrowserID: -1, m_eBrowserType: 0, m_unAppID: id, m_gameID: overview.m_gameid}, 1280, 800, 1)` (Steam's own `AddTestWindowsOverlayBrowser` leaves out `m_gameID`, so nothing draws), then `m_DesktopOverlay.SetIsOverlayActive(true)` and `SetWindowVisibility("Achievements", 1)`. Close it with `OnOverlayBrowserClosed(w.params.browserInfo)`. Screenshot the `SP Overlay` target and each window's `about:blank?createflags=4114…` target with CDP `Page.captureScreenshot`.
- The toolbar's Achievements button is disabled unless `details.achievements.nTotal > 0`; the Achievements window also checks `appDetailsStore.GetAchievements(appid).nTotal`. The Big Picture in-game menu's Achievements entry checks the same field.
- The window's list comes from the store with `m_mapMyAchievements` (webpack module export; find it by that key): `m_mapMyAchievements.set(appid, {data: {achieved, unachieved, hidden}})` (objects keyed by `strID`) and `m_mapGlobalAchievements.set(appid, {data: {strID: percent}})`. Entries have the shape of `SteamClient.Apps.GetMyAchievementsForApp(appid)`'s `rgAchievements`: `strID, strName, strDescription, bAchieved, rtUnlocked, strImage, bHidden, flMinProgress, flCurrentProgress, flMaxProgress, flAchieved`. The "% of players" line and the unlock date show only when `rtUnlocked` is set. Game Overview's Your Achievements lists unlocks from the last 7 days.
- The window has no hardcore or subset fields. The store holds one set at a time, and our set icons go in the empty `AchievementSearchHeader > LeftContent` (module `StatsBlock, BigStat, AchievementSearchHeader`) left of Search; swapping the store's data redraws the list and header count. The window's document: `w.m_DesktopOverlay.GetPopupForWindow("Achievements").document`.
- Desktop overlay: mouse and keyboard only (its focus contexts have no gamepad navigation trees). Buttons take Tab and Enter; test with trusted keys, CDP `Input.dispatchKeyEvent` on the window's target.
- Game Mode and Big Picture draw the running game's menu in the main gamepad window (`SteamUIStore.GetWindowForRunningAppNavigation()` is `GamepadUIMainWindowInstance`), at `/apprunning`; its Achievements entry (`/app/<id>/overlay/achievements`) shows when `details.achievements.nTotal > 0` and renders the same window contents, with the same `LeftContent` slot. Steam bounces that route to Home unless the game runs: for testing, push the appid into `SteamUIStore.m_runningAppIDs`, `SteamUIStore.NavigateToRunningApp()`, then `GamepadUIMainWindowInstance.Navigate(route)`, and remove it afterwards. Drive it with `FocusNavController.DispatchVirtualGamepad` (Q14).
- `details.achievements` is `{nTotal, nAchieved, vecHighlight (unlocked, newest first), vecUnachieved, vecAchievedHidden}`. With it set, the desktop play bar draws Steam's own Achievements stat (`MiniAchievements`), which the panel hides in favour of ours. Big Picture's game page and the desktop right column draw nothing extra for a shortcut.

## Q17 Achievement toasts (verified 2026-11-04)
- `NotificationStore` (global) is Steam's toast queue. `SteamClient.Notifications.RegisterForNotifications(NotificationStore.OnNotification)` is how the client delivers native ones, an achievement unlock among them: `OnNotification(id, eType, bytes)`.
- The achievement entry of `NotificationStore.GetNotificationTargets()` is the one with `strTest === "Achievement"` (key `5`, the eType). Its `proto.fromObject({achievement_id, appid, name, description, image_url, achieved, rtime_unlocked})` + `serializeBinary()` builds the bytes. IDs come from `NotificationStore.m_nNextTestNotificationID++`, like Steam's own client-side toasts.
- `global_achieved_pct` (added 2026-12-26) is the share of players who have it. Under 10 gives the icon Steam's gold "rare" glow, and 0 counts as under 10: leave the field out when the share is unknown.
- It honours Steam's settings (`achievement_notification_toast`, toast sounds, no toasts in game) and adds the unlock to the bell tray.
- Desktop: a `notificationtoasts_<id>_desktop` popup in the corner, dropped while a fullscreen window covers the main monitor. The focused game's overlay pops the same queue (`PopNextToastNotification(appid)` takes its own `m_mapAppOverlayToasts` first, then the shared one). Big Picture / Game Mode: a toast at the top right of the gamepad UI, in its own window (not in `SP BPM`'s document; check with a real screen capture).
- RA side: `API_GetUserRecentAchievements` (`m` minutes back) has `AchievementID, Title, Description, BadgeName, Date` (UTC). The legacy `API/` routes have no app-level throttle; RA asks for restraint, so the app asks every 3 s, only while a matched shortcut runs.

## Q18 Library tiles' achievement progress (verified 2026-11-08)
- The Achievements sort, its sections and the tiles' `n% Complete` / `No Achievements` / 100% ribbon all read the global `appAchievementProgressCache`: `BGameHasAchievements(id)` (`mapCache.get(id).total > 0`, true when there's no entry) and `GetAchievementProgress(id)` (`percentage`; the ribbon shows at exactly 100). `m_achievementProgress.mapCache` is a MobX map, so `set` redraws and re-sorts.
- Entries: `{appid, unlocked, total, percentage, all_unlocked, cache_time, vetted}`. Steam's servers answer `total: 0` for a shortcut, hence "No Achievements". It asks again when `overview.rt_last_time_played > cache_time`, and saves the map to `achievement_progress.json` after each reply.

## Q19 Big Picture's library tabs (verified 2026-11-08)
- Route: `/library/tab/<id>` (`AllGames`, `Installed`, `DesktopApps` = Non-Steam). The tab's root has class key `DesktopApps`.
- `collectionStore.allGamesCollection` is a MobX computed: in the gamepad UI it drops everything where `BIsShortcut()` is true. The Non-Steam tab's `deckDesktopApps` keeps only those. The property isn't configurable; the computed is at `collectionStore[<mobx administration symbol>].values_.get("allGamesCollection")` and its `derivation` is writable.
- `localGamesCollection` (the Installed tab, and "Installed" among the collections) works the same way: it keeps `local_per_client_data.installed`, then drops shortcuts in the gamepad UI. Every real shortcut counts as installed; the script's games without a ROM don't.
- **Never write to a Steam store inside a derivation.** Calling `SetApps` on the new collection there, plus forcing a rebuild with `SetApps` on `type-games`, pinned the web helper at 100% CPU until Steam restarted it. Letting matched games past `BIsShortcut()` only while the derivation runs writes nothing. A computed built before the hook doesn't depend on anything new until it runs again: `computed.trackAndCompute()`.
- X (`SECONDARY`) is free on the Non-Steam tab. Steam's grid stops `vgp_onbuttondown` before the document, so listen in the capture phase. Footer hints come from `actionDescriptionMap` up the focus tree (`BuildConsolidatedActionDescriptionMap`); a key set to null hides a parent's hint. A tab redraw resets a node's properties.
- Menu markup: module `BasicContextMenuModal, BasicContextMenuContainer, contextMenuItem` (`contextMenuContents`, `Focused`), with the global `BasicUIContextMenu` on the outer node.

## Q20 Achievement sets and the new achievements page (verified 2026-11-15, build 1794536281)
Steam's 2026-11-11 client update (Achievement Sets) rebuilt every achievements view on one component and one data source.
- **One page everywhere.** The library route `/library/app/<id>/achievements/my/individual` (desktop and Big Picture), the desktop overlay's Achievements window and Game Mode's `/app/<id>/overlay/achievements` all draw the same component. The old page (`AchievementListItemBase`, `StatsBlock`, `AchievementSearchHeader > LeftContent`, My/Global tabs) is unreachable, though its classes still ship. Desktop: `MainWindowBrowserManager.m_history.push(route)`; Big Picture: `SteamUIStore.Navigate(route)`. Its close button and B go back to the game page.
- **Data: three react-query entries per game**, not the old store. Keys `["achievements", appid, "schema"]`, `[…, "globalpercentages"]`, `[…, "user_achievements", steamid]` (`App.m_CurrentUser.strSteamID`). Plain objects:
  - schema: `{appid, language, schema_hash, schema_version, groups: [{id, name, archived, ispublic, developeronly, dlcappid, order, achievements: [{internal_key, api_name, name, description, hidden, archived, icon_achieved, icon_unachieved, groupid, min_progress, max_progress}]}]}`. Group 0 is "Base Game" (its name is ignored).
  - global: `{percentages: {[internal_key]: percent}}`. Under 10 is "rare" (gold glow, rare count).
  - user: `{appid, steamid, schema_hash, achievements: {[internal_key]: {internal_key, unlocked, unlock_time, progress}}, groups: {[groupid]: {groupid, is_achievable, completed_achievements, is_completed, time_completed}}}`.
- **The client**: a webpack export with `getQueryCache` and `defaultQueryOptions` (TanStack Query). For a shortcut Steam asks its servers and caches empty answers ("0 achievements", "This game is not in your library").
- **Seeding** (what `feedSteam` does): `cache.build(client, client.defaultQueryOptions({queryKey, gcTime: Infinity}))`, then `query.setState({data, status: "success", fetchStatus: "idle", error: null, dataUpdatedAt})`.
  - `setState`, not `setQueryData`: Steam persists "success" updates to disk.
  - `dataUpdatedAt` far in the future keeps it fresh (user data goes stale after 10 minutes, the rest after 24 hours), and it must change with the data: the derived summary's key holds each source's date.
  - Steam drops an unwatched entry after 5 minutes (`build` doesn't change an existing entry's `gcTime`) and restores its own answer at startup, so each tick puts ours back when `query.state.data` isn't the object we set.
- **Sets** are the schema's groups. `dlcappid` set → purple, "DLC: <name>", and "Available in the Steam Store" when not achievable. `user.groups[id].is_achievable` decides whether a set counts: one that doesn't shows as a bare heading and its locked achievements aren't listed at all. Since the client of 2026-12-22 the totals also count the locked achievements of a plain set that isn't achievable, as soon as anything in the game is unlocked (3/59 for 3/35), so RA's subsets only go in once something in them is unlocked.
- **Set switcher** (2027-01-01): every set seeded would count toward Steam's totals, so only one is: the game's own, or the subset picked in the row before the leaderboards strip. `selectedView` holds the choice per game while an achievements page is open; leaving the page seeds the default again, because the play bar reads the same queries. The subset's icon sets the choice first and then navigates. The overlay's window and Game Mode's in-game page (`headerVariant: "compact"`) have no `SummaryHeading`: their header is `O9URyEnRjtc-`, beside a column that scrolls and holds the toggles and the list. Its classes are `sra-view*`: `sra-set` belongs to the activity's "New subset" entries.
- **Game page (Steam games)**: `HighlightDiv > UnlockedLabel + ProgressRow`. `ProgressRow` holds the trophies (`CompletionAwardStack` with `--award-base: 32px` > up to 3 `CompletionAward`, `Stacked` after the first, `--shine-index`; module `GroupAchievementRibbon, CompletionAward`) and `ProgressBar` > a grid (`Height Radius-lg Background Overflow` from the atoms module `Width, MinHeight, ZIndex`; `Columns Grid` from `Grid, Columns, Areas`) with inline `--height: 10px; --background: var(--color-dull-1); --overflow: hidden; --grid-columns: <unlocked per set>fr … <locked>fr` and one `Unlocked` child per set (module `CompletedCallout, Unlocked, Dimmed`) plus an empty one. Icon rows: `Columns Rows Gap Grid IconRow` with inline `--grid-columns: repeat(auto-fill, var(--icon-size)); --grid-rows: repeat(1, var(--icon-size)); --grid-gap: var(--spacing-1); --icon-size: 48px`, items `AchievementIconWrapper > img.Icon`, then a "+ N" tile. `AllAchieved`, `Ribbon`, `AchievementProgressContainer`, `Additional` and `RemainderContainer` are gone. Shortcuts still get no section (`GetSections` gives them `nonsteam, notes, screenshots`), so ours stays. Big Picture's YOUR STUFF only changed its progress row.
- **Play bar**: Steam's `MiniAchievements` reads the same queries, so it draws for a seeded shortcut and opens Steam's page.
- **Overlay toolbar**: the Achievements button is hidden for every shortcut (`buttonVisible: B => !B.BIsShortcut()`, then disabled unless `details.achievements.nTotal > 0`). The rules sit in a module-local map behind an exported `function u(B){const d=l[B];return typeof d=="function"?d():d}`; `u("Achievements")` returns the same object each time, so its `buttonVisible` can be replaced. The window and Game Mode's menu entry still check `details.achievements.nTotal`. Game Overview's "Your Achievements" still reads the old store (`m_mapMyAchievements`).
- **PS3 trophies in Steam's own views** (2026-12-30): Steam draws names and descriptions as text, so the grade is a fragment on the icon's address (`#gold`) and CSS puts the trophy before the description, matching the markup's shape. The completed-set trophy is `span[style*="--award-base"] > span > svg` everywhere. The play bar's rosette is a 36 x 36 SVG: with `circle[fill="#FFC82C"]` when complete, else `g > path[d^="M9.64304 9.49988L"]`. A library tile's markup doesn't say which game it's for: `markPlatinum` reads that from React's fiber (`memoizedProps.app`).
- **The PS3's own trophy icons**: `dev_flash/vsh/resource/explore_plugin_ft.rco`, textures `trophy128_tex_grade_*` (100 x 100, DXT5 in GIM). `np_trophy_plugin.rco` has them at 28 x 28.
- **Library tiles**: cache entries gained `groups_completed_base, groups_total_base, groups_completed_dlc, groups_total_dlc, base_game_total`. A tile reads `total`, `percentage` and `GetCompletedGroups(appid)` (`groups_completed_*`): any completed set puts the trophy beside "n% Complete".
- **Pins**: `SteamClient.Storage` key `SortedAchievements_<appid>`, by `api_name`.
- **Leaderboards strip** (2026-11-20): the page's column holds the header (`SummaryHeading` inside it), an empty div, then the block with the toggles, the search box and the sets list. The strip goes before that block: climb from `SummaryHeading` to the first ancestor with a later sibling that holds an `input[type=text]` (the labels are translated, and Steam's top search box is `type=search`). Focus nodes registered under the page's deepest nav node keep D-pad order header → strip → toggles → list. Game Mode's `/app/<id>/overlay/achievements` and Big Picture's library route draw the same markup in `GamepadUIMainWindowInstance`'s document.
- **Toasts** (Q17): unchanged. There is no "set complete" toast.
- Steam's percentages round (`toLocaleString` with no fraction digits), where ours used to floor.

## Q21 The Vite bundle (verified 2026-12-18, build 1797451042)
Steam's UI moved from webpack to Vite ES modules (`library.js` + `chunk~<hash>.js`), in the beta from 2026-11-24 and for everyone from 2026-12-16. `webpackChunksteamui` is gone, so every lookup in Q8 and Q13 failed. Both bundles are supported; the script tells them apart by that global.
- **Exports:** the loaded chunks are the `link[rel=modulepreload]` and `script[type=module]` URLs in `SharedJSContext`. `import(url)` with the same URL hands back the running module, without running it again. The query client and MobX's `observable` are still exports.
- **Not exported:** the achievements store (`m_mapMyAchievements`, Q16) and the overlay toolbar's table (`Achievements.buttonVisible`). DevTools sees them: `Runtime.getProperties` on any function of the chunk lists `[[Scopes]]`, whose first entry's `object` holds every module variable. React and the JSX factory (`jsx`, `jsxs`) aren't exported either and are found the same way. `SteamModules.swift` does this before the script runs (about 5 ms) and leaves everything in `window.__sra_modules`. MobX's descriptor cache also has an `m_mapMyAchievements` key, so check for a real map.
- **Class names:** inlined as hashed strings (`HlivdmRReCw-`), with no readable keys anywhere. `VITE_CLASSES` in `inject.js` lists the ones used. 12,974 of 12,989 were the same in the November beta and this release.
- **Finding a class again** after it changes: a stylesheet's classes keep their order in the CSS file and in the JS (`var a=`…-`,b=`…-`` runs), so a neighbour that still matches gives the place. The old names came from matching the webpack build's CSS rules to the new ones, checked against the same page's DOM in both builds.
- **Queries (Q20):** the schema's key is now `["achievements", appid, "schema_v2"]`, same shape. A new `local_user_achievements` entry is merged over the user's; for a shortcut it's null.
- **Icons:** the schema's icons are file names that `urlStore.BuildCachedAchievementIconURL(appid, icon)` turns into `steamloopback.host/clientassets/achievements/…`. A whole URL broke on that, so the script lets `https:` ones through.
- For the dev loop (`scripts/steam-eval.mjs` with `inject.js`), `window.__sra_modules` stays from the app's last connection.

## Q22 Library entries for games that aren't installed (verified 2026-12-25, Vite bundle)
"All RetroAchievements games" adds an entry to Steam's app list for each played game without a shortcut. The entries live in memory only: a Steam restart drops them, and the script puts them back.
- **Entry:** an instance of the overview class (`InitFromProto`'s owner), filled through a stub proto, app type shortcut. The appid is `0xFA000000 + RA game id`, the same every time, so favorites and collections keep working. `appStore.m_mapApps.merge(...)` adds them in one MobX transaction; `collectionStore.OnAppOverviewChange(added, removedIds)` updates the collections. The Installed and Ready to Play collections leave them out by themselves.
- **Install button:** the play button only reads `per_client_data[].display_status`; 9 is "ready to install", for shortcuts too. A click ends in `SteamClient.Installs.OpenInstallWizard([appid], clientid)`, which the script replaces for these ids.
- **Steam's client doesn't know these ids**, so nothing may pass them on: `Apps.RegisterForAppDetails` and `Apps.RemoveShortcut` are answered by the script. All three are writable own properties.
- **Details:** fields Steam parses as 64-bit numbers can't be empty strings. `strLockedBySteamID: ""` crashed the whole game page; `"76561197960265728"` means nobody.
- **A shortcut's own art** (2026-12-26): `overview.custom_images_found` has bit `type` for a JPEG and bit `type + 4` for a PNG, so `GetCustomImageURLs` is empty when nothing is set. `SetCustomArtworkForApp` replaces the other format, `ClearCustomArtworkForApp(appid, type)` removes both, and both show within a second. `SetShortcutSortAs` changes `overview.sort_as`. An icon set with `SetShortcutIcon` is only read when Steam starts (`RequestIconDataForApp` returns the old one); until then the script puts the image into `overview.icon_data`.
- **Art:** `appStore.GetCustomImageURLs(app, type)` (0 cover, 1 hero, 2 logo, 3 wide cover) and `GetIconURLForApp(app)` can return any web address. The page draws a logo only when `overview.rt_custom_image_mtime` is above 0 (`BHasCustomImages`); otherwise its position stays null and neither the logo nor the name shows.
- **Edits** (2026-12-28): the name and sort name go into the entry (`has_custom_sort_as` with `sort_as` is what Steam's `SetSortAs` reads); images come from the same two functions. They're kept in IndexedDB (`sra-library-edits`) in Steam's own browser profile, because a user's image can be 20 MB and `localStorage` holds about 5.
- **A dialog in Big Picture** must sit inside the root element of the `GamepadUI_Full_Root` focus tree. Under `body` the controller can't reach it.
- **Buttons:** `vgp_onbuttondown` bubbles to the tree's root, which then sends `vgp_onok` or `vgp_ondirection` from the focused element. To keep the D-pad inside a dialog, let `vgp_onbuttondown` through for directions and stop `vgp_ondirection` at the dialog.
- **Testing:** `FocusNavController.DispatchVirtualGamepad` presses buttons, but Big Picture's intro movie swallows them (`m_rgCatchAllGamepadInput` has a second entry while it plays).

## Q23 When Steam's UI is ready (verified 2026-12-26, Vite bundle)
Steam's globals exist before they're filled. After `SteamClient.Browser.RestartJSContext()` on a fast Mac: `appStore`, `SteamUIStore`, `g_PopupManager`, `collectionStore` and `App` at 2.3 s with an empty `m_mapApps`, `App.BFinishedInitBeforeLogin()` true at 2.7 s, `appStore.m_bIsInitialized` with every app at 2.8 s, `MainWindowBrowserManager` and `App.GetServicesInitialized()` at 2.9 s. A slow machine or a sign-in stretches that to many seconds.
- **Injecting on the first global** gave "appStore is not defined" and "MainWindowBrowserManager is not defined" in users' logs. On webpack builds, listing the modules that early also runs them before Steam does.
- **`SteamConnection.readiness`** waits for `BFinishedInitBeforeLogin` (webpack builds: `BFinishedInitStageOne`) and `m_bIsInitialized`. After 60 s without them it injects anyway, in case an update renames the signal.
- **Still there?** Every 15 s the app checks that `window.__sra` exists and puts the script back if not.
- **The bottom bar's button** can be found without its class: its text is `LocalizationManager.m_mapTokens.get("BottomBar_AddGame")`.
- **The port:** Steam's client also takes `-devtools-port <n>`. The app only knows 8080.

## Q24 Activity cards and the link bar (verified 2026-12-28, build 1797911173, Vite bundle)
Shortcuts get neither from Steam. The script draws both with its own classes (`sra-news`, `sra-links`, `sra-solid`) and Steam's values, because the webpack names for these modules are unknown and a copy survives renamed classes. The feed around them (days, headlines, unlocks) still uses Steam's classes (Q14).
- **Cards** are the same markup and size rules on the desktop and in Big Picture, where they're as wide as the page. Hashes, for finding them again: major `Mfwu5QaGDfk-`, regular `iu02kPaiRx4-`, small `LnDxTD6L7vw-`, end of the feed `QSzEGEIcc1s-`. The frame is `images/glassborder_01.png` as a border image. Labels: "Major Update", "Regular Update", "Small Update / Patch Notes", "Game Release", "News".
- **Link bar:** on the desktop right after the in-page play bar and the game-details panel (links `uvXRQ054wNo-`). Steam places links itself and moves what doesn't fit into a "…" menu; ours wrap to a second line.
- **Big Picture's links** are solid buttons in a carousel at the end of GAME INFO (tab 3). A shortcut's page has that carousel, empty.
- **RetroAchievements has no news for a game**, so `ActivityBuilder` works it out: achievements whose `DateCreated` are within 14 days of each other are one batch, the first is the set and later ones are additions. The dates say when achievements were made, not when they were published. `DateModified` changes too often to mean anything.
- **Release dates:** `Released` is a calendar day, and `ReleasedAtGranularity` (`day`, `month`, `year` or null) says how much of it is known. Null gets no entry. `/Images/000002.png` is RA's "no picture".
- **Players and comments:** `API_GetGameRankAndScore` with `t=1` (latest masters) and `API_GetComments` with `t=1`. The user "Server" is RA's log of edits. Both are kept for an hour, as is the site's `rss-news`.
- **GAME INFO's top** (Big Picture): `Container` > a notice (`#AppDetails_Shortcut_Explanation`, shortcuts only) and `InnerContainer`, a grid with the areas `portrait`, `desc`, `stats` and `features`. Steam leaves out all but the portrait for a shortcut; the script adds the rest (`Description` > `GameDescription`, `Stats` > `AssociationList`, and `sra-features` for the feature list) and hides the notice. "Found in these collections" under it is Steam's own and shows for shortcuts that are in one.
- **COMMUNITY** (Big Picture's tab 2; empty for a shortcut): Steam's "Community Content" is a CSS grid per batch, `repeat(7, minmax(250px, 1fr))` in a full-screen window, 12 px gaps, dense flow. Cards are one column wide (guides, square pictures), two (videos, 16:9), three (panoramas) or two rows tall; under each, a 31 px avatar and the author. The script's `sra-mosaic` copies that, with Steam's `NavigationLayout` `GEOMETRIC` (6) for the controller. It always shows and has no switch; masteries and comments aren't in Big Picture's ACTIVITY.
- **`Released` has no time** in what RA sends now (`1991-06-11`); it used to be `1991-06-11 00:00:00`.

## Q25 Pages in Big Picture made of Steam's own controls (verified 2027-01-02, Vite bundle)
- **Controls:** every settings control is an export of the UI chunk and can be told apart by its source text (`CONTROLS` in `inject.js`): localization keys, prop names and defaults survive minifying, names don't. Each pattern matches one export. If one is missing there are no pages at all, and the log names it.
- **Adding a page:** Steam's components call `(0, Y.jsx)(type, props)` on one shared object, which is writable, so replacing `jsx` and `jsxs` sees every element. The settings are the element whose `pages` include the route `/settings/storage`; a page is `{ visible, title, icon, route, content }`, and the string `"separator"` is allowed between them. Routes match by prefix, so `/settings/retroachievements/add-games` stays inside ours.
- **Storage page:** reads `installFolderStore`, which gets everything from `SteamClient.InstallFolder.GetInstallFolders()` (writable). `OnInstallFolderChanges(0)` makes it ask again. A row needs `nAppID, strAppName, strSortAs, rtLastPlayed, nUsedSize` and the other sizes; the drive's own total (`nUsedSize`) is the sum the bar uses.
- **Its dialogs:** uninstall is an element with `{ rgApps, bConfirmPassword, remoteClientID }`, move one with `{ apps, toFolder }`. Steam's client ignores shortcuts in both, so the script swaps in its own question for those and leaves the rest of the selection to Steam.
- **Dialogs:** `showModal(element, window)` passes `closeModal` to the element and calls the element's own when it closes, however that happens. Steam's gamepad styles fix the width of a confirm dialog at 660 px. The confirm dialog awaits `onOK` before it closes.
- **Open pages keep the script that drew them.** After a new injection their calls go nowhere, so `dispose` leaves Settings.
- **Game Mode on a Steam Deck** draws these pages in 854 × 534 CSS pixels. `IN_GAMESCOPE` in Steam's UI config says it's Game Mode. Steam has no way to empty the Trash there.

## Q26 The Friends tab on Big Picture's home (verified 2027-01-02, Vite bundle)

- The tab draws `appActivityStore.GetAppActivity(0)`: the same kind of feed as a game's, for app 0. A feed keeps a map of days (local midnight, with the zone offset of when Steam started) and a MobX computed, `appActivityByDay`, with the days that have something to show. Only the tab and its "show more" read that computed.
- **Nothing is added to the feed itself.** Steam saves its events (`GetActivityCache`), asks its servers about their games (`RequestStoreItems`) and uses the newest and oldest time to know what to ask for next. The script wraps the computed's derivation, as in Q19, and returns days of its own with both kinds of events. Steam makes a new feed object when much has happened, so `GetAppActivity` hooks whichever it returns.
- Steam loads the feed in steps. Ours from before the oldest day it has loaded wait, unless `m_bNoMoreHistoryAvailable`.
- **The row** is Steam's own component. It draws nothing for an app its store doesn't know, and a shortcut is one, but it draws an event whose `appid` is 0. So ours have 0, and `FriendRow` runs Steam's row and changes what it returns: the game's name in the heading, and the real app id for the achievements. Those then read the same cached queries as the achievements page (Q16, Q20), which gives them the percentage, the gold under 10% and the link to the page. Their game is loaded the first time its row is drawn.
- An event without comment threads gets no Like or comment box. Ours have none: those are on Steam's servers.
