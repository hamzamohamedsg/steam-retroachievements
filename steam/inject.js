// Steam-side script, injected into SharedJSContext by Steam RetroAchievements.
// It only draws what the app sends; every entry point is wrapped in safe() so nothing reaches Steam's code.
(() => {
  window.__sra?.dispose?.();

  // ---------------------------------------------------------------- bridge
  let nextId = Date.now();  // never an id the script before this one used: its replies can still arrive
  const pending = new Map(), detailsInFlight = new Map();
  let disposed = false, accountVersion = 0;
  const call = (method, params = {}, timeoutMs = 20000) => new Promise((resolve, reject) => {
    if (disposed) return reject(new Error("Disconnected"));
    const id = nextId++;
    const timer = setTimeout(() => { pending.delete(id); reject(new Error(`${method} timed out`)); }, timeoutMs);
    pending.set(id, { resolve, reject, timer });
    try { window.__sra_send(JSON.stringify({ id, method, params })); }
    catch (e) { clearTimeout(timer); pending.delete(id); reject(e); }
  });
  // Something Steam changed breaks the 500 ms tick on every run: each distinct error goes to the log once a minute, not twice a second.
  const reported = new Map();  // error text → when it was last sent
  const log = (level, message) => {
    if (disposed) return;
    try {
      const text = String(message), now = Date.now();
      if (level === "error") {
        if (now - (reported.get(text) ?? -Infinity) < 60000) return;
        if (reported.size >= 100) reported.clear();
        reported.set(text, now);
      }
      window.__sra_send(JSON.stringify({ id: 0, method: "log", params: { level, message: text } }));
    } catch (_) {}
  };
  const safe = (fn) => (...args) => {
    if (disposed) return;
    try {
      const r = fn(...args);
      return r && typeof r.catch === "function" ? r.catch((e) => log("error", e?.stack ?? e)) : r;
    } catch (e) { log("error", e?.stack ?? e); }
  };

  // ---------------------------------------------------------------- Steam lookups (docs/steam-internals.md)
  const SHORTCUT = 1073741824;
  const communityGames = new Map(), activeCommunity = new Set();
  const tracksAchievements = (appid) => activeCommunity.has(appid) || steamUI.isShortcut(appid);
  // Steam's bundle was webpack until client 1797451042 (2026-12-16) and is Vite since (docs/steam-internals.md Q21). Vite keeps no
  // readable class names, so the ones used here are listed: one object per Steam stylesheet, like webpack's class-map modules.
  // The hashes rarely change (15 of 12,989 between the November beta and this release); one that does leaves its part unstyled or missing.
  const VITE_CLASSES = [
    { AchievementIconWrapper: "Ii1w0bG4Pcc-", Icon: "CpZizjFgqhQ-", Glow: "BBTroHQoCyM-", GlowMask: "iDBkiENX-Ts-", GlowRays: "u9pUjr0QdPk-", Paused: "UCZbKArifMI-" },
    { ActivityFeedContainer: "zt9a8XZk-Pw-", InnerContainer: "riCKCQMfuLI-", Rollup: "DZe7GzEXXpM-", FetchMoreContainer: "Q-Dm9chvlNI-" },
    { AppActivityDay: "BGEtRLmyj4E-", EventHeadline: "D9hIaX3EcCo-", ActivityAchievementUnlocked: "ZGwXZgwwKa8-", ActorName: "HPTSN1L5dx0-", AppActivityDate: "l03g-bF3byg-", Event: "gD19oc1L2Rg-", NoCommentSupport: "LLuDVFgMSxo-", EventActorAvatar: "kIzUFDxii7Q-", EventBody: "jxUdB556VLE-", PrimaryAchievement: "Gx7eqwMln4w-", Rule: "Hs72YL4Rnhk-", SpanEvent: "mq1PO1PVTQs-" },
    { AppDetailsButton: "d3J8HVSgp8Y-", BottomRight: "X7iFWcf0VTY-" },
    { AppDetailsHover: "RY34pSt4Lzg-", BlurContainer: "MEcSBs6iwvw-", Background: "_3hffuT4F3zE-" },
    { AppDetailsSectionContainer: "EbDIB4Z1fD4-", AppDetailsSectionHasLabel: "UYn9R04LdYY-", RightColumnSection: "zWuReAvfrRg-", AppDetailsSection: "pPDrGEY0Zu4-", Body: "_7Ul8rpgfZss-", Highlight: "xHIANR30EtQ-" },
    { AppGameInfoContainer: "_4kRDxEI2EMY-", AppDetailsCollapsed: "ZJZjiTV1czE-", AppDetailsExpanded: "s7FS9n7C6Ds-", Glassy: "QdqXo1PG9fk-" },
    { AssociationList: "ZAmWxH6K-8w-", GameDescription: "xftA50eui60-", Portrait: "l7lg4qCRHE8-", Association: "TTOn0ilVJjs-", Container: "_1Xf7shL-iHY-", Description: "bmnzKJIt-5g-", SectionContainer: "hl0d3nd8kys-", InnerContainer: "cqJul5CqzuU-", Label: "bfggE5BTP3Y-", Name: "-Y4PrnXqt4U-", BoxArt: "W9n6qGCoZlE-", Stats: "jzBHd10XbDk-" },
    { BasicContextMenuModal: "_8DByIe8Ea8E-", BasicContextMenuContainer: "MTKb4J7AMgY-", contextMenuItem: "O19fZ13-A5w-", contextMenuContents: "OFr-eEHnljA-", Focused: "I9gEZvVo2Eg-" },
    { BoxCarousel: "l7OvWzL4elc-", BoxCarouselContents: "_2GDwall-nk8-", ListElement: "_7-wn8gjolkM-" },
    { CompletedCallout: "yTWFde4NmVw-", Unlocked: "tfw018uk03s-", Dimmed: "i15sc-RqjpY-" },
    { Flex: "PmISXgz3FoQ-", Direction: "Bj8vGJI7AGo-", Gap: "oln6i1TGpO0-", Align: "rC6xro2ZWbk-", Justify: "_2AVS3LuARvU-" },
    { FocusRingRoot: "_-5HDHEcJvzI-", FocusRing: "bXqaBMkoZYQ-" },
    { GameStatsSection: "DX26wbzR1iU-", MiniAchievements: "HKa8vVMXnTk-", AchievementProgressRow: "gTxtccuW20w-", AppButtonsContainer: "gEMzlQsynR0-", Container: "Aq5NYlWgszU-", FavoriteButton: "_5cKft2zKqVk-", InPage: "xs-pwV5Sklo-", MenuActive: "sCtpdj7UagM-", MenuButton: "_9bDYflwE-1c-", DotDotDot: "nGfNdi7nHMw-" },
    { GamepadTabbedPage: "zlF-Nsad4p4-", TabRow: "JeCIcIztz4Q-", TabTitle: "V5JAbE91lds-", Tab: "ClGEWqq4TSI-", Selected: "PCyR5hQQwH4-" },
    { GreyBackground: "dm2610l2nmE-", Visibility: "dinkfHEjtCU-", Visible: "lscFlVVPwOY-", Container: "pkvzFzigwfA-", Image: "K8IaOsBnrKc-" },
    { Grid: "DpD67dmxucQ-", Columns: "_5Hx3QdjAWRs-", Areas: "MeE0fNNPy-8-", Rows: "n7tV1f0-oi8-", Gap: "Ptd-YqbMTf8-" },
    { GroupAchievementRibbon: "ogwnbVkVNpc-", CompletionAward: "DCmcOlBUfIY-", CompletionAwardStack: "lZEi3h4e520-", Stacked: "TktgU7I-jzo-" },
    { HoverPositionOuter: "_4XPgNWVf7Kk-", HoverPosition: "j-9OlMX1FS8-", Ready: "LOM2GWvX6DQ-" },
    { OfflineButton: "rR04UpTVfEE-", InnerContainer: "BiZn5hBULZE-", Body: "Mt-q5bmB8q4-" },
    { RightAchievementSection: "_7mJocCW7zqE-", UnachievedSection: "H8XUB95CsZU-", Achieved: "lYnYQQRYlyI-", Featured: "WDeStG3BNfE-", AchievementCarouselItem: "lmIWrepvPEk-", AchievementHoverContainer: "hQnSW7-N0T8-", AchivementCarouselItemDetails: "tzYgvkkhCME-", BodyStopJiggle: "_0WhePv2va7M-", BasicAppDetailsAchievementsSectionBody: "n7T8cpnvjBE-", Desc: "ZwALGlXkFIw-", Description: "z5xp6jmsVUo-", Detailed: "Eourr3W9m3g-", HighlightDiv: "z6sl2O9fNqw-", Hover: "F2-xTj7wG-g-", Icon: "aRYsvwVJVEc-", CarouselIcon: "ILLA4DXJCjk-", Prioritized: "z-42BSwKNwo-", Label: "mMpcOlH36Rc-", LockedAchievementsLabel: "_37mAWMKV9ks-", Name: "wbX1SNFc-dk-", ProgressBar: "ESnJOFxgfPQ-", ProgressRow: "_53OO-O0YPtI-", ShowDivider: "W-ZPULm0AOI-", TextSection: "_5uKxIzwAE-U-", TopSection: "_1he7YOj3C5k-", TopSectionAchievementIcon: "TpW4a9m8MDM-", Unlocked: "vNJSR5iMfnE-", UnlockedLabel: "XBJQJ9hzHpI-", UnlockedLabelPercent: "UUwtu-7VI8U-", NotAchieved: "mAK1qeTmGYI-", IconRow: "ZwJja6fjHhk-" },
    { SectionHeader: "dAbleiHmMlo-", PadLeft: "OhK0egJc6q0-", LabelText: "JGvla4ojsWc-", Label: "bbjIetXoCMA-" },
    { SeekTarget: "r-tPXWVPjIQ-", SpotlightLeftColumn: "B7iAnfBp1sw-", LeftColumn: "_55I3oyLe33U-", RightColumn: "LcjeGTqjtIs-" },
    { Text: "oDEFTUumdv8-", "TextSize-2": "GeWSoC6e568-", Truncate: "Ic04FuZ-TKg-", TextWeight: "onLSYXBtvEU-", "TextSize-4": "RIS7imY3rYQ-" },
    { Width: "LXuyTO7ejPo-", MinHeight: "pMmT9Mc1hok-", ZIndex: "_6GQVMv8tMXs-", Height: "sa-yPhXDpWI-", FlexShrink: "Yf-BDVYAocE-", Border: "ZHwuNyPjFYY-", BorderColor: "_60WSfkXr2MM-", TextAlign: "uGLQ-lijlWA-", "Radius-lg": "zANRA1HSa28-", Background: "GHgOdVtfrgI-", Overflow: "yMG3LQVyb4c-" },
    { avatarHolder: "smhvevvCFp8-", avatarStatus: "EeWmhKXgAF8-", avatarFrame: "_2KbeoaNSkCU-", avatar: "SZjygYPGg9E-" },
    { playerName: "DiM-YEuAiRQ-", statusAndName: "JT7Tc3-HVD8-" },
    { AddGameButton: "HlivdmRReCw-" },
    { DesktopApps: "_6oIezoaRXTQ-" },
    { SummaryHeading: "F0eRwJLT4Nw-" },
    { CompactHeader: "O9URyEnRjtc-" },
    { AppDetailsContent: "_1Kd8Fj2p4IA-" },
  ];
  const steamUI = {
    // Big Picture has its own window and router (Q12); the desktop library otherwise (Q2, Q3).
    surface: () => {
      const bpm = g_PopupManager.GetExistingPopup("SP BPM_uid0")?.m_popup?.document;
      if (bpm) {
        // The Big Picture window's own history; the focused one is null while another app has focus.
        const history = SteamUIStore.WindowStore?.GamepadUIMainWindowInstance?.m_history ?? SteamUIStore.GetFocusedWindowInstance?.()?.m_history;
        return { doc: bpm, bpm: true, history, route: history?.location?.pathname ?? "" };
      }
      const doc = g_PopupManager.GetExistingPopup("SP Desktop_uid0")?.m_popup?.document;
      return doc ? { doc, bpm: false, history: window.MainWindowBrowserManager?.m_history, route: window.MainWindowBrowserManager?.m_lastLocation?.pathname ?? "" } : null;
    },
    doc: () => steamUI.surface()?.doc ?? null,
    appid: (surface) => Number(/^\/library\/app\/(\d+)/.exec(surface?.route ?? "")?.[1]) || null,
    isShortcut: (appid) => appStore.GetAppOverviewByAppID(appid)?.app_type === SHORTCUT,
    details: (appid) => {
      // Steam may call back before RegisterForAppDetails returns the handle, or never call back at all.
      const pending = detailsInFlight.get(appid);
      if (pending) return pending.promise;
      let handle, timer, resolve, finished = false;
      const promise = new Promise((r) => { resolve = r; });
      const unregister = () => { try { handle?.unregister?.(); } catch (_) {} };
      const done = (data) => {
        if (finished) return;
        finished = true;
        clearTimeout(timer);
        detailsInFlight.delete(appid);
        unregister();
        resolve(data);
      };
      detailsInFlight.set(appid, { promise, done });
      try {
        handle = SteamClient.Apps.RegisterForAppDetails(appid, done);
        if (finished) unregister();
        else timer = setTimeout(() => done(null), 3000);
      } catch (_) { done(null); }  // this shortcut disappeared during a scan
      return promise;
    },
    shortcut: async (appid) => {
      if (activeCommunity.has(appid)) {
        const game = communityGames.get(appid);
        return { appid, name: game.title, exe: game.exe, launchOptions: "" };
      }
      // Not installed: there's nothing to launch, so the app goes by the game's RetroAchievements id.
      const row = library.games.get(appid);
      if (row) return { appid, name: row.title, exe: "not installed", launchOptions: "", gameId: row.gameId, consoleId: row.consoleId };
      const d = await steamUI.details(appid);
      return { appid, name: appStore.GetAppOverviewByAppID(appid)?.display_name ?? "", exe: d?.strShortcutExe ?? "", launchOptions: d?.strShortcutLaunchOptions ?? "" };
    },
    classMap: null,
    // Steam's modules: webpack's, or what the app found in the Vite build before this script ran (SteamModules.swift).
    modules: () => {
      if (!window.webpackChunksteamui) return window.__sra_modules ?? [];
      let req;
      webpackChunksteamui.push([[Math.random()], {}, (r) => { req = r; }]);
      return Object.keys(req.m).map((id) => { try { return req(id); } catch (_) { return null; } }).filter((ex) => ex && typeof ex === "object");
    },
    classList: null,
    classModules: () => steamUI.classList ??= window.webpackChunksteamui
      ? steamUI.modules().filter((ex) => Object.values(ex).filter((v) => typeof v === "string").length > 2) : VITE_CLASSES,
    // Steam's class names are hashed; find them through its class maps by readable key.
    findClass: (doc, key) => {
      if (!steamUI.classMap) {
        const map = {};
        for (const ex of steamUI.classModules()) {
          const entries = Object.entries(ex);
          if (entries.every(([, v]) => typeof v === "string")) {
            for (const [k, v] of entries) (map[k] ??= new Set()).add(v.split(" ")[0]);
          }
        }
        steamUI.classMap = map;
      }
      const hashes = steamUI.classMap[key];
      return hashes ? doc.querySelector([...hashes].map((h) => "." + CSS.escape(h)).join(",")) : null;
    },
    // A whole class-map module, picked by keys only it has, so shared names like "Name" or "Container" resolve to the right component.
    classes: (...keys) => steamUI.classModules().find((m) => keys.every((k) => typeof m[k] === "string")) ?? {},
    // The store behind Steam's own achievements views (the overlay's Achievements window), found by the map only it has (Q16).
    achStore: undefined,
    achievementStore: () => {
      if (steamUI.achStore === undefined) steamUI.achStore = steamUI.findExport((v) => v && typeof v === "object" && "m_mapMyAchievements" in v);
      return steamUI.achStore;
    },
    // Steam's react-query client: every achievements view reads its cache (docs/steam-internals.md Q20).
    queries: undefined,
    queryClient: () => {
      if (steamUI.queries === undefined) steamUI.queries = steamUI.findExport((v) => v && typeof v === "object" && typeof v.getQueryCache === "function" && typeof v.defaultQueryOptions === "function");
      return steamUI.queries;
    },
    // Steam's MobX `observable` (export names change per build; its shape doesn't).
    mobxObservable: undefined,
    observable: () => {
      if (steamUI.mobxObservable === undefined) steamUI.mobxObservable = steamUI.findExport((v) => typeof v === "function" && v.box && v.map && v.array);
      return steamUI.mobxObservable;
    },
    findExport: (test) => {
      for (const ex of steamUI.modules()) {
        const hit = Object.values(ex).find(test);
        if (hit) return hit;
      }
      return null;
    },
    panelHost: (doc, bpm) => steamUI.findClass(doc, bpm ? "AppDetailsContent" : "RightColumn"),
    // A Steam update that renames the class leaves the button's own text, in Steam's language, to find it by.
    addGameButton: (doc) => {
      const known = steamUI.findClass(doc, "AddGameButton");
      if (known) return known;
      const text = window.LocalizationManager?.m_mapTokens?.get("BottomBar_AddGame");
      const label = text && [...doc.querySelectorAll("div, span, button")].find((n) => !n.childElementCount && n.textContent === text);
      return (label?.tagName === "BUTTON" ? label : label?.parentElement) ?? null;
    },
  };

  // ---------------------------------------------------------------- shortcuts (Task 9)
  const listShortcuts = safe(async () => {
    const apps = [...appStore.m_mapApps.values()].filter((a) => a.app_type === SHORTCUT && !library.games.has(a.appid));
    return Promise.all(apps.map((a) => steamUI.shortcut(a.appid)));
  });

  // AddShortcut ignores the name, so every field is set afterwards.
  const addShortcuts = safe(async (items) => {
    const out = [];
    for (const it of items) {
      try {
        // macOS Steam only accepts an existing .app bundle here; the real executable is set right after.
        const exe = it.bundle ?? it.exe.replace(/^"|"$/g, "");
        const appid = await SteamClient.Apps.AddShortcut(it.name, exe.includes(".app/") ? exe.slice(0, exe.indexOf(".app/") + 4) : exe, "", "");
        if (!Number.isInteger(appid) || appid <= 0) throw new Error("Steam couldn't add this game.");
        SteamClient.Apps.SetShortcutName(appid, it.name);
        SteamClient.Apps.SetShortcutExe(appid, it.exe);
        SteamClient.Apps.SetShortcutStartDir(appid, it.startDir);
        SteamClient.Apps.SetShortcutLaunchOptions(appid, it.launchOptions);
        out.push({ name: it.name, appid });
      } catch (e) {
        out.push({ name: it.name, error: e?.message || JSON.stringify(e) });
      }
    }
    return out;
  });

  // ---------------------------------------------------------------- names and artwork
  // Images come from SteamGridDB through the app, or from the user's own files. Automatic ones only with "Download artwork" on,
  // and only where Steam has none: an image somebody chose, or a place they left empty, is never filled over.
  // A malformed entry or a full storage partition must not break the Steam library or its dialogs.
  const readSetting = (key) => { try { return localStorage.getItem(key); } catch (_) { return null; } };
  const saveSetting = (key, value) => {
    try { value == null ? localStorage.removeItem(key) : localStorage.setItem(key, value); }
    catch (_) { log("error", "Steam could not save " + key); }
  };
  const stored = (key) => { try { return JSON.parse(readSetting(key)); } catch (_) { return null; } };
  const storedRows = (key) => { const rows = stored(key); return Array.isArray(rows) ? rows : []; };
  const ART_KINDS = [["grid", "Cover"], ["wide", "Wide cover"], ["hero", "Hero"], ["logo", "Logo"], ["icon", "Icon"]];
  const ART_TYPES = { grid: 0, hero: 1, logo: 2, wide: 3 };  // Steam's asset types; an icon isn't one
  // PS3 games can look like Steam's own: achievements, without the trophies' grades.
  const STEAM_STYLE_KEY = "sra-ps3-steam-style";
  let steamStyle = readSetting(STEAM_STYLE_KEY) === "1";
  const RECOMP_TROPHIES_KEY = "sra-recomp-trophies";
  let recompTrophies = readSetting(RECOMP_TROPHIES_KEY) === "1";
  // RecompLauncher games use the original game's name by default; this switch goes back to the recomps' own names.
  const RECOMP_NAMES_KEY = "sra-recomp-names";
  let recompOwnNames = readSetting(RECOMP_NAMES_KEY) === "1";
  let recompRenameSeq = 0, recompRenaming = null;
  const renameRecompGames = async (ownNames) => {
    const mine = ++recompRenameSeq;
    const shortcuts = await listShortcuts();
    if (!shortcuts.length || mine !== recompRenameSeq) return;
    const byId = new Map(shortcuts.map((s) => [s.appid, s.name]));
    const rows = await call("recompNames", { shortcuts }, 30000);
    if (mine !== recompRenameSeq) return;
    for (const r of rows) {
      const to = ownNames ? r.recompName : r.gameName, now = byId.get(r.appid);
      // Only a name this switch gave, cleanName being the one for when GitHub couldn't be asked, and only if it's still there.
      if (!to || !now || now === to || ![ownNames ? r.gameName : r.recompName, r.cleanName].includes(now)) continue;
      if (appStore.GetAppOverviewByAppID(r.appid)?.display_name === now) SteamClient.Apps.SetShortcutName(r.appid, to);
    }
  };
  const ARTWORK_ON_KEY = "sra-artwork", ARTWORK_EMPTY_KEY = "sra-artwork-empty";
  const artwork = {
    on: readSetting(ARTWORK_ON_KEY) === "1",
    edits: new Map(),    // Add Games row → what the user changed before adding it (see `dressGame`); kept while Steam runs
    matches: new Map(),  // title or SteamGridDB id → promise of { game, images }
    empty: new Set(storedRows(ARTWORK_EMPTY_KEY).filter((key) => typeof key === "string")),  // "appid:kind" the user chose to leave empty
    noIcon: new Set(),   // appids whose icon file is gone or was never set, as of the last "Get missing artwork"
    queue: [], workers: 0,
  };
  // Images made from a PS3 game's own files: SteamGridDB's take their place when the user asks for artwork.
  // By when they were set: Steam's address for an image says when it was saved, so one replaced in Steam itself since is the user's.
  const OWN_ART_KEY = "sra-artwork-own";
  const ownArt = new Map(storedRows(OWN_ART_KEY).filter((r) => Array.isArray(r) && typeof r[0] === "string" && Number.isFinite(r[1])));
  const markOwn = (appid, kind, own) => {
    if (!own && !ownArt.has(`${appid}:${kind}`)) return;
    own ? ownArt.set(`${appid}:${kind}`, Math.round(Date.now() / 1000)) : ownArt.delete(`${appid}:${kind}`);
    saveSetting(OWN_ART_KEY, JSON.stringify([...ownArt]));
  };
  const isOwnArt = (appid, kind, url) => Math.abs(Number(/[?&]v=(\d+)/.exec(url)?.[1]) - ownArt.get(`${appid}:${kind}`)) <= 15;
  const markEmpty = (appid, kind, empty) => {
    empty ? artwork.empty.add(`${appid}:${kind}`) : artwork.empty.delete(`${appid}:${kind}`);
    saveSetting(ARTWORK_EMPTY_KEY, JSON.stringify([...artwork.empty]));
  };
  // Why SteamGridDB didn't deliver, for the user.
  const artError = (e) => {
    const text = String(e?.message ?? e);
    return /noKey|http\(40[13]\)/.test(text) ? "This copy of the app can't download artwork." : /429/.test(text) ? "SteamGridDB is busy. Try again in a minute."
      : "Couldn't reach SteamGridDB.";
  };
  // The images Steam has for a game: kind → address, null for none.
  const artOf = (appid) => {
    const overview = appStore.GetAppOverviewByAppID(appid);
    if (!overview) return null;  // Steam has not published this shortcut yet.
    return { ...Object.fromEntries(Object.entries(ART_TYPES).map(([kind, type]) => [kind, appStore.GetCustomImageURLs(overview, type)?.[0] ?? null])),
      icon: appStore.GetIconURLForApp(overview) ?? null };
  };
  // What SteamGridDB has for a title (or a game picked by hand): { game: { id, name, year } | undefined, images: { kind: { url, thumb } } }.
  // Three at a time, `first` ones ahead of the rest. A failure isn't remembered, so asking again tries again.
  // `ps3`: of games with the same name, the PS3 one.
  const artMatch = (title, gameId, first = false, ps3 = false) => {
    const key = gameId ? `#${gameId}` : ps3 ? `ps3 ${title}` : title;
    const known = artwork.matches.get(key);
    if (known) {
      if (first) { const n = artwork.queue.findIndex((q) => q.key === key); if (n > 0) artwork.queue.unshift(...artwork.queue.splice(n, 1)); }
      return known;
    }
    const answer = new Promise((resolve, reject) => artwork.queue[first ? "unshift" : "push"]({ key, resolve, reject, ask: () => call("artworkMatch", { title, gameId, ps3 }, 60000) }));
    artwork.matches.set(key, answer);
    answer.catch(() => artwork.matches.delete(key));
    if (artwork.workers < 3) { artwork.workers++; (async () => {
      try {
        for (let q; (q = artwork.queue.shift());) await q.ask().then(q.resolve, (e) => {
          q.reject(e);
          // A rate limit, no key or no network: every other game would hit it too.
          if (/noKey|network|http\(/.test(e?.message)) for (const other of artwork.queue.splice(0)) other.reject(e);
        });
      } finally { artwork.workers--; }
    })(); }
    return answer;
  };
  // Pictures from a PS3 game's own files, drawn over at the size they're needed.
  const loadImage = (src) => new Promise((resolve, reject) => { const i = new Image(); i.onload = () => resolve(i); i.onerror = () => reject(new Error("a picture couldn't be read")); i.src = src; });
  const drawing = (width, height) => { const n = Object.assign(document.createElement("canvas"), { width, height }); return [n, n.getContext("2d")]; };
  // Library artwork without SteamGridDB: the game's background picture (or its icon, blurred) with its icon on it, which has the title.
  const ps3Art = async (iconSrc, backgroundSrc) => {
    const icon = await loadImage(iconSrc), back = backgroundSrc && await loadImage(backgroundSrc).catch(() => null);
    const make = (width, height, iconWidth) => {
      const [n, g] = drawing(width, height), from = back || icon, scale = Math.max(width / from.width, height / from.height) * (back ? 1 : 1.2);
      if (!back) g.filter = "blur(24px)";
      g.drawImage(from, (width - from.width * scale) / 2, (height - from.height * scale) / 2, from.width * scale, from.height * scale);
      g.filter = "none";
      if (iconWidth) {
        const shade = g.createLinearGradient(0, 0, 0, height), w = iconWidth, h = w * icon.height / icon.width, x = (width - w) / 2, y = (height - h) / 2;
        for (const [at, alpha] of [[0, 0.35], [0.5, 0.6], [1, 0.35]]) shade.addColorStop(at, `rgba(8, 12, 18, ${alpha})`);
        g.fillStyle = shade;
        g.fillRect(0, 0, width, height);
        g.beginPath();
        g.roundRect(x, y, w, h, 10);
        g.shadowColor = "rgba(0, 0, 0, .7)"; g.shadowBlur = 40; g.shadowOffsetY = 10;
        g.fillStyle = "#0b0f15";
        g.fill();
        g.shadowColor = "transparent";
        g.clip();
        g.imageSmoothingQuality = "high";
        g.drawImage(icon, x, y, w, h);
      }
      return n.toDataURL("image/jpeg", 0.92);
    };
    return { grid: make(600, 900, 520), wide: make(920, 430, 440), ...(back && { hero: make(1920, 620) }) };
  };
  /* RecompLauncher's built-in achievement icons by name ("trophy", "trophy:blue"), drawn for this app: an SVG for each, a star for any other.
     The glyphs are Lucide Static 1.97.0's, with optimized paths.

  ISC License

  Copyright (c) 2026 Lucide Icons and Contributors

  Permission to use, copy, modify, and/or distribute this software for any
  purpose with or without fee is hereby granted, provided that the above
  copyright notice and this permission notice appear in all copies.

  THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
  WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
  MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
  ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
  WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
  ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
  OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.

  ---

  Feather-derived glyphs (MIT)

  Copyright (c) 2013-present Cole Bemis

  Permission is hereby granted, free of charge, to any person obtaining a copy
  of this software and associated documentation files (the "Software"), to deal
  in the Software without restriction, including without limitation the rights
  to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
  copies of the Software, and to permit persons to whom the Software is
  furnished to do so, subject to the following conditions:

  The above copyright notice and this permission notice shall be included in all
  copies or substantial portions of the Software.

  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
  OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
  SOFTWARE.
  */
  const recompIcon = (() => {
    const glyphs = {
      trophy: ["gold", "M10 14.66V17a1 1 0 01-1 1 2 2 0 00-2 2v2M14 14.66V17a1 1 0 001 1 2 2 0 012 2v2M17.92 10h1.58A2.5 2.5 0 0022 7.5V5a1 1 0 00-1-1h-3M4 22h16M6 9a6 6 0 0012 0V3a1 1 0 00-1-1H7a1 1 0 00-1 1zM6.08 10H4.5A2.5 2.5 0 012 7.5V5a1 1 0 011-1h3"],
      star: ["gold", "M11.53 2.3a.53.53 0 01.95 0l2.3 4.67a2.1 2.1 0 001.6 1.16l5.17.76a.53.53 0 01.29.9l-3.74 3.64a2.1 2.1 0 00-.6 1.88l.87 5.14a.53.53 0 01-.77.56L13 18.58a2.1 2.1 0 00-1.98 0L6.4 21.01a.53.53 0 01-.77-.56l.88-5.14a2.1 2.1 0 00-.61-1.88L2.16 9.8a.53.53 0 01.3-.91l5.16-.76a2.1 2.1 0 001.6-1.16z"],
      crown: ["gold", "M11.56 3.27a.5.5 0 01.88 0l2.95 5.6a1 1 0 001.52.3l4.27-3.67a.5.5 0 01.8.52l-2.83 10.25a1 1 0 01-.96.73H5.81a1 1 0 01-.96-.73L2.02 6.02a.5.5 0 01.8-.52l4.27 3.66a1 1 0 001.52-.29zM5 21h14"],
      medal: ["blue", "M7.21 15 2.66 7.14a2 2 0 01.13-2.2L4.4 2.8A2 2 0 016 2h12a2 2 0 011.6.8l1.6 2.14a2 2 0 01.14 2.2L16.79 15M11 12 5.12 2.2M13 12l5.88-9.8M8 7h8M12 12a5 5 0 100 10 5 5 0 100-10M12 18v-2h-.5"],
      award: ["purple", "m15.48 12.89 1.51 8.53a.5.5 0 01-.8.47l-3.59-2.7a1 1 0 00-1.2 0l-3.58 2.7a.5.5 0 01-.81-.47l1.51-8.53M12 2a6 6 0 100 12 6 6 0 100-12"],
      flag: ["red", "M4 22V4a1 1 0 01.4-.8A6 6 0 018 2c3 0 5 2 7.33 2q2 0 3.07-.8A1 1 0 0120 4v10a1 1 0 01-.4.8A6 6 0 0116 16c-3 0-5-2-8-2a6 6 0 00-4 1.53"],
      done: ["green", "M20 6 9 17l-5-5"],
      skull: ["gray", "m12.5 17-.5-1-.5 1zM15 22a1 1 0 001-1v-1a2 2 0 001.56-3.25 8 8 0 10-11.12 0A2 2 0 008 20v1a1 1 0 001 1zM15 11a1 1 0 100 2 1 1 0 100-2M9 11a1 1 0 100 2 1 1 0 100-2"],
      ghost: ["purple", "M15 10v1M7.53 20.47a1.6 1.6 0 012.27 0l1.06 1.06a1.6 1.6 0 002.28 0l1.05-1.06a1.6 1.6 0 012.28 0l1.12 1.12a1.4 1.4 0 002.41-1V10a8 8 0 00-16 0v10.59a1.4 1.4 0 002.41 1zM9 10v1"],
      swords: ["red", "m13 19 6-6M14.5 17.5 3.59 6.59A2 2 0 013 5.17V3h2.17a2 2 0 011.42.59L17.5 14.5M14.83 6.17 17.4 3.6A2 2 0 0118.83 3H21v2.17a2 2 0 01-.59 1.42l-2.58 2.58M16 16l4 4M19 21l2-2M5 14l4 4M5 21l-2-2M7.5 16.5 4 20"],
      sword: ["blue", "m11 19-6-6M5 21l-2-2M8 16l-4 4M9.5 17.5 20.41 6.59A2 2 0 0021 5.17V3h-2.17a2 2 0 00-1.42.59L6.5 14.5"],
      shield: ["blue", "M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 01-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 011-1c2 0 4.5-1.2 6.24-2.72a1.2 1.2 0 011.52 0C14.51 3.81 17 5 19 5a1 1 0 011 1zM12 22V2"],
      heart: ["red", "M2 9.5a5.5 5.5 0 019.6-3.68.56.56 0 00.8 0A5.49 5.49 0 0122 9.5c0 2.29-1.5 4-3 5.5l-5.5 5.31a2 2 0 01-3 .02L5 15c-1.5-1.5-3-3.2-3-5.5"],
      target: ["red", "M12 2a10 10 0 100 20 10 10 0 100-20M12 6a6 6 0 100 12 6 6 0 100-12M12 10a2 2 0 100 4 2 2 0 100-4"],
      crosshair: ["cyan", "M12 2a10 10 0 100 20 10 10 0 100-20M22 12h-4M6 12H2M12 6V2M12 22v-4"],
      bomb: ["orange", "M11 4a9 9 0 100 18 9 9 0 100-18M14.35 4.65 16.3 2.7a2.4 2.4 0 013.4 0l1.6 1.6a2.4 2.4 0 010 3.4l-1.95 1.95M20.5 3.5C25-1 21 10 25.2 8"],
      flame: ["orange", "M12 3q1 4 4 6.5t3 5.5a1 1 0 01-14 0 5 5 0 011-3 1 1 0 005 0c0-2-1.5-3-1.5-5q0-2 2.5-4"],
      bolt: ["gold", "M15.91 4a1.5 1.5 0 00-2.47-1.56l-9 9A1.5 1.5 0 005.5 14h4a.5.5 0 01.47.67L8.1 20a1.5 1.5 0 002.47 1.56l9-9A1.5 1.5 0 0018.5 10h-4a.5.5 0 01-.47-.67z"],
      timer: ["cyan", "M10 2h4M12 14l3-3M12 6a8 8 0 100 16 8 8 0 100-16"],
      hourglass: ["gold", "M5 22h14M5 2h14M17 22v-4.17a2 2 0 00-.59-1.42L12 12l-4.41 4.41A2 2 0 007 17.83V22M7 2v4.17a2 2 0 00.59 1.42L12 12l4.41-4.41A2 2 0 0017 6.17V2"],
      fast: ["orange", "m6 17 5-5-5-5M13 17l5-5-5-5"],
      slow: ["green", "m12 10 2 4v3a1 1 0 001 1h2a1 1 0 001-1v-3a8 8 0 10-16 0v3a1 1 0 001 1h2a1 1 0 001-1v-3l2-4zM4.82 7.9 8 10M15.18 7.9 12 10M16.93 10H20a2 2 0 010 4H2"],
      gem: ["cyan", "M10.5 3 8 9l4 13 4-13-2.5-6M17 3a2 2 0 011.6.8l3 4a2 2 0 01.01 2.38l-7.99 10.99a2 2 0 01-3.24 0l-8-10.99A2 2 0 012.4 7.8l3-4A2 2 0 017 3zM2 9h20"],
      coins: ["gold", "M13.74 17.74a6 6 0 11-7.48-7.48M15 6h1v4M6.13 14.77l.87-.5 2 3.46M16 2a6 6 0 100 12 6 6 0 100-12"],
      key: ["gold", "M2.59 17.41A2 2 0 002 18.83V21a1 1 0 001 1h3a1 1 0 001-1v-1a1 1 0 011-1h1a1 1 0 001-1v-1a1 1 0 011-1h.17a2 2 0 001.42-.59l.81-.81a6.5 6.5 0 10-4-4zM16.5 7a.5.5 0 100 1 .5.5 0 100-1"],
      unlock: ["green", "M5 11h14a2 2 0 012 2v7a2 2 0 01-2 2H5a2 2 0 01-2-2v-7a2 2 0 012-2M7 11V7a5 5 0 019.9-1"],
      secret: ["purple", "M12 2a10 10 0 100 20 10 10 0 100-20M9 9.5a3 2.5 0 016 0c0 2-2 2-3 3.5M12 17h.01"],
      map: ["green", "M14.1 5.55a2 2 0 001.8 0l3.65-1.83a1 1 0 011.45.9v12.76a1 1 0 01-.55.9l-4.56 2.27a2 2 0 01-1.78 0l-4.22-2.1a2 2 0 00-1.78 0l-3.66 1.83a1 1 0 01-1.45-.9V6.62a1 1 0 01.55-.9l4.56-2.27a2 2 0 011.78 0zM15 5.76v15M9 3.24v15"],
      compass: ["blue", "M12 2a10 10 0 100 20 10 10 0 100-20M16.24 7.76l-1.8 5.41a2 2 0 01-1.27 1.27l-5.41 1.8 1.8-5.41a2 2 0 011.27-1.27z"],
      mountain: ["cyan", "m4.56 12.59 3.16 3.1a1 1 0 001.47-.09l1.84-2.24a1 1 0 011.49-.07l1.4 1.44a1 1 0 001.35.07l3.82-3.11M9.9 2.55a1 1 0 00-1.78-.02l-.06.14-6 17A1 1 0 003 21h18a1 1 0 00.94-1.34l-5-14a1 1 0 00-1.72-.3l-1.2 2a1 1 0 01-1.75-.07z"],
      steps: ["orange", "M4 16v-2.38C4 11.5 2.97 10.5 3 8c.03-2.72 1.49-6 4.5-6C9.37 2 10 3.8 10 5.5c0 3.11-2 5.66-2 8.68V16a2 2 0 11-4 0M20 20v-2.38c0-2.12 1.03-3.12 1-5.62-.03-2.72-1.49-6-4.5-6C14.63 6 14 7.8 14 9.5c0 3.11 2 5.66 2 8.68V20a2 2 0 104 0M16 17h4M4 13h4"],
      castle: ["purple", "M10 5V3M14 5V3M15 21v-3a3 3 0 00-6 0v3M18 3v8M18 5H6M22 11H2M22 9v10a2 2 0 01-2 2H4a2 2 0 01-2-2V9M6 3v8"],
      anchor: ["blue", "M12 6v16M19 13l2-1a9 9 0 01-18 0l2 1M9 11h6M12 2a2 2 0 100 4 2 2 0 100-4"],
      rocket: ["orange", "M12 15v5s3.03-.55 4-2c1.08-1.62 0-5 0-5M4.5 16.5c-1.5 1.26-2 5-2 5s3.74-.5 5-2c.71-.84.7-2.13-.09-2.91a2.2 2.2 0 00-2.91-.09M9 12a22 22 0 012-3.95A12.9 12.9 0 0122 2c0 2.72-.78 7.5-6 11a22 22 0 01-4 2zM9 12H4s.55-3.03 2-4c1.62-1.08 5 .05 5 .05"],
      car: ["red", "m21 8-2 2-1.5-3.7A2 2 0 0015.65 5H8.4a2 2 0 00-1.9 1.26L5 10 3 8M7 14h.01M17 14h.01M5 10h14a2 2 0 012 2v4a2 2 0 01-2 2H5a2 2 0 01-2-2v-4a2 2 0 012-2M5 18v2M19 18v2"],
      controller: ["blue", "M6 11h4M8 9v4M15 12h.01M18 10h.01M17.32 5H6.68A4 4 0 002.7 8.59l-.02.15C2.6 9.42 2 14.46 2 16a3 3 0 003 3c1 0 1.5-.5 2-1l1.41-1.41A2 2 0 019.83 16h4.34a2 2 0 011.42.59L17 18c.5.5 1 1 2 1a3 3 0 003-3c0-1.54-.6-6.58-.68-7.26l-.02-.15A4 4 0 0017.32 5"],
      puzzle: ["green", "M15.39 4.39a1 1 0 001.68-.47 2.5 2.5 0 113.01 3.01 1 1 0 00-.47 1.68l1.68 1.68a2.4 2.4 0 010 3.42l-1.68 1.68a1 1 0 01-1.68-.47 2.5 2.5 0 10-3.01 3.01 1 1 0 01.47 1.68l-1.68 1.68a2.4 2.4 0 01-3.42 0l-1.68-1.68a1 1 0 00-1.68.47 2.5 2.5 0 11-3.01-3.01 1 1 0 00.47-1.68L2.71 13.7a2.4 2.4 0 010-3.42l1.68-1.68a1 1 0 011.68.47 2.5 2.5 0 103.01-3.01 1 1 0 01-.47-1.68l1.68-1.68a2.4 2.4 0 013.42 0z"],
      book: ["orange", "M12 5v16M20 19a2 2 0 002-2V5a2 2 0 00-2-2h-4a5 5 0 00-4 2 5 5 0 00-4-2H4a2 2 0 00-2 2v12a2 2 0 002 2h4a5 5 0 014 2 5 5 0 014-2z"],
      music: ["pink", "M21 16V3a1 1 0 00-1.28-.96l-10 2.92a1 1 0 00-.72.96V19M18 13a3 3 0 100 6 3 3 0 100-6M6 16a3 3 0 100 6 3 3 0 100-6"],
      fish: ["cyan", "M6.5 12c.94-3.46 4.94-6 8.5-6s6.06 2.54 7 6c-.94 3.47-3.44 6-7 6s-7.56-2.53-8.5-6M18 12v.5M16 17.93a9.8 9.8 0 010-11.86M7 10.67C7 8 5.58 5.97 2.73 5.5c-1 1.5-1 5 .23 6.5-1.24 1.5-1.24 5-.23 6.5C5.58 18.03 7 16 7 13.33"],
      leaf: ["green", "M11 20a10 10 0 0010-10 26 26 0 00-1.04-7.28 1 1 0 00-1.75-.33C15.83 5.5 13 5.5 9.8 6.1A7 7 0 0011 20M2 21a5 5 0 012.91-4.54C7.61 15.2 8.35 15.24 11 13"],
      bug: ["red", "M12 20v-9M14 7a4 4 0 014 4v3a6 6 0 01-12 0v-3a4 4 0 014-4zM14.12 3.88 16 2M21 21a4 4 0 00-3.81-4M21 5a4 4 0 01-3.55 3.97M22 13h-4M3 21a4 4 0 013.81-4M3 5a4 4 0 003.55 3.97M6 13H2M8 2l1.88 1.88M9 7.13V6a3 3 0 116 0v1.13"],
      sparkles: ["gold", "M11.02 2.81a1 1 0 011.96 0l1.05 5.56a2 2 0 001.6 1.6l5.56 1.05a1 1 0 010 1.96l-5.56 1.05a2 2 0 00-1.6 1.6l-1.05 5.56a1 1 0 01-1.96 0l-1.05-5.56a2 2 0 00-1.6-1.6l-5.56-1.05a1 1 0 010-1.96l5.56-1.05a2 2 0 001.6-1.6zM20 2v4M22 4h-4M4 18a2 2 0 100 4 2 2 0 100-4"],
      magic: ["purple", "m21.64 3.64-1.28-1.28a1.2 1.2 0 00-1.72 0L2.36 18.64a1.2 1.2 0 000 1.72l1.28 1.28a1.2 1.2 0 001.72 0L21.64 5.36a1.2 1.2 0 000-1.72M14 7l3 3M5 6v4M19 14v4M10 2v2M7 8H3M21 16h-4M11 3H9"],
      gift: ["pink", "M12 7v14M20 11v8a2 2 0 01-2 2H6a2 2 0 01-2-2v-8M7.5 7a1 1 0 010-5A4.8 8 0 0112 7a4.8 8 0 014.5-5 1 1 0 010 5M4 7h16a1 1 0 011 1v2a1 1 0 01-1 1H4a1 1 0 01-1-1V8a1 1 0 011-1"],
      dice: ["red", "M5 3h14a2 2 0 012 2v14a2 2 0 01-2 2H5a2 2 0 01-2-2V5a2 2 0 012-2M16 8h.01M8 8h.01M8 16h.01M16 16h.01M12 12h.01"],
      together: ["cyan", "M14 21a6 6 0 00-12 0M22 17a6 6 0 00-6-6 4 4 0 10-3.2-6.4M8 7a4 4 0 100 8 4 4 0 100-8"],
      build: ["orange", "m15 12-9.37 9.37a1 1 0 01-3-3L12 9M18 15l4-4M21.5 11.5l-1.91-1.91A2 2 0 0119 8.17v-.34a2 2 0 00-.59-1.42l-1.65-1.65A6 6 0 0012.52 3H9l1.24 1.24A6 6 0 0112 8.48V10l2 2h1.17a2 2 0 011.42.59l1.91 1.91"],
      sun: ["gold", "M12 8a4 4 0 100 8 4 4 0 100-8M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41"],
      moon: ["purple", "M20.99 12.49A9 9 0 1111.5 3c.4-.02.62.46.4.8a6 6 0 008.27 8.28c.35-.22.83 0 .8.4"],
      endless: ["blue", "M6 16c5 0 7-8 12-8a4 4 0 010 8c-5 0-7-8-12-8a4 4 0 100 8"]
    };
    // Enamel at the rim and in shadow, then the light, face and edge of the raised metal.
    const palette = {
      gold:   ["82603b","271f26","fff4ba","ffd375","e89c39"],
      orange: ["a44a2c","391e26","fff1c6","ffae55","ef6028"],
      red:    ["9a3444","311625","ffebe0","ff8780","e6394b"],
      pink:   ["923361","32182f","ffeaf6","ff9fce","ed5398"],
      purple: ["634395","241936","f5eaff","cda9ff","965fee"],
      blue:   ["295f9d","121e39","e4f6ff","86c9ff","3586ee"],
      cyan:   ["207787","102638","e4ffff","79e9ef","1ca9c4"],
      green:  ["287459","102c2d","ecffde","91eab2","37bd80"],
      gray:   ["536575","19232f","ffffff","cad9e5","8498b1"]
    };
    let serial = 0;
    return function recompIcon(icon) {
      const [key, tint] = typeof icon === "string" ? icon.trim().toLowerCase().split(":") : [];
      const name = Object.hasOwn(glyphs, key) ? key : "star";
      const [base, path] = glyphs[name];
      const color = key === name && Object.hasOwn(palette, tint) ? tint : base;
      const star = name === "star";
      const [rim, shade, light, face, edge] = palette[color];
      const [top, low] = star && color === "gold" ? ["536679","182433"] : [rim, shade];
      const id = "sraRecomp" + ++serial + "-";
      const gradient = (suffix, ...stops) => '<linearGradient id="' + id + suffix + '" x2="0" y2="1">' +
        stops.map((c,i) => '<stop offset="' + i/(stops.length-1) + '" stop-color="#' + c + '"/>').join("") + '</linearGradient>';
      // Fit the diagonal silhouettes inside the lip and keep narrow counters open at 32 px.
      const scale = ({ star:1.83, trophy:1.6, done:1.95, fast:2.15, magic:1.55, rocket:1.55, swords:1.6,
        bomb:1.58, music:1.55, mountain:1.57, castle:1.62, sparkles:1.58, bug:1.62, flame:1.86,
        fish:1.8, endless:1.84, slow:1.85, controller:1.82, sword:1.62, key:1.63 })[name] || 1.72;
      const weight = ({ star:.8, done:3.6, fast:3.1, flame:1.3, heart:1.35, moon:1.5, bolt:.7,
        fish:1.78, slow:1.72, medal:1.75, swords:1.8, magic:1.85, gem:1.8, coins:1.75,
        controller:1.85, target:1.8, rocket:1.8, endless:2.5, dice:2.2 })[name] || 2;
      const solid = star || ["heart","bolt","flame","moon"].includes(name);
      const inlay = {
        trophy: '<path fill="url(#'+id+'c)" d="M6 2h12v7a6 6 0 0 1-12 0z"/><path fill="#fff" opacity=".45" d="M7.5 3.5H10V14q-2.5-1-2.5-5z"/><path fill="#'+low+'" opacity=".18" d="M15 3.5h2V9q0 3.5-2 4.5zM6 3h12v.75H6z"/>',
        bomb: '<circle cx="11" cy="13" r="9" fill="url(#'+id+'c)"/><path d="M5 12q1-4 5-5" stroke="white" opacity=".65" stroke-width="1.8" fill="none"/>',
        shield: '<path fill="#'+face+'" opacity=".52" d="M12 2Q8 5 4 5v8q0 6 8 9z"/>',
        gem: '<path fill="#'+face+'" opacity=".44" d="M8 9h8l-4 13zM8 9H2l5-6h3zM16 9h6l-5-6h-3z"/>',
        crown: '<path fill="#'+face+'" opacity=".38" d="M2 5l7 5 3-7 3 7 7-5-3 12H5z"/>',
      }[name] || "";
      const use = (y, paint, w, opacity=1) => `<use href="#${id}g" y="${y}" fill="${solid ? paint : 'none'}" stroke="${paint}" stroke-width="${w}" opacity="${opacity}"/>`;
      return `<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64">
  <defs>
  ${gradient("a",top,low)}
  ${gradient("b",low,low,top)}
  ${gradient("c",light,face,edge)}
  ${gradient("d","ffffff",light,face)}
  <path id="${id}g" d="${path}"/>
  ${star ? `<clipPath id="${id}s"><use href="#${id}g"/></clipPath>` : ""}
  </defs>
  <path fill="url(#${id}a)" d="M0 0h64v64H0z"/>
  <path fill="#fff" opacity=".18" d="M0 0h64v1H1v62H0z"/>
  <path fill="#030910" opacity=".58" d="M0 64v-1h63V1h1v63z"/>
  <circle cx="32" cy="32.8" r="28.3" fill="#fff" opacity=".17"/>
  <circle cx="32" cy="32" r="28.3" fill="url(#${id}b)" stroke="#070d19" stroke-opacity=".6" stroke-width="1.3"/>
  <circle cx="32" cy="32" r="25.7" fill="none" stroke="#${face}" stroke-opacity=".40"/>
  <g transform="translate(32 31.5) scale(${scale}) translate(-12 -12)${name === "bomb" ? " translate(11 15) rotate(-25) translate(-11 -13)" : ""}" stroke-linecap="round" stroke-linejoin="round">
  ${use(1,"#040917",weight+.59,.70)}
  ${use(.57,"#"+edge,weight,.5)}
  ${use(-.25,"url(#"+id+"d)",weight+.08)}
  ${use(0,"url(#"+id+"c)",weight)}
  ${star ? `<g clip-path="url(#${id}s)"><path fill="#fff" opacity=".33" d="M12 12.5V0L8.6 8zM12 12.5 0 8.4 6.6 14zM12 12.5 4.7 22.5 12 18zM12 12.5 17.4 14 24 8.4z"/><path opacity=".17" fill="#462011" d="M12 12.5V0l3.4 8zM12 12.5l7.3 10-1.9-8.5zM12 12.5 6.6 14 4.7 22.5z"/></g>` : ""}
  ${inlay}
  </g></svg>`;
    };
  })();
  const iconPair = async (src, both = true) => {
    const picture = await loadImage(src), [n, g] = drawing(128, 128);
    g.imageSmoothingQuality = "high";
    g.drawImage(picture, 0, 0, 128, 128);
    const colour = n.toDataURL("image/webp", 0.9);
    if (!both) return { colour, locked: colour };
    g.clearRect(0, 0, 128, 128);
    g.globalAlpha = 0.4;
    g.filter = "grayscale(1)";
    g.drawImage(picture, 0, 0, 128, 128);
    return { colour, locked: n.toDataURL("image/webp", 0.9) };
  };
  const communityIcons = new Map();  // Cached icon pairs for community Steam-library integrations.
  const recompIcons = new Map();  // icon name → { colour, locked }
  // The drawings themselves: making pictures of a set's 60 froze Steam for half a second when its page first opened.
  const loadRecompIcon = (icon) => {
    const key = icon || "";
    if (!recompIcons.has(key)) {
      const svg = recompIcon(key), src = (text) => "data:image/svg+xml," + encodeURIComponent(text);
      recompIcons.set(key, { colour: src(svg), locked: src(svg.replace(/^(<svg[^>]*>)([^]*)<\/svg>$/,
        '$1<filter id="grey" color-interpolation-filters="sRGB"><feColorMatrix type="saturate" values="0"/></filter><g filter="url(#grey)" opacity=".4">$2</g></svg>')) });
    }
    return recompIcons.get(key);
  };
  // The app's own words for trophies, never a game's.
  const asAchievements = (text) => text?.replace(/([Tt])roph(y|ies)/g, (_, t, end) => (t === "T" ? "A" : "a") + (end === "y" ? "chievement" : "chievements"));
  const steamWords = (p) => {
    const rows = p.achievements, done = earnedIn(p);
    p.message = asAchievements(p.message);
    p.notice = asAchievements(p.notice);
    if (p.summary) p.summary.text = `${done}/${rows.length} achievements (${percent(done, rows.length)}%)`;
    for (const r of rows) r.rarityText = asAchievements(r.rarityText);
  };
  // RPCS3 keeps a trophy's picture at 240 pixels in megabytes per game, more than Steam should hold on to. It has only the one, in colour: a
  // locked trophy's is drawn grey and faint, as Steam's and RA's own locked icons are. One without a picture gets a neutral cup.
  // Recomp rows arrive with an icon name instead of a picture and get the same colour/locked pair, cached by icon.
  const dressIcons = async (p) => {
    if (steamStyle && isPS3(p)) steamWords(p);
    if (isPS3(p)) await Promise.all(p.achievements.map(async (r) => {
      try {
        if (!r.badgeURL) throw null;
        const { colour, locked } = await iconPair(r.badgeURL, !r.unlocked);
        r.colour = colour;
        r.badgeURL = r.unlocked ? colour : locked;
      } catch (_) { r.colour = ""; r.badgeURL = cup; }
      finally { maskHidden(r); }
    }));
    else if ((isRecomp(p) || isCommunity(p)) && p.achievements?.length) await Promise.all(setsOf(p).map(async (sp) => {
      const real = await Promise.all(sp.achievements.map(async (r) => {
        if (isRecomp(p) && !recompTrophies) delete r.grade;
        let pair;
        if (r.badgeURL) {
          try {
            if (isCommunity(p)) {
              if (!communityIcons.has(r.localID)) communityIcons.set(r.localID, iconPair(r.badgeURL));
              pair = await communityIcons.get(r.localID);
            } else pair = await iconPair(r.badgeURL);
          } catch (_) { if (isCommunity(p)) communityIcons.delete(r.localID); }
        }
        const { colour, locked } = pair ?? loadRecompIcon(r.icon);
        r.colour = colour;
        r.lockedURL = locked;
        r.badgeURL = r.unlocked ? colour : locked;
        return pair?.colour ?? null;
      }));
      const found = real.filter(Boolean).length;
      if (found) p.pictured = (p.pictured ?? 0) + found;  // `same` compares without the pictures themselves
      if (sp !== p) sp.game.iconURL = real.find(Boolean) ?? loadRecompIcon().colour;
    }));
    return p;
  };
  // A hidden trophy's details stay in `secret`, for Steam's own page, which shows them on request. Everything else gets Steam's words for one.
  const maskHidden = (r) => {
    if (!r.hidden) return;
    r.secret = { ...r, hidden: false };
    const words = steamStyle ? asAchievements : (text) => text;
    Object.assign(r, { title: words("Hidden trophy"), description: words("Details for this trophy will be revealed once you've unlocked it"), grade: null, group: null, colour: "", badgeURL: cup });
  };
  const askPanel = async (method, shortcut, options) => dressIcons(await call(method, { shortcut, ...options }, 180000));

  // Steam's own logos are at most 1280 × 720. SteamGridDB has some with 30 times the pixels, and Steam freezes for a moment
  // on every visit to the game's page while it unpacks one. Gives such a logo at Steam's size, as base64 PNG data. Null leaves
  // it as it is: up to twice Steam's size doesn't slow anything down, and shrinking an animated one would stop it.
  const smallerLogo = async (src) => {
    const picture = await loadImage(src).catch(() => null);
    const scale = picture ? Math.min(1280 / picture.width, 720 / picture.height) : 1;
    if (!(scale < 0.5)) return null;
    try {
      const file = await (await fetch(src)).blob(), decoder = new ImageDecoder({ data: await file.arrayBuffer(), type: file.type });
      await decoder.tracks.ready;
      const { animated } = decoder.tracks.selectedTrack;
      decoder.close();
      if (animated) return null;
    } catch (_) { return null; }  // not the kind of file its name says: animated logos are often saved as .png
    const width = Math.round(picture.width * scale), height = Math.round(picture.height * scale), [n, g] = drawing(width, height);
    g.imageSmoothingQuality = "high";
    g.drawImage(picture, 0, 0, width, height);
    return n.toDataURL("image/png").split(",")[1];
  };
  // The ones saved before this, or by Steam itself or another program. One at a time, in the background.
  const fitSavedLogos = safe(async () => {
    const logoOf = (appid) => { const app = appStore.GetAppOverviewByAppID(appid); return app && appStore.GetCustomImageURLs(app, ART_TYPES.logo)?.[0]; };
    let fitted = 0;
    for (const appid of [...appStore.m_mapApps.keys()]) {
      if (!steamUI.isShortcut(appid) || library.games.has(appid)) continue;
      const url = logoOf(appid), data = url && await smallerLogo(url);
      if (disposed) return;
      if (!data || library.games.has(appid) || logoOf(appid) !== url) continue;
      await SteamClient.Apps.SetCustomArtworkForApp(appid, data, "png", ART_TYPES.logo);
      fitted++;
    }
    if (fitted) log("info", `${fitted} oversized ${fitted === 1 ? "logo" : "logos"} shrunk`);
  });
  // Steam's overview objects aren't observable for artwork or icon fields: replacing the entry in `m_mapApps` is what makes the library redraw.
  const updateOverview = (appid, changes) => {
    const ov = appStore.GetAppOverviewByAppID(appid);
    if (!ov) return null;
    const next = ov.constructor ? new ov.constructor() : Object.create(null);
    for (const k of Object.keys(ov)) next[k] = ov[k];
    Object.assign(next, changes);
    if (originalTimes.has(ov)) originalTimes.set(next, originalTimes.get(ov));
    appStore.m_mapApps.set(appid, next);
    if (typeof collectionStore !== "undefined") collectionStore?.OnAppOverviewChange?.([next], []);
    return next;
  };
  const applyArt = async (appid, art) => {
    const applied = await Promise.all(art.images.map(async (i) => {
      const small = i.assetType === ART_TYPES.logo && await smallerLogo(`data:image/${i.ext === "jpg" ? "jpeg" : i.ext};base64,${i.data}`);
      const ext = small ? "png" : i.ext;
      await SteamClient.Apps.SetCustomArtworkForApp(appid, small || i.data, ext, i.assetType);
      return { assetType: i.assetType, ext };
    }));
    if (!art.iconPath && art.icon) throw new Error("Couldn't save the icon.");
    const changes = {};
    if (applied.length) {
      const ov = appStore.GetAppOverviewByAppID(appid);
      let found = ov?.custom_images_found ?? 0;
      for (const { assetType, ext } of applied) {
        found &= ~((1 << assetType) | (1 << (assetType + 4)));
        found |= 1 << (assetType + (ext === "png" ? 4 : 0));
      }
      changes.custom_images_found = found;
      changes.rt_custom_image_mtime = Math.max(Math.floor(Date.now() / 1000), (ov?.rt_custom_image_mtime || 0) + 1);
    }
    if (art.iconPath) {
      SteamClient.Apps.SetShortcutIcon(appid, art.iconPath);
      artwork.noIcon.delete(appid);
      // Steam reads the file only when it starts: until then, show it from here.
      if (art.icon) { changes.icon_data = art.icon; changes.icon_data_format = "png"; }
    }
    if (Object.keys(changes).length) updateOverview(appid, changes);
  };
  // One image of a game in Steam. `pick`: { url } from SteamGridDB, { data, ext } from a file, or null for none.
  const setArt = async (appid, kind, pick) => {
    if (pick?.url) await applyArt(appid, await call("applyArtwork", { appid, kind, url: pick.url }, 60000));
    else if (pick && kind === "icon") await applyArt(appid, { images: [], ...await call("saveArtworkIcon", { appid, data: pick.data }, 60000), icon: pick.data });
    else if (pick) await applyArt(appid, { images: [{ ...pick, assetType: ART_TYPES[kind] }] });
    else if (kind === "icon") {
      SteamClient.Apps.SetShortcutIcon(appid, "");
      // Empty string, not undefined: Steam's GetIconURLForApp calls RequestIconDataForApp on undefined and brings the old icon back.
      updateOverview(appid, { icon_data: "", icon_data_format: "" });
    } else {
      const assetType = ART_TYPES[kind];
      await SteamClient.Apps.ClearCustomArtworkForApp(appid, assetType);
      const ov = appStore.GetAppOverviewByAppID(appid);
      if (ov) {
        const found = (ov.custom_images_found ?? 0) & ~((1 << assetType) | (1 << (assetType + 4)));
        const mtime = found ? Math.max(Math.floor(Date.now() / 1000), (ov.rt_custom_image_mtime || 0) + 1) : 0;
        updateOverview(appid, { custom_images_found: found, rt_custom_image_mtime: mtime });
      }
    }
    markEmpty(appid, kind, !pick);
    markOwn(appid, kind, !!pick?.own);
  };
  // The best image of each of `kinds`, for a game picked by hand or else found by title. Returns the kinds there was nothing for.
  const autoArt = async (appid, title, gameId, kinds, onlyMissing = false, ps3 = false) => {
    if (!kinds.length) return [];
    const watchIcon = onlyMissing && kinds.includes("icon");
    const previousIcon = watchIcon && artOf(appid)?.icon;
    const art = await call("autoArtwork", { appid, title, gameId, kinds, ps3, deferIcon: watchIcon }, 120000);
    // While a bulk download was in flight the user could have picked an image, even in Steam itself.
    if (onlyMissing) {
      const stillMissing = missingArt(appid);
      kinds = kinds.filter((kind) => stillMissing.includes(kind) && (kind !== "icon" || previousIcon === artOf(appid)?.icon));
      art.images = art.images.filter((i) => kinds.some((kind) => ART_TYPES[kind] === i.assetType));
      if (!kinds.includes("icon")) {
        delete art.icon;
        delete art.iconPath;
      } else if (art.icon && !art.iconPath) {
        const saved = await call("saveArtworkIcon", { appid, data: art.icon }, 60000);
        art.iconPath = saved.iconPath;
      }
    }
    await applyArt(appid, art);
    const missing = kinds.filter((kind) => kind === "icon" ? !art.iconPath : !art.images.some((i) => i.assetType === ART_TYPES[kind]));
    for (const kind of kinds) if (!missing.includes(kind)) markOwn(appid, kind, false);
    return missing;
  };
  // The places Steam has nothing for and the user didn't leave empty. Steam can still show an icon whose file is gone, or the emulator's: the app looks (`noIcon`).
  const missingArt = (appid) => {
    const has = artOf(appid);
    return ART_KINDS.map(([kind]) => kind).filter((kind) => has && !artwork.empty.has(`${appid}:${kind}`)
      && (kind === "icon" ? artwork.noIcon.has(appid) : !has[kind] || isOwnArt(appid, kind, has[kind])));
  };
  // Gives a game just added its sort name and images. `edit`, all optional: { name, sortName, game: { id, name, year }, art: { kind: pick or null } }.
  // Returns { missing: kinds without an image, error: why, if something failed }.
  const dressGame = async (appid, title, edit = {}) => {
    if (edit.sortName) SteamClient.Apps.SetShortcutSortAs(appid, edit.sortName);
    const picks = Object.entries(edit.art ?? {}), out = { missing: [], error: null };
    const failed = (e) => { out.error ??= artError(e); log("error", `artwork for ${title}: ${e?.message ?? e}`); };
    for (const [kind, pick] of picks) await setArt(appid, kind, pick).catch((e) => { out.missing.push(kind); failed(e); });
    if (artwork.on) {
      const rest = ART_KINDS.map(([kind]) => kind).filter((kind) => !picks.some(([k]) => k === kind));
      try { out.missing.push(...await autoArt(appid, edit.name || edit.artTitle || title, edit.game?.id, rest, false, edit.ps3)); } catch (e) { out.missing.push(...rest); failed(e); }
    }
    return out;
  };
  const setArtwork = (on) => {
    artwork.on = on;
    saveSetting(ARTWORK_ON_KEY, on ? "1" : "0");
    // The games that aren't installed go between SteamGridDB's images and RetroAchievements' box art.
    if (library.games.size) appStore.m_mapApps.merge(new Map([...library.games].map(([id, row]) => [id, libraryOverview(id, row)])));
  };

  // ---------------------------------------------------------------- drawing helpers
  // A PS3 trophy's grade, as PlayStation shows it. Drawn for this project; Settings can swap in the PS3's own (loadTrophyIcons).
  const TROPHIES = Object.fromEntries(Object.entries({
    Bronze: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><defs><linearGradient id="br"><stop stop-color="#884324"/><stop offset=".08" stop-color="#e68a55"/><stop offset=".25" stop-color="#ffc599"/><stop offset=".46" stop-color="#d7713b"/><stop offset=".74" stop-color="#9a3c1d"/><stop offset=".94" stop-color="#e9874a"/><stop offset="1" stop-color="#873417"/></linearGradient></defs><g fill="url(#br)"><path fill-rule="evenodd" d="M8 3H2Q0 3 0 5q0 10 12 13h8Q32 15 32 5q0-2-2-2h-6ZM7 6l3 8Q3 11 3 6Zm18 0h4q0 5-7 8Z"/><path fill="#592211" opacity=".42" d="M5 3h22l-.5 3h-21Z"/><path fill="#fff" opacity=".3" d="M0 5q0-2 2-2h3v.7H2Q.5 3.7 0 5ZM32 5q0-2-2-2h-3v.7h3q1.5 0 2 1.3Z"/><path d="M14 18c0 6-1 7-5 8v2h14v-2c-4-1-5-2-5-8Z"/><rect x="7" y="28" width="18" height="4" rx="1"/><path d="M6 1h20c-1 9-1 19-10 19S7 10 6 1Z"/><path fill="#592211" opacity=".32" d="M6 1C7 10 8 18 16 18S25 10 26 1c-1 9-1 19-10 19S7 10 6 1Z"/><path fill="#fff" opacity=".28" d="M9 4h2q0 9 2 12-3-2-4-12Z"/><rect x="5" width="22" height="3" rx="1"/></g><path fill="#592211" opacity=".55" d="M6.2 3h19.6l-.1 1H6.3ZM14 19.7q2 .6 4 0v1.5h-4ZM9 27h14v1H9ZM7 31h18q0 1-1 1H8q-1 0-1-1Z"/><path fill="#ffcd9e" d="M6 0h20q1 0 1 1H5q0-1 1-1ZM9 26h14v.7H9ZM8 28h16q.8 0 1 .8H7q.2-.8 1-.8Z"/></svg>',
    Silver: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><defs><linearGradient id="sv"><stop stop-color="#737e90"/><stop offset=".08" stop-color="#bdccda"/><stop offset=".25" stop-color="#ffffff"/><stop offset=".46" stop-color="#c5d2df"/><stop offset=".74" stop-color="#8594a9"/><stop offset=".94" stop-color="#dbe4ec"/><stop offset="1" stop-color="#68778b"/></linearGradient></defs><g fill="url(#sv)"><path fill-rule="evenodd" d="M8 3H2Q0 3 0 5q0 10 12 13h8Q32 15 32 5q0-2-2-2h-6ZM7 6l3 8Q3 11 3 6Zm18 0h4q0 5-7 8Z"/><path fill="#3d485a" opacity=".42" d="M5 3h22l-.5 3h-21Z"/><path fill="#fff" opacity=".3" d="M0 5q0-2 2-2h3v.7H2Q.5 3.7 0 5ZM32 5q0-2-2-2h-3v.7h3q1.5 0 2 1.3Z"/><path d="M14 18c0 6-1 7-5 8v2h14v-2c-4-1-5-2-5-8Z"/><rect x="7" y="28" width="18" height="4" rx="1"/><path d="M6 1h20c-1 9-1 19-10 19S7 10 6 1Z"/><path fill="#3d485a" opacity=".32" d="M6 1C7 10 8 18 16 18S25 10 26 1c-1 9-1 19-10 19S7 10 6 1Z"/><path fill="#fff" opacity=".28" d="M9 4h2q0 9 2 12-3-2-4-12Z"/><rect x="5" width="22" height="3" rx="1"/></g><path fill="#3d485a" opacity=".55" d="M6.2 3h19.6l-.1 1H6.3ZM14 19.7q2 .6 4 0v1.5h-4ZM9 27h14v1H9ZM7 31h18q0 1-1 1H8q-1 0-1-1Z"/><path fill="#f8fcff" d="M6 0h20q1 0 1 1H5q0-1 1-1ZM9 26h14v.7H9ZM8 28h16q.8 0 1 .8H7q.2-.8 1-.8Z"/></svg>',
    Gold: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><defs><linearGradient id="gd"><stop stop-color="#c7750b"/><stop offset=".08" stop-color="#ffcd40"/><stop offset=".25" stop-color="#fffaba"/><stop offset=".46" stop-color="#ffe266"/><stop offset=".74" stop-color="#e89a08"/><stop offset=".94" stop-color="#ffe674"/><stop offset="1" stop-color="#b95c06"/></linearGradient></defs><g fill="url(#gd)"><path fill-rule="evenodd" d="M8 3H2Q0 3 0 5q0 10 12 13h8Q32 15 32 5q0-2-2-2h-6ZM7 6l3 8Q3 11 3 6Zm18 0h4q0 5-7 8Z"/><path fill="#994c00" opacity=".42" d="M5 3h22l-.5 3h-21Z"/><path fill="#fff" opacity=".3" d="M0 5q0-2 2-2h3v.7H2Q.5 3.7 0 5ZM32 5q0-2-2-2h-3v.7h3q1.5 0 2 1.3Z"/><path d="M14 18c0 6-1 7-5 8v2h14v-2c-4-1-5-2-5-8Z"/><rect x="7" y="28" width="18" height="4" rx="1"/><path d="M6 1h20c-1 9-1 19-10 19S7 10 6 1Z"/><path fill="#994c00" opacity=".32" d="M6 1C7 10 8 18 16 18S25 10 26 1c-1 9-1 19-10 19S7 10 6 1Z"/><path fill="#fff" opacity=".28" d="M9 4h2q0 9 2 12-3-2-4-12Z"/><rect x="5" width="22" height="3" rx="1"/></g><path fill="#994c00" opacity=".55" d="M6.2 3h19.6l-.1 1H6.3ZM14 19.7q2 .6 4 0v1.5h-4ZM9 27h14v1H9ZM7 31h18q0 1-1 1H8q-1 0-1-1Z"/><path fill="#fff7ab" d="M6 0h20q1 0 1 1H5q0-1 1-1ZM9 26h14v.7H9ZM8 28h16q.8 0 1 .8H7q.2-.8 1-.8Z"/></svg>',
    Platinum: '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><defs><linearGradient id="pt"><stop stop-color="#6e9acb"/><stop offset=".1" stop-color="#d3faff"/><stop offset=".27" stop-color="#fff"/><stop offset=".46" stop-color="#a9d9ff"/><stop offset=".72" stop-color="#538bcc"/><stop offset=".92" stop-color="#c6faff"/><stop offset="1" stop-color="#fff"/></linearGradient><radialGradient id="ice" cx=".35" cy=".22" r=".8"><stop stop-color="#caffff"/><stop offset=".3" stop-color="#39c2ff"/><stop offset=".72" stop-color="#1253db"/><stop offset="1" stop-color="#112777"/></radialGradient></defs><g fill="url(#pt)"><path d="M14 21Q0 18 0 4q3 3 10 3v2H3q2 5 11 7Zm4 0Q32 18 32 4q-3 3-10 3v2h7q-2 5-11 7Z"/><path d="M14 18q0 7-5 7l-1 3h16l-1-3q-5 0-5-7Z"/><path d="M8 28h16l2 3v1H6v-1Z"/><path d="M8 9h16q0 11-8 13Q8 20 8 9Z"/></g><path fill="#315597" d="M8.3 27h15.4l.3 1H8ZM6 31h20v1H6ZM8 12l8 5 8-5-8 9Z"/><circle fill="url(#ice)" stroke="url(#pt)" stroke-width="1.6" cx="16" cy="9" r="8.2"/><path fill="#e6ffff" opacity=".48" d="M9 7l7-5-4 6 4 7ZM16 2l4 6 3-1ZM12 8h8l-4 7Z"/><path fill="#123d9b" opacity=".44" d="M12 8l4-6 4 6ZM16 15l4-7 3-1Z"/><path fill="#fff" opacity=".8" d="M9 7l3 .4 4-5.4-3.6 6H20l-8 .6Z"/><path fill="url(#pt)" d="M5 11q5 3 11 4 6-1 11-4-2 5-11 7Q7 16 5 11Z"/><path fill="#edffff" d="M5 11q5 3 11 4 6-1 11-4-4 4-11 5Q9 15 5 11ZM0 4q3 3 8 3v.7Q3 7.7 0 4ZM32 4q-3 3-8 3v.7Q29 7.7 32 4ZM9 25h14l.3 1H8.7ZM8 28h16l.7 1H7.3Z"/></svg>',
  }).map(([grade, svg]) => [grade, "data:image/svg+xml," + encodeURIComponent(svg)]));
  // Steam's achievements page and its hover cards draw a text for the description, so the grade goes before it by CSS: the end of the
  // picture's address says which. Steam's class names differ per bundle, so these go by the shape of its markup.
  const steamTrophy = (img) => `[data-tableindex] div:has(> div > div > ${img}) + div > span::before, div:has(> ${img}) + div > span:last-child::before`;
  let trophyIcons = TROPHIES;
  const trophyCSS = () => steamStyle && !recompTrophies ? "" : `
  .sra-trophy, ${steamTrophy('img:is([src$="#bronze"], [src$="#silver"], [src$="#gold"], [src$="#platinum"])')} {
    content: ""; display: inline-block; width: 1.3em; height: 1.3em; margin-right: 0.4em; vertical-align: -0.3em; background: center / contain no-repeat; }
  ${Object.entries(trophyIcons).map(([grade, url]) => { const g = grade.toLowerCase(); return `.sra-trophy-${g}, ${steamTrophy(`img[src$="#${g}"]`)} { background-image: url("${url}"); }`; }).join("\n  ")}
  .sra-trophy.sra-award { width: 32px; height: 32px; margin: 0 8px 0 0; flex: none; }
  /* Steam's trophy for a complete set: the Platinum on a PS3 game's achievements page and library tile (marked by markPlatinum). */
  :is(body:has(img:is([src$="#bronze"], [src$="#silver"], [src$="#gold"], [src$="#platinum"])), [data-sra-platinum]) span[style*="--award-base"] > span {
    width: var(--award-base); background: url("${trophyIcons.Platinum}") center / contain no-repeat; filter: drop-shadow(0 0 1px #000a); }
  :is(body:has(img:is([src$="#bronze"], [src$="#silver"], [src$="#gold"], [src$="#platinum"])), [data-sra-platinum]) span[style*="--award-base"] > span > svg { display: none; }
  /* The rosette in Steam's play bar, in colour at 100% and plain before: on a PS3 game's page the Platinum, grey until it's earned. */
  body:has(.sra-ps3) div:has(> svg > circle[fill="#FFC82C"], > svg > g > path[d^="M9.64304 9.49988L"]) { background: url("${trophyIcons.Platinum}") center / contain no-repeat; }
  body:has(.sra-ps3) :is(svg:has(> circle[fill="#FFC82C"]), svg:has(> g > path[d^="M9.64304 9.49988L"])) { visibility: hidden; }
  body:has(.sra-ps3):not(:has(.sra-award)) div:has(> svg > g > path[d^="M9.64304 9.49988L"]) { filter: grayscale(1) opacity(0.6); }`;
  const cssText = () => `
  .sra-head { font-size: 14px; color: rgb(148, 161, 166); text-transform: uppercase; letter-spacing: 1px; margin-bottom: 10px; }
  .sra-muted { color: #8b929b; font-size: 12px; }
  .sra-link { color: #67c1f5; cursor: pointer; background: none; border: 0; padding: 0; font: inherit; font-size: 12px; }
  .sra-link:hover { color: #fff; }
  .sra-notice { background: rgba(255, 196, 0, 0.12); border-left: 3px solid #e5b50d; color: #e8d9a8; padding: 6px 8px; margin: 0 0 10px; font-size: 12px; }
  .sra-actions { display: flex; gap: 14px; margin: 8px 0; align-items: center; }
  .sra-btn { background: rgba(255, 255, 255, 0.1); color: #fff; border: 0; border-radius: 2px; padding: 6px 12px; font: inherit; cursor: pointer; }
  .sra-btn:hover { background: #1a9fff; }
  .sra-subset { cursor: pointer; }
  .sra-details { display: grid; grid-template-columns: auto 1fr; gap: 2px 12px; margin-top: 8px; font-size: 12px; }
  .sra-details dt { color: #8b929b; } .sra-details dd { margin: 0; color: #c6d4df; }
  .sra-overlay { position: fixed; inset: 0; z-index: 9999; background: rgba(0, 0, 0, 0.6); display: flex; align-items: center; justify-content: center; }
  .sra-dialog { width: min(680px, 90vw); max-height: 80vh; display: flex; flex-direction: column; background: #1b2838; border-radius: 3px;
    box-shadow: 0 12px 40px rgba(0, 0, 0, 0.5); font-family: "Motiva Sans", Arial, sans-serif; color: #c6d4df; font-size: 13px; }
  .sra-dialog-head { display: flex; justify-content: space-between; align-items: center; gap: 12px; padding: 14px 16px; border-bottom: 1px solid rgba(255, 255, 255, 0.08); color: #fff; font-size: 16px; }
  .sra-dialog-head > :first-child { min-width: 0; }
  .sra-dialog-head > button { flex: none; }
  .sra-dialog-body { overflow: auto; padding: 8px 16px 16px; }
  .sra-row { display: flex; gap: 12px; align-items: center; padding: 8px; border-radius: 2px; background: rgba(255, 255, 255, 0.04); margin-top: 6px; }
  .sra-row img { width: 48px; height: 48px; border-radius: 2px; flex: none; }
  .sra-row.sra-locked { opacity: 0.6; }
  .sra-row-main { flex: 1; min-width: 0; } .sra-row-title { color: #fff; } .sra-row-side { text-align: right; flex: none; font-size: 12px; color: #8b929b; }
  .sra-row + .sra-head, .sra-muted + .sra-head { margin-top: 16px; } .sra-row-title + .sra-notice, .sra-row-title + .sra-ok { margin-top: 8px; }
  .sra-pick { cursor: pointer; } .sra-pick:hover { background: rgba(26, 159, 255, 0.25); }
  .sra-search { display: flex; gap: 8px; padding: 12px 16px 0; }
  .sra-search select, .sra-search input { background: #0e141b; color: #fff; border: 1px solid rgba(255, 255, 255, 0.14); border-radius: 2px; padding: 6px 8px; font: inherit; }
  .sra-search input { flex: 1; }
  .sra-install-game { display: flex; align-items: center; gap: 12px; padding: 14px 16px 4px; } .sra-install-game img { width: 48px; height: 48px; border-radius: 3px; }
  .sra-install-game img { flex: none; }
  .sra-install-game > div { min-width: 0; }
  .sra-install-game .sra-row-title { font-size: 15px; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
  .sra-install-game + .sra-dialog-body, .sra-install-game ~ .sra-footer { overflow-wrap: anywhere; }
  .sra-install-game + .sra-dialog-body .sra-pick:focus-visible { outline: 2px solid #67c1f5; outline-offset: -2px; }
  .sra-ok { color: #a1cd44; }
  /* Read from the couch, or on a Deck's 7 inches. */
  .sra-couch .sra-dialog { width: min(1100px, 72vw); font-size: 17px; } .sra-couch .sra-dialog-head { font-size: 20px; }
  .sra-couch .sra-muted, .sra-couch .sra-row-side { font-size: 15px; color: #a9b2bb; } .sra-couch .sra-notice, .sra-couch .sra-error { font-size: 16px; }
  .sra-couch .sra-row { padding: 12px; } .sra-couch .sra-install-game .sra-row-title { font-size: 20px; }
  .sra-couch .sra-item:focus { background: rgba(255, 255, 255, 0.18); }
  .sra-couch-page { height: 100%; overflow-y: auto; box-sizing: border-box; padding: 64px max(5vw, calc(50% - 480px)) 72px; scroll-padding: 120px 0; }
  .sra-couch-page h1 { margin: 0 0 6px; color: #fff; font-size: 28px; font-weight: 700; line-height: 1.25; }
  .sra-couch-page .DialogControlsSection + .DialogControlsSection { margin-top: 32px; } .sra-couch-game + .sra-couch-game { margin-top: 6px; }
  .sra-couch-page h1 + .DialogControlsSection { margin: 20px 0 16px; }
  .sra-couch-text { color: #b8bcbf; font-size: 16px; line-height: 1.45; white-space: pre-line; } .sra-couch-text > div + div { margin-top: 10px; }
  .sra-couch-actions { display: flex; flex-wrap: wrap; gap: 12px; margin: 20px 0 28px; } .sra-couch-actions .DialogButton { width: auto; min-width: 0; padding: 0 22px; white-space: nowrap; }
  .sra-couch-error { color: #ff8b7b; font-size: 15px; line-height: 1.45; padding: 8px 0; }
  .sra-couch-label { display: flex; align-items: center; gap: 14px; } .sra-couch-sub { margin-top: 2px; color: #a9b2bb; font-size: 15px; line-height: 1.35; }
  .sra-couch-cover { flex: none; width: 32px; height: 48px; border-radius: 3px; overflow: hidden; background: rgba(255, 255, 255, .08); } .sra-couch-cover img { width: 100%; height: 100%; object-fit: cover; display: block; }
  .sra-couch-files { max-height: 30vh; overflow-y: auto; background: rgba(0, 0, 0, .25); border-radius: 4px; padding: 10px 14px; font-size: 16px; line-height: 1.35; } .sra-couch-files > div { display: flex; gap: 20px; justify-content: space-between; }
  .sra-couch-files > div + div { margin-top: 4px; } .sra-couch-files > .gpfocus { background: rgba(255, 255, 255, .14); border-radius: 3px; } .sra-couch-files span:first-child { overflow-wrap: anywhere; } .sra-couch-files span + span { white-space: nowrap; }
  .sra-couch-path { color: #b8bcbf; font-size: 16px; line-height: 1.35; overflow-wrap: anywhere; margin-bottom: 10px; }
  .sra-couch-wide.DialogContent { width: min(860px, 80vw) !important; max-width: none; }
  .sra-couch-scroll { max-height: 56vh; overflow-y: auto; padding: 2px 6px; }
  .sra-btn:disabled, .sra-btn:disabled:hover { opacity: 0.5; cursor: default; background: rgba(255, 255, 255, 0.1); }
  .sra-btn.sra-danger:hover { background: #c4302b; }
  .sra-input { background: #0e141b; color: #fff; border: 1px solid rgba(255, 255, 255, 0.14); border-radius: 2px; padding: 6px 8px; font: inherit; }
  .sra-form label { display: flex; flex-direction: column; gap: 4px; margin: 8px 0; }
  .sra-form .sra-head { margin: 18px 0 8px; }
  .sra-diagnostics { width: 100%; box-sizing: border-box; font: 11px monospace; }
  .sra-error { color: #ff7b7b; font-size: 12px; }
  .sra-footer { display: flex; justify-content: space-between; align-items: center; gap: 12px; padding: 12px 16px; border-top: 1px solid rgba(255, 255, 255, 0.08); }
  .sra-footer .sra-muted { white-space: pre-line; }
  .sra-row select { max-width: 170px; }
  /* Steam-classed panel: only what Steam's classes leave to unlisted helpers (docs/steam-internals.md Q13). */
  :where(.sra-h2) { margin: 0; font: unset; }
  [data-sra-stats="estimates"] > :first-child::after { content: " (estimates)"; }
  [data-sra-stats="xbox"] > :first-child::after { content: " (Xbox)"; }
  .sra-rare img { box-shadow: 0 0 2px 1px #ffb84e99, 0 0 16px 1px #ffb84e66; }  /* Steam's own glow for a rare unlock */
  .sra-info { display: flex; flex-direction: column; gap: 12px; padding: 16px; font-size: 13px; color: #c6d4df; }
  .sra-info .sra-notice { margin: 0; }
  .sra-info .sra-actions { margin: 0; }
  .sra-message { font-size: 14px; line-height: 1.4; color: #c6d4df; padding: 16px; display: flex; flex-direction: column; gap: 12px; align-items: flex-start; }  /* Steam sets the column's own size to 0 */
  .sra-stat { cursor: pointer; }
  .sra-hidden { display: flex; align-items: center; justify-content: center; width: 100%; height: 100%; min-width: 48px; min-height: 48px; font-size: 32px; color: #cacbcd; background: linear-gradient(90deg, #3b414a 0%, #2c3138 95%); box-shadow: 0 0 3px #0005; user-select: none; }  /* Steam's own "?" tile */
  .BasicUI .sra-hidden { background: #acb2c924; }
  .sra-btn.sra-addgames { margin-left: 8px; background: none; color: #8b929b; font-size: 12px; padding: 4px 6px; }
  .sra-btn.sra-addgames:hover { background: none; color: #fff; }
  /* Steam's focus ring comes from its React Focusable, which our items don't have; this stands in for it. */
  .sra-carousel .sra-item { cursor: pointer; } .sra-item:focus { outline: 2px solid rgba(255, 255, 255, 0.6); outline-offset: -2px; }
  ${trophyCSS()}
  /* Steam's own menu classes draw the rest; it sits inside the tab, so it has to cover the window itself. */
  .sra-menu[data-sra] { position: fixed; inset: 0; z-index: 1000; background: rgba(0, 0, 0, 0.7); }
  .sra-menu-row { display: flex; justify-content: space-between; gap: 24px; min-width: 320px; box-sizing: border-box; }
  .sra-menu-note { padding: 10px 14px 6px; color: #8b929a; font-size: 13px; }
  .sra-missable { display: inline-block; margin-right: 6px; padding: 0 5px; border-radius: 2px; background: rgba(229, 181, 13, 0.18); color: #e5b50d; font-size: 11px; line-height: 16px; }
  .sra-progress { display: flex; align-items: center; gap: 8px; margin-top: 6px; font-variant-numeric: tabular-nums; }
  .sra-progress-bar { flex: 1; height: 6px; border-radius: 3px; background: rgba(255, 255, 255, 0.12); overflow: hidden; }
  .sra-progress-bar > div { height: 100%; background: #1a9fff; border-radius: 3px; }
  .sra-progress > span { flex: none; font-size: 12px; color: #8b929b; }
  .sra-card .sra-progress { width: 280px; max-width: 100%; }
  :has(> .sra-missable-mark) { position: relative; }
  /* Add Games and the shortcut editor share the same preview. */
  .sra-dialog.sra-desktop { width: min(1100px, 96vw); max-height: 94vh; font-size: 16px; line-height: 1.4; }
  .sra-desktop *, .sra-desktop { box-sizing: border-box; }
  .sra-desktop [hidden] { display: none !important; }
  .sra-desktop .sra-dialog-head { padding: 12px 21px; gap: 20px; font-size: 23px; }
  .sra-desktop .sra-btn, .sra-desktop .sra-link { font-size: 16px; min-height: 36px; white-space: nowrap; display: inline-flex; align-items: center; justify-content: center; gap: 8px; }
  .sra-desktop .sra-btn { padding: 6px 15px; }
  .sra-desktop .sra-primary:enabled { background: #1677c4; }
  .sra-desktop .sra-primary { padding: 9px 23px; font-size: 17px; }
  .sra-desktop .sra-primary:hover:enabled { background: #1a9fff; }
  .sra-desktop .sra-input { min-width: 0; height: 37px; font-size: 16px; }
  .sra-desktop select, .sra-desktop input[type=checkbox] { cursor: pointer; }
  .sra-desktop input[type=checkbox] { width: 20px; height: 20px; accent-color: #167fc7; margin: 0; flex: none; }
  .sra-desktop .sra-muted, .sra-desktop .sra-head { color: #afbfcd; font-size: 14px; }
  .sra-desktop .sra-error { font-size: 15px; }
  .sra-desktop .sra-footer { background: #182433; padding: 12px 21px; }
  .sra-desktop :focus-visible { outline: 2px solid #f0f7ff !important; outline-offset: -2px; }
  .sra-line { display: flex; gap: 12px; align-items: center; justify-content: space-between; min-width: 0; }
  .sra-line > .sra-input { flex: 1; }
  .sra-cut { white-space: nowrap; text-overflow: ellipsis; overflow: hidden; }
  .sra-game-heading { font-size: 21px; line-height: 1.35; color: white; }
  .sra-warn { color: #ffd285; }
  .sra-lib { margin-left: auto; font-size: 15px; color: #afbfcd; }
  .sra-library-status { padding: 10px 21px 0; text-align: right; } .sra-library-status:empty { display: none; }
  .sra-lib select { flex: none !important; field-sizing: content; max-width: 275px; }
  .sra-games { height: min(800px, 94vh); }
  .sra-folders { padding: 12px 21px; display: flex; align-items: center; gap: 10px; }
  .sra-paths { display: flex; flex-wrap: wrap; flex: 1; gap: 6px; min-width: 0; max-height: 86px; overflow: auto; }
  .sra-paths .sra-line { background: #ffffff0b; padding: 0 12px; color: white; max-width: 100%; }
  .sra-paths .sra-cut { min-width: 0; max-width: 340px; }
  .sra-paths svg, .sra-folders > button { flex: none; }
  .sra-paths:empty { display: none; }
  .sra-folders > :last-child { margin-left: auto; }
  .sra-empty { flex: 1; display: grid; align-content: center; justify-items: center; text-align: center; gap: 10px; padding: 22px; }
  .sra-empty > svg { width: 36px; height: 36px; color: #829fb8; }
  .sra-game-layout:has(.sra-empty) .sra-game-side { flex: 1; }
  .sra-game-list:has(.sra-empty) { display: flex; flex-direction: column; }
  .sra-game-list:has(.sra-empty) .sra-head { margin: 0; }
  .sra-folder-entry input[aria-invalid=true] { border-color: #ffd285; }
  .sra-paths .sra-warn { flex: none; }
  .sra-game-layout { display: flex; min-height: 0; flex: 1; margin: 0 21px 8px; gap: 18px; }
  .sra-game-side { flex: 0 0 40%; display: flex; flex-direction: column; gap: 6px; min-width: 0; }
  .sra-game-list { flex: 1; min-height: 0; overflow: auto; }
  .sra-game-list .sra-head { margin: 8px 10px; }
  .sra-game { display: flex; align-items: center; gap: 11px; background: #ffffff0a; margin-bottom: 3px; padding: 5px 11px; min-height: 52px; color: white; cursor: pointer; border-radius: 2px; }
  .sra-game:hover { background: #30475d; }
  .sra-game[aria-current=true] { background: #235174; }
  .sra-game .sra-input { width: 100%; height: 34px; }
  .sra-game .sra-row-main { font-size: 16px; }
  .sra-game-state { flex: none; font-size: 14px; color: #bbccdb; }
  .sra-game-state.sra-warn { color: #ffd285; }
  .sra-mini { width: 30px; height: 45px; flex: none; display: grid; place-items: center; background: #0e1823; color: #8fa5b8; }
  .sra-mini img, .sra-poster img, .sra-art-thumb img { display: block; width: 100%; height: 100%; object-fit: cover; }
  .sra-mini img { max-height: 45px; }
  .sra-plain .sra-game-side { flex: 1; }
  .sra-plain .sra-game, .sra-plain .sra-columns { display: grid; grid-template-columns: 22px minmax(140px, 1fr) 17% 17% 18% 85px; }
  .sra-plain .sra-game { min-height: 48px; }
  .sra-plain .sra-columns { gap: 11px; margin-inline: 11px; }
  .sra-plain .sra-columns > :first-child { grid-column: 2; }
  .sra-plain .sra-columns > :is(:nth-child(2), :nth-child(3)) { padding-left: 10px; }
  .sra-game-layout:not(.sra-plain) .sra-columns { display: flex; justify-content: space-between; align-items: center; }
  .sra-game-layout:not(.sra-plain) .sra-columns > :not(:first-child, .sra-link) { display: none; }
  .sra-columns .sra-link { min-height: 0; padding: 0; text-transform: none; letter-spacing: 0; }
  .sra-plain .sra-game-state { overflow-wrap: anywhere; }
  .sra-plain .sra-value { background: none; }
  .sra-plain .sra-game .sra-btn { min-height: 33px; }
  .sra-game-pane { flex: 1; min-width: 0; overflow: auto; background: #121e2b; padding: 18px 20px; display: flex; flex-direction: column; gap: 14px; }
  .sra-game-pane > * { flex-shrink: 0; }
  .sra-game-pane .sra-line > .sra-muted:not(.sra-row-main) { white-space: nowrap; }
  .sra-scene { display: grid; grid-template-columns: 23% 1fr; gap: 11px; margin: 4px 0; }
  .sra-poster, .sra-banner { position: relative; background: #0c141d; display: grid; place-items: center; overflow: hidden; }
  .sra-poster { aspect-ratio: 2/3; box-shadow: 0 3px 9px #0005; }
  .sra-poster img, .sra-banner img { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: cover; }
  .sra-banner { flex: 1; }
  .sra-banner img.sra-logo { inset: auto auto 7% 4%; width: 43%; height: 64%; object-fit: contain; object-position: left bottom; }
  .sra-game-page { display: flex; flex-direction: column; background: #252f3c; }
  .sra-game-page .sra-line { height: 44px; padding: 7px 9px; color: #a2b3c4; }
  .sra-play.sra-get { background: #1a75c4; }
  .sra-play { background: #54a323; color: white; padding: 3px 24px; margin-right: auto; border-radius: 2px; letter-spacing: 1px; }
  .sra-fields { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 14px; }
  .sra-fields label { display: flex; flex-direction: column; gap: 5px; min-width: 0; }
  .sra-value { background: #ffffff09; color: white; padding: 7px 10px; }
  .sra-match { min-height: 36px; }
  .sra-match .sra-row-main { color: white; }
  .sra-edit-actions { border-top: 1px solid #ffffff1c; padding-top: 14px; margin-top: auto; }
  .sra-editor { gap: 7px; padding-block: 10px; } .sra-editor > .sra-line:last-child { flex-wrap: wrap; }
  .sra-art-tabs { display: flex; gap: 5px; }
  .sra-art-tab { flex: 1; white-space: nowrap; background: #ffffff0d; border: 0; color: #dce6ef; font: inherit; padding: 9px 3px; cursor: pointer; border-radius: 2px; }
  .sra-art-tab:hover { background: #ffffff26; } .sra-art-tab[aria-pressed=true] { color: white; background: #206493; box-shadow: inset 0 -3px #67c1f5; }
  .sra-art-grid { display: grid; grid-template-columns: repeat(2, minmax(0,1fr)); gap: 12px; align-content: start; align-items: start; grid-auto-rows: max-content; overflow: auto; min-height: 135px; flex: 1; padding: 3px; }
  .sra-art-grid > .sra-muted { grid-column: 1 / -1; }
  .sra-art-k-grid { grid-template-columns: repeat(5, minmax(0,1fr)); }
  .sra-art-k-icon { grid-template-columns: repeat(5, minmax(0,1fr)); }
  .sra-art-thumb { position: relative; cursor: pointer; border-radius: 2px; background: #0e141b; border: 0; padding: 0; overflow: hidden; aspect-ratio: 460/215; width: 100%; }
  .sra-art-thumb img { position: absolute; inset: 0; }
  .sra-art-k-grid .sra-art-thumb { aspect-ratio: 2/3; }
  .sra-art-k-hero .sra-art-thumb { aspect-ratio: 96/31; }
  .sra-art-k-icon .sra-art-thumb { aspect-ratio: 1; }
  .sra-art-k-logo img, .sra-art-k-icon img { object-fit: contain; padding: 6px; }
  .sra-art-thumb:hover { outline: 2px solid white; }
  .sra-art-thumb[aria-pressed=true] { outline: 2px solid #1a9fff; }
  .sra-art-thumb[aria-pressed=true]::after { content: "✓"; position: absolute; top: 5px; right: 5px; width: 23px; border-radius: 50%; background: #1677c4; box-shadow: 0 1px 4px #0009; color: white; font-size: 16px; line-height: 23px; }
  .sra-loading { background: #25394b; }
  @media (prefers-reduced-motion: no-preference) {
    .sra-loading { animation: sra-pulse 1.3s ease-in-out infinite alternate; }
    @keyframes sra-pulse { to { background: #354e66; } }
    .sra-game { transition: background-color 130ms ease-out; }
  }
  .sra-art-message:empty { display: none; }
  .sra-art-message { display: flex; gap: 12px; align-items: center; color: #ffd285; }
  .sra-dialog.sra-single { width: min(660px, 96vw); height: min(682px, 94vh); }
  .sra-dialog.sra-small { width: min(640px, 96vw); }
  .sra-small .sra-dialog-body { padding: 26px 30px; display: flex; flex-direction: column; gap: 12px; overflow-wrap: anywhere; }
  .sra-small .sra-poster { width: 66px; flex: none; }
  .sra-small progress { width: 100%; height: 10px; appearance: none; margin: 12px 0; }
  .sra-small progress::-webkit-progress-bar { background: #0e141b; }
  .sra-small progress::-webkit-progress-value { background: #1a9fff; }
  .sra-dialog.sra-settings { width: min(936px, 96vw); height: min(720px, 92vh); }
  .sra-settings .sra-dialog-head { background: #182433; }
  .sra-settings .sra-dialog-body { display: flex; flex-direction: column; flex: 1; min-height: 0; padding: 0; overflow: hidden; }
  .sra-settings .sra-dialog-body:has([role=tablist]) { flex-direction: row; }
  .sra-settings .sra-dialog-body > :is(.sra-muted, .sra-error, .sra-actions) { margin: 20px 24px 0; }
  .sra-settings [role=tablist] { overflow: auto; flex: 0 0 clamp(158px, 22%, 208px); padding: 16px 0; background: #151f2c; }
  .sra-settings [role=tab] { display: flex; align-items: center; justify-content: space-between; width: 100%; padding: 12px 20px; text-align: left; white-space: nowrap;
    font: inherit; color: #c6d4df; border: 0; background: none; cursor: pointer; }
  .sra-settings [role=tab]:hover { color: white; background: #ffffff0c; }
  .sra-settings [role=tab][aria-selected=true] { color: white; background: #2c4259; box-shadow: inset 3px 0 #1a9fff; }
  .sra-settings #sra-settings-community-tab { white-space: normal; }
  .sra-community-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 174px), 1fr)); gap: 24px 20px; padding: 8px 3px; }
  .sra-community-cover { display: flex; flex-direction: column; align-items: stretch; text-align: left; cursor: pointer; padding: 0; border: none;
    background: none; color: #f2f6fa; font: inherit; min-width: 0; max-width: 216px; }
  .sra-cover-art { display: block; position: relative; aspect-ratio: 2/3; background: #101b26; box-shadow: 0 3px 10px #0007; }
  .sra-cover-art img { display: block; width: 100%; height: 100%; object-fit: cover; }
  .sra-community-cover:enabled:hover .sra-cover-art { outline: 2px solid #c6e6fa; }
  .sra-community-cover[aria-pressed=true] .sra-cover-art { box-shadow: 0 0 0 3px #1a9fff, 0 3px 13px #0009; }
  .sra-cover-check { display: none; position: absolute; right: 0; top: 0; width: 30px; height: 29px; border-bottom-left-radius: 4px;
    background: #137bc5; color: white; font: bold 20px/29px sans-serif; text-align: center; }
  .sra-community-cover[aria-pressed=true] .sra-cover-check { display: block; }
  .sra-cover-title { margin-top: 11px; font-size: 15px; line-height: 1.3; font-weight: 500; }
  .sra-cover-status { color: #67c1f5; font-size: 14px; margin-top: 5px; }
  .sra-community-cover:disabled { cursor: default; }
  .sra-community-cover[aria-busy=true] { cursor: progress; }
  .sra-community-cover:disabled[aria-busy=false] img { filter: saturate(.45) brightness(.78); }
  .sra-community-cover:disabled[aria-busy=false] .sra-cover-status { color: #afbfcd; }
  .sra-settings .sra-update-dot { width: 8px; height: 8px; background: #67c1f5; border-radius: 50%; }
  .sra-settings [role=tabpanel] { flex: 1; min-width: 0; overflow: auto; padding: 22px 26px; overflow-wrap: anywhere; }
  .sra-settings .sra-head { margin: 22px 0 10px; color: #c6d4df; }
  .sra-settings .sra-head:first-child { margin-top: 0; }
  .sra-settings .sra-head + .sra-muted { margin: -5px 0 12px; }
  .sra-settings .sra-actions { margin: 0; flex-wrap: wrap; }
  .sra-settings .sra-error:not(:empty) { margin-top: 12px; }
  .sra-settings form { max-width: 480px; }
  .sra-settings form label { margin: 16px 0 0; gap: 6px; }
  .sra-settings form .sra-actions { margin-top: 16px; }
  .sra-settings form .sra-input::placeholder { font-style: normal; color: #8999a8; }
  .sra-settings .sra-account-note { margin-top: 24px; border-top: 1px solid #ffffff14; padding-top: 16px; }
  .sra-settings .sra-account, .sra-settings .sra-emulator, .sra-settings .sra-line {
    margin: 3px 0 0; padding: 10px 14px; background: #ffffff0a; color: white; align-items: center; flex-direction: row; gap: 12px; }
  .sra-settings .sra-account { justify-content: space-between; }
  .sra-settings .sra-emulator { display: grid; grid-template-columns: 1fr 110px 86px; padding-block: 7px; }
  .sra-settings [role=tabpanel]:has(.sra-emulator button + button) .sra-emulator { grid-template-columns: 1fr 110px 86px 150px; }
  .sra-settings .sra-emulator .sra-link { justify-self: start; }
  .sra-settings .sra-emulator { overflow-wrap: normal; }
  .sra-desktop :is(.sra-game-list, .sra-game-pane, .sra-art-grid, .sra-paths, .sra-dialog-body, [role=tabpanel]) { scrollbar-width: thin; scrollbar-color: #52677b transparent; }
  .sra-settings .sra-emulator span { font-size: 15px; }
  .sra-settings .sra-line > select { flex: 0 1 auto; max-width: 60%; }
  .sra-settings .sra-row-main .sra-muted { margin-top: 2px; }
  .sra-settings label.sra-toggle { cursor: pointer; }
  .sra-settings label.sra-toggle:hover { background: #ffffff11; }
  .sra-settings label.sra-toggle:has(:disabled) { cursor: default; background: #ffffff0a; }
  .sra-settings label.sra-toggle:has(:disabled) > :not(.sra-row-main) { opacity: 0.45; }
  .sra-settings .sra-toggle input { appearance: none; width: 45px; height: 25px; border-radius: 14px; background: #101a25; border: 1px solid #849aab; padding: 3px; }
  .sra-settings .sra-toggle input::before { content: ""; display: block; width: 17px; height: 17px; background: #b5c6d4; border-radius: 50%; }
  .sra-settings .sra-toggle input:checked { background: #1677c4; }
  .sra-settings .sra-toggle input:checked::before { transform: translateX(20px); background: white; }
  .sra-settings .sra-diagnostics { height: auto; margin-top: 12px; }
  @media (max-height: 700px) {
    .sra-settings [role=tabpanel] { padding: 16px 22px; }
    .sra-settings .sra-head { margin: 16px 0 8px; }
    .sra-settings .sra-emulator { padding-block: 5px; }
  }
  @media (max-width: 1000px) {
    .sra-desktop, .sra-desktop .sra-btn, .sra-desktop .sra-link, .sra-desktop .sra-input, .sra-game .sra-row-main { font-size: 14px; }
    .sra-game-layout, .sra-game, .sra-line, .sra-plain .sra-columns { gap: 7px; }
    .sra-game-pane { padding: 12px; }
    .sra-game-side { flex-basis: 38%; }
    .sra-desktop .sra-btn { padding: 6px 9px; }
  }
  .sra-desktop .sra-link:disabled { color: #8999a8; cursor: default; }
  .sra-games input[type=checkbox] { color-scheme: dark; }
  .sra-games input[type=checkbox]:disabled { appearance: none; background: #ffffff10; border: 1px solid #ffffff12; cursor: default; border-radius: 2px; }
  .sra-games input[type=search]::placeholder { font-style: normal; color: #9badbd; }
  .sra-games .sra-footer .sra-muted { font-size: 15px; }
  .sra-mini.sra-loading { background: #34495e; }
  .sra-mini.sra-loading svg { display: none; }
  .sra-mini.sra-loading::after { content: ""; width: 13px; height: 13px; border-radius: 50%; border: 2px solid #708ca3; border-top-color: #c5ecff; }
  .sra-game .sra-mini.sra-loading { animation: none; }
  .sra-game > .sra-hint { display: none; }
  .sra-plain .sra-game > .sra-hint { display: flex; grid-column: 2 / -1; font-size: 14px; color: #c6d4df; }
  .sra-game-pane:has(.sra-hint) { gap: 8px; }
  .sra-hint .sra-link { min-height: 26px; }
  @media (prefers-reduced-motion: no-preference) {
    .sra-loading.sra-in-view::after { animation: sra-spin 1s linear infinite; }
    @keyframes sra-spin { to { transform: rotate(360deg); } }
  }
  .sra-folder-entry { margin: 0 21px 10px; }
  .sra-custom label { display: flex; flex-direction: column; gap: 5px; min-width: 0; color: #afbfcd; font-size: 14px; }
  .sra-custom .sra-input { width: 100%; }
  .sra-custom .sra-input[aria-invalid=true] { border-color: #ffd285; }
  .sra-custom .sra-dialog-body { gap: 16px; min-height: 0; }
  .sra-custom-about { display: flex; flex-direction: column; gap: 16px; }
  .sra-custom .sra-wide { grid-column: 1 / -1; }
  .sra-custom .sra-dialog-body > :empty { display: none; }
  .sra-custom textarea.sra-input { height: auto; resize: vertical; overflow-wrap: anywhere; }
  .sra-desktop .sra-by-hand { justify-content: flex-start; gap: 20px; }
  .sra-launch summary { width: max-content; color: #67c1f5; font-size: 15px; cursor: pointer; }
  .sra-launch summary:hover { color: #fff; }
  .sra-launch .sra-fields { margin-top: 12px; }
  .sra-game-layout:not(.sra-plain) .sra-game > :is(.sra-value, select, button) { display: none; }
  .sra-game-layout:not(.sra-plain) .sra-game-state { max-width: 42%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .sra-games .sra-game-state[title] { cursor: help; }
  .sra-art-message > span { min-width: 0; overflow-wrap: anywhere; }
  .sra-chooser .sra-pick { width: 100%; border: 0; color: inherit; font: inherit; text-align: left; }
  .sra-chooser .sra-pick:focus-visible { outline: 2px solid #67c1f5; outline-offset: -2px; }
  .sra-chooser .sra-search > * { min-width: 0; }
  .sra-chooser .sra-search select { max-width: 46%; }
  .sra-chooser .sra-row-title { overflow-wrap: anywhere; }
  @media (max-width: 850px) {
    .sra-settings [role=tabpanel] { padding: 14px; }
    .sra-settings [role=tab] { padding-inline: 12px; }
    .sra-settings [role=tabpanel]:has(.sra-emulator button + button) .sra-emulator { grid-template-columns: 1fr 86px 70px 126px; gap: 6px; }
    .sra-games .sra-dialog-head, .sra-games .sra-folders, .sra-games .sra-footer { padding-inline: 12px; gap: 10px; }
    .sra-game-layout, .sra-games .sra-folder-entry { margin-inline: 12px; }
    .sra-game-layout:not(.sra-plain) .sra-game { display: grid; grid-template-columns: 20px 30px minmax(0, 1fr); gap: 1px 9px; }
    .sra-game-layout:not(.sra-plain) .sra-game > :is(.sra-mini, input) { grid-row: 1 / 3; }
    .sra-game-layout:not(.sra-plain) .sra-game-state { grid-column: 3; max-width: 100%; font-size: 13px; }
    .sra-game-layout:not(.sra-plain) .sra-game .sra-row-main { font-size: 15px; }
    .sra-art-tab { font-size: 14px; }
    .sra-art-tab:nth-child(2) { flex: 1.4; }
    .sra-edit-actions { flex-wrap: wrap; }
    .sra-game-pane .sra-game-heading { font-size: 18px; }
    .sra-folders > .sra-link { white-space: normal; width: 190px; text-align: left; }
    .sra-folders > .sra-link svg { flex: none; }
  }
  @media (max-height: 700px) {
    .sra-games .sra-dialog-head, .sra-games .sra-folders, .sra-games .sra-footer { padding-block: 6px; }
    .sra-games .sra-input { height: 32px; }
    .sra-games .sra-btn, .sra-games .sra-link { min-height: 31px; }
    .sra-games .sra-game-pane { gap: 7px; padding-block: 9px; }
    .sra-games .sra-paths { max-height: 68px; }
    .sra-games .sra-editor { gap: 5px; }
    .sra-games .sra-match { min-height: 28px; }
    .sra-games .sra-art-tab { padding-block: 6px; }
    .sra-games .sra-art-grid { min-height: 88px; gap: 8px; }
    .sra-games .sra-art-message, .sra-games .sra-folders { font-size: 14px; }
    .sra-games .sra-edit-actions { padding-top: 7px; }
    .sra-games .sra-editor > .sra-line:last-child, .sra-games .sra-edit-actions { position: sticky; bottom: -9px; background: #121e2b; z-index: 1; padding-block: 5px; }
    .sra-games .sra-fields label { gap: 2px; }
  }
  @media (max-height: 565px) {
    .sra-games .sra-paths { max-height: 31px; }
    .sra-games .sra-scene { grid-template-columns: 19% 1fr; }
    .sra-games .sra-game-page .sra-line { height: 34px; }
    .sra-games .sra-editor > .sra-line:last-child { justify-content: flex-start; }
    .sra-games .sra-editor > .sra-line:last-child :is(.sra-btn, .sra-link) { font-size: 13px; padding-inline: 4px; gap: 4px; }
    .sra-games .sra-editor > .sra-line:last-child svg { display: none; }
  }
  @media (max-width: 700px) {
    .sra-desktop .sra-dialog-head { flex-wrap: wrap; font-size: 18px; gap: 5px 10px; }
    .sra-settings [role=tabpanel]:has(.sra-emulator button + button) .sra-emulator { grid-template-columns: 1fr 1fr; }
    .sra-settings .sra-emulator { grid-template-columns: 1fr 1fr; }
    .sra-settings .sra-line:not(.sra-toggle) { flex-wrap: wrap; }
    .sra-settings .sra-line:not(.sra-toggle) .sra-row-main { flex-basis: 100%; }
    .sra-plain .sra-game, .sra-plain .sra-columns { grid-template-columns: 22px minmax(0, 1fr) 18% 18% 18% 65px; }
    .sra-games .sra-lib { font-size: 13px; }
    .sra-art-tabs { flex-wrap: wrap; }
    .sra-art-tabs .sra-art-tab { flex-basis: auto; }
    .sra-art-k-grid, .sra-art-k-icon { grid-template-columns: repeat(3, minmax(0, 1fr)); }
  }
  .sra-desktop .sra-hit { width: 100%; margin: 2px 0; justify-content: space-between; text-align: left; padding: 12px; }
  .sra-search-game { display: grid; gap: 6px; }
  .sra-single .sra-art-message:not(:empty) { padding: 8px 20px; }
  .sra-small .sra-primary { margin-left: auto; min-width: 138px; }
  .sra-small .sra-footer .sra-link { white-space: normal; overflow-wrap: anywhere; min-width: 0; }
  .sra-missable-mark { position: absolute; top: 0; right: 0; width: 14px; height: 14px; border-radius: 0 0 0 3px; background: #e5b50d; color: #000; font-size: 11px; font-weight: 700; line-height: 14px; text-align: center; }
  /* Activity cards and the link bar: Steam's own look (its values, docs/steam-internals.md Q24), with class names of ours so both of its bundles get it. */
  .sra-news { position: relative; margin-top: 14px; box-sizing: border-box; border: 1px solid transparent; border-image: url(https://steamloopback.host/images/glassborder_01.png) 7 / 1px stretch; box-shadow: 0 0 12px #00000025;
    background: radial-gradient(100% 80% at 64% 95%, #6b737f4d 0%, #3e465080 20%, #24282f80 100%); color: #929799; font-size: 13px; line-height: 18px; cursor: pointer; }
  .sra-news:first-child { margin-top: 0; }
  .sra-column:last-child:has(> .sra-news) { padding-bottom: 28px; }  /* Big Picture: the room Steam leaves before the next day */
  .sra-news:is(:hover, :focus) { background: radial-gradient(100% 80% at 64% 95%, #99aecc4d 0%, #7d96b821 40%, #5368681a 100%); }
  .sra-news:is(:hover, :focus) .sra-news-title { color: #fff; }
  .sra-news:not(.sra-item):focus { outline: none; } .sra-news:not(.sra-item):focus-visible { outline: 2px solid rgba(255, 255, 255, 0.6); }
  .sra-news-in { position: relative; display: flex; overflow: hidden; padding: 12px; }
  .sra-news-kind { font-size: 13px; text-transform: uppercase; }
  .sra-news-title { color: #ccc; font-size: 18px; font-weight: 300; line-height: 24px; transition: color 0.2s ease-out; }
  .sra-news-text { padding-top: 10px; max-width: 600px; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 3; overflow: hidden; }
  .sra-news-main { flex: 1; min-width: 0; }
  .sra-news-pic { flex: none; width: 274px; height: 154px; margin-right: 16px; }
  .sra-news-pic img { display: block; }
  .sra-news-badges { display: flex; flex-wrap: wrap; gap: 8px; align-content: center; justify-content: center; background: radial-gradient(120% 120% at 50% 0, #4a566880, #1b2028cc); }
  .sra-news-badges img { width: 64px; height: 64px; box-shadow: 0 2px 8px #0008; }
  .sra-news-badges img:only-child { width: 112px; height: 112px; }
  .sra-news-icon { flex: none; width: 54px; height: 54px; margin: -4px 12px -2px -4px; color: #86878a; }
  .sra-news.sra-major { background: linear-gradient(90deg, #199fff80 0%, #135787 50%, #199fff81 100%); border-image: linear-gradient(90deg, #199fff 0%, #199fff80 18px, #135787 50%, #199fff81 100%) 7 / 1px; box-shadow: 0 0 12px #000000ac; }
  .sra-major::before { content: ""; position: absolute; top: -1px; bottom: -1px; left: -23px; width: 22px; background: linear-gradient(90deg, #199fff00 0%, #199fff40 18px, #199fff 18px 22px); }
  .sra-major .sra-news-in { padding: 0; }
  .sra-major .sra-news-blur { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: cover; filter: blur(32px) brightness(0.6) saturate(0) opacity(0.6); }
  .sra-major .sra-news-pic { position: relative; width: 30%; min-width: 305px; max-width: 375px; height: auto; aspect-ratio: 16 / 9; margin-right: 4px; }
  .sra-major .sra-news-pic img { width: 100%; height: 100%; object-fit: cover; object-position: 50% 100%; image-rendering: pixelated; }
  .sra-release .sra-news-pic img { object-position: 50% 12%; }
  .sra-update .sra-news-pic img { object-position: 50% 50%; image-rendering: auto; }
  .sra-major .sra-news-main { position: relative; margin-top: 8px; padding: 12px; }
  .sra-major .sra-news-kind { color: #289cff; font-size: 16px; font-weight: 500; line-height: 22px; }
  .sra-major .sra-news-text { color: #92a3b7; }
  .sra-feed-row { display: flex; align-items: center; gap: 14px; padding: 14px 18px; color: #8b929a; font-size: 13px; line-height: 19px; cursor: pointer; }
  .sra-feed-row.sra-still { cursor: default; }
  .sra-feed-row + .sra-feed-row { border-top: 1px solid #ffffff0d; }
  .sra-feed-row:not(.sra-item):not(.sra-still):hover { background: #ffffff0a; }
  .sra-feed-row svg { width: 32px; height: 32px; flex: none; }
  .sra-feed-row strong { display: block; color: #dcdedf; font-size: 14px; font-weight: 400; }
  .sra-feed-score { margin-left: auto; color: #dcdedf; font-size: 18px; font-weight: 300; white-space: nowrap; font-variant-numeric: tabular-nums; }
  .sra-quote { color: #acb2b8; white-space: pre-line; overflow-wrap: anywhere; } .sra-quote span { display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 4; overflow: hidden; }
  .sra-feed-end { display: flex; align-items: center; margin-top: 34px; color: #8c9193; font-size: 13px; }
  .sra-feed-end::before, .sra-feed-end::after { content: ""; flex: 1; height: 2px; background: #ffffff0d; } .sra-feed-end span { padding: 4px 20px; }
  .sra-feed-more { display: flex; justify-content: flex-end; margin-top: 8px; } .sra-feed-more .sra-solid { margin: 0; }
  .sra-links { display: flex; flex-wrap: wrap; margin: 0 20px; padding: 4px 10px 2px; background: radial-gradient(100% 80% at 64% 95%, #6c77861a 40%, #5368681a 100%); font-size: 13px; }
  .sra-links > div { margin: 4px 44px 4px 0; padding: 2px 12px 4px; border-radius: 2px; color: #ffffff52; white-space: nowrap; cursor: pointer; transition: background-color 0.2s, color 0.2s; }
  .sra-links > div:is(:hover, :focus-visible) { background: #6571805b; color: #fff; outline: none; }
  .sra-solid { flex: none; margin-inline-end: 8px; padding: 10px 24px; border-radius: 2px; background: #3d4450; color: #fff; font-size: 16px; line-height: 22px; white-space: nowrap; cursor: pointer; }
  .sra-solid:is(:hover, :focus) { background: #fff; color: #0e141b; } .sra-solid.sra-item:focus { outline: none; }
  /* Big Picture's COMMUNITY tab: Steam's grid of cards, its values. */
  .sra-mosaic { display: grid; grid-template-columns: repeat(auto-fill, minmax(250px, 1fr)); grid-auto-rows: minmax(310px, auto); grid-auto-flow: dense; gap: 12px; margin: 8px 0 12px; }
  .sra-tile { display: flex; flex-direction: column; min-width: 0; background: #23262e; color: #888; font-size: 14px; line-height: 20px; cursor: pointer; scroll-margin: 104px 0 50px; }
  .sra-tile.sra-still { cursor: default; }
  .sra-tile.sra-item:focus { outline-offset: 2px; }  /* around it: a picture would cover one inside */
  .sra-tile.sra-wide, .sra-tile.sra-pano { grid-column-end: span 2; } .sra-tile.sra-tall { grid-row-end: span 2; }
  @media (min-width: 900px) { .sra-tile.sra-pano { grid-column-end: span 3; } }
  .sra-wide .sra-tile-pic { aspect-ratio: 16 / 9; }
  .sra-tile-kind { display: flex; gap: 8px; padding: 8px; color: #8b929a; font-size: 12px; font-weight: 700; text-transform: uppercase; } .sra-tile-kind span { margin-left: auto; font-weight: 400; text-transform: none; }
  .sra-tile-head { display: flex; gap: 6px; padding: 0 10px; } .sra-tile-head > :first-child { flex: none; width: 80px; height: 80px; }
  .sra-tile-head span { display: flex; align-items: center; justify-content: center; background: #0e141b80; color: #8b929a; } .sra-tile-head svg { width: 44px; height: 44px; }
  .sra-tile-title { display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 4; overflow: hidden; margin-top: 3px; color: #ebebeb; font-size: 15px; font-weight: 200; line-height: 22px; overflow-wrap: anywhere; }
  .sra-tile-text { flex: 1; min-height: 0; padding: 10px 10px 0; } .sra-tile-text > div { display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 5; overflow: hidden; white-space: pre-line; overflow-wrap: anywhere; }
  .sra-tile-text strong { display: block; margin-bottom: 4px; color: #ebebeb; font-size: 22px; font-weight: 300; line-height: 28px; }
  .sra-said .sra-tile-text { padding-top: 2px; } .sra-said .sra-tile-text > div { -webkit-line-clamp: 9; color: #c5cad0; font-size: 15px; line-height: 23px; } .sra-said.sra-tall .sra-tile-text > div { -webkit-line-clamp: 23; }
  @media (max-height: 850px) { .sra-tile.sra-said.sra-tall { grid-row-end: auto; } .sra-said.sra-tall .sra-tile-text > div { -webkit-line-clamp: 9; } }  /* a Deck's screen can't show all of a tall one */
  .sra-tile-by { display: flex; align-items: center; gap: 12px; padding: 10px; color: #fff; font-size: 13px; } .sra-tile-by img { flex: none; width: 31px; height: 31px; object-fit: cover; }
  .sra-tile-by div { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .sra-tile-pic { position: relative; flex: 1; min-height: 0; overflow: hidden; background: #0e141b; } .sra-tile-pic img { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: contain; }
  .sra-tile-pic img:first-child { object-fit: cover; transform: scale(1.2); filter: blur(24px) brightness(0.55); }
  .sra-emblem img:last-of-type { inset: 0 0 30px; margin: auto; width: 144px; height: 144px; box-shadow: 0 4px 18px #0009; } .sra-pixels img:last-of-type { image-rendering: pixelated; }
  .sra-gold img:last-of-type { box-sizing: border-box; border: 3px solid #d9a528; }
  .sra-wall { display: grid; align-content: start; } .sra-tile-pic.sra-wall img { position: static; aspect-ratio: 1; height: auto; object-fit: cover; transform: none; filter: none; }
  .sra-tile-pic div { position: absolute; left: 0; bottom: 0; padding: 5px 8px; background: #0e141bb8; color: #bbcddd; }
  /* Steam's feature list beside a game's box art; its values, like the cards above. */
  .sra-features { grid-area: features; grid-row-end: 2 span; display: flex; flex-direction: column; padding: 4px 10px 0 4px; }
  .sra-features > div { display: flex; align-items: center; gap: 5px; height: 24px; color: #919191; font-size: 13px; white-space: nowrap; }
  .sra-features span { display: flex; justify-content: center; align-items: center; width: 32px; color: #fff; opacity: 0.5; } .sra-features svg { width: 18px; height: 18px; }
  .sra-features img { box-sizing: border-box; width: 32px; height: 32px; padding: 6px 0; }
  /* Leaderboards: Steam's dark panels, its blue for you, RetroAchievements' gold, silver and bronze for the top three. */
  .sra-lb-kind { display: inline-flex; flex: none; width: 32px; height: 32px; border-radius: 3px; align-items: center; justify-content: center; background: rgba(103, 193, 245, 0.12); color: #67c1f5; }
  .sra-lb-kind svg { width: 18px; height: 18px; }
  .sra-lb-kind.sra-lb-score { background: rgba(229, 177, 67, 0.12); color: #e5b143; }
  .sra-lb-kind.sra-lb-kind-big { width: 48px; height: 48px; } .sra-lb-kind-big svg { width: 26px; height: 26px; }
  .sra-lb-body { display: flex; flex-direction: column; gap: 10px; }
  .sra-lb-summary { display: flex; justify-content: space-between; align-items: baseline; gap: 12px; flex-wrap: wrap; font-size: 13px; color: #8b929b; }
  .sra-lb-summary strong, .sra-lb-summary-main { color: #c6d4df; font-weight: 500; } .sra-lb-summary strong { color: #fff; }
  .sra-lb-accent { color: #67c1f5; }
  .sra-lb-rows { display: flex; flex-direction: column; gap: 2px; }
  .sra-lb-row { display: flex; align-items: center; gap: 12px; padding: 8px 10px; border-radius: 3px; background: rgba(255, 255, 255, 0.03); cursor: pointer; transition: background 120ms ease, transform 120ms ease; }
  .sra-lb-row:not([role="button"]) { cursor: default; }
  .sra-lb-row[role="button"]:hover, .sra-lb-row[role="button"]:focus-visible { background: rgba(255, 255, 255, 0.09); outline: none; }
  .sra-lb-row[role="button"]:active { transform: scale(0.995); }
  .sra-lb-row-main { flex: 1; min-width: 0; }
  .sra-lb-row-title { color: #fff; font-size: 13px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .sra-lb-row-sub { color: #8b929b; font-size: 12px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .sra-lb-row-side { flex: none; text-align: right; max-width: 45%; }
  .sra-lb-rank { color: #67c1f5; font-weight: 700; font-size: 15px; font-variant-numeric: tabular-nums; }
  .sra-lb-rank.sra-lb-big { font-size: 28px; line-height: 1.1; }
  .sra-lb-record { color: #c6d4df; font-size: 14px; font-variant-numeric: tabular-nums; }
  .sra-lb-card { display: flex; flex-direction: column; gap: 6px; width: 220px; flex: none; padding: 12px; margin: 4px; border-radius: 4px; background: rgba(255, 255, 255, 0.05); box-sizing: border-box; }
  .sra-lb-card.sra-lb-ranked { background: linear-gradient(135deg, rgba(26, 159, 255, 0.18), rgba(255, 255, 255, 0.04)); }
  .sra-lb-card-head { display: flex; justify-content: space-between; align-items: center; }
  .sra-lb-card:focus { outline: 2px solid rgba(255, 255, 255, 0.8); outline-offset: 0; }
  .sra-dialog.sra-lb-dialog { width: min(1120px, 95vw); height: min(820px, 88vh); max-height: none; }
  .sra-lb-dialog-title { display: flex; align-items: center; gap: 12px; min-width: 0; flex: 1; } .sra-lb-dialog-title img { width: 36px; height: 36px; border-radius: 3px; flex: none; }
  .sra-lb-dialog-title > div { min-width: 0; flex: 1; }
  .sra-lb-dialog-title .sra-muted { font-size: 12px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .sra-lb-layout { flex: 1; min-height: 0; display: grid; grid-template-columns: minmax(210px, clamp(210px, 29%, 310px)) minmax(0, 1fr); }
  .sra-lb-side { display: flex; flex-direction: column; min-width: 0; min-height: 0; border-right: 1px solid rgba(255, 255, 255, 0.08); background: rgba(0, 0, 0, 0.15); }
  .sra-lb-side-top { display: flex; flex-direction: column; gap: 8px; padding: 12px; }
  .sra-lb-tabs { display: flex; gap: 4px; }
  .sra-lb-tab { flex: 1; display: flex; justify-content: center; gap: 6px; padding: 6px 8px; border: 0; border-radius: 2px; background: rgba(255, 255, 255, 0.05); color: #8b929b; font: inherit; font-size: 12px; cursor: pointer; }
  .sra-lb-tab:hover { color: #fff; } .sra-lb-tab.sra-lb-on { background: rgba(26, 159, 255, 0.25); color: #fff; }
  .sra-lb-count { opacity: 0.7; font-variant-numeric: tabular-nums; }
  .sra-lb-list { flex: 1; overflow: auto; padding: 0 8px 12px; outline: none; }
  .sra-lb-group { padding: 12px 6px 6px; font-size: 11px; letter-spacing: 1px; text-transform: uppercase; color: #8b929b; }
  .sra-lb-item { display: flex; align-items: center; gap: 10px; padding: 8px; border-radius: 3px; cursor: pointer; border-left: 2px solid transparent; }
  .sra-lb-item:hover { background: rgba(255, 255, 255, 0.06); }
  .sra-lb-item.sra-lb-on { background: rgba(26, 159, 255, 0.16); border-left-color: #1a9fff; }
  .sra-lb-list:focus-visible .sra-lb-on { outline: 1px solid rgba(255, 255, 255, 0.5); }
  .sra-lb-empty { padding: 24px 12px; text-align: center; }
  .sra-lb-main { overflow: auto; padding: 20px 24px 24px; display: flex; flex-direction: column; gap: 16px; min-width: 0; }
  .sra-lb-head { display: flex; flex-wrap: wrap; gap: 10px 16px; align-items: flex-start; }
  .sra-lb-head > .sra-link { flex: none; }
  .sra-lb-head-main { flex: 1; min-width: 0; }
  .sra-lb-title { color: #fff; font-size: 20px; font-weight: 500; overflow-wrap: anywhere; }
  .sra-lb-desc { color: #c6d4df; margin-top: 2px; overflow-wrap: anywhere; }
  .sra-lb-meta { display: flex; gap: 8px; flex-wrap: wrap; margin-top: 8px; }
  .sra-lb-meta span { padding: 2px 8px; border-radius: 10px; background: rgba(255, 255, 255, 0.07); color: #8b929b; font-size: 11px; }
  .sra-lb-you-card { display: flex; flex-wrap: wrap; align-items: center; gap: 12px 16px; padding: 14px 16px; border-radius: 4px; background: linear-gradient(120deg, rgba(26, 159, 255, 0.22), rgba(26, 159, 255, 0.04) 70%); border: 1px solid rgba(26, 159, 255, 0.3); }
  .sra-lb-you-card.sra-lb-none { background: rgba(255, 255, 255, 0.04); border-color: rgba(255, 255, 255, 0.08); }
  .sra-lb-you-card .sra-lb-avatar { border-radius: 50%; box-shadow: 0 0 0 2px #1a9fff; flex: none; }
  .sra-lb-you-main { flex: 1 1 140px; min-width: 0; }
  .sra-lb-you-label { color: #8b929b; font-size: 11px; letter-spacing: 1px; text-transform: uppercase; }
  .sra-lb-you-score { color: #fff; font-size: 24px; font-weight: 600; font-variant-numeric: tabular-nums; overflow-wrap: anywhere; }
  .sra-lb-you-rank { text-align: right; min-width: 110px; max-width: 100%; }
  .sra-lb-you-card > .sra-btn { flex: none; }
  .sra-lb-meter { height: 4px; margin-top: 6px; border-radius: 2px; background: rgba(255, 255, 255, 0.1); overflow: hidden; }
  .sra-lb-meter div { height: 100%; background: linear-gradient(90deg, #1465cf, #1a9fff); border-radius: 2px; animation: sra-lb-grow 600ms cubic-bezier(0.2, 0.8, 0.2, 1); transform-origin: left; }
  @keyframes sra-lb-grow { from { transform: scaleX(0); } }
  .sra-lb-podium { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1.15fr) minmax(0, 1fr); gap: 12px; align-items: end; }
  .sra-lb-step { display: flex; flex-direction: column; align-items: center; gap: 6px; padding: 14px 8px 12px; border-radius: 4px 4px 2px 2px; background: rgba(255, 255, 255, 0.04); position: relative; min-width: 0;
    --medal: #c0c8d0; border-top: 3px solid var(--medal); animation: sra-lb-rise 420ms cubic-bezier(0.2, 0.8, 0.2, 1) both; }
  .sra-lb-step.sra-lb-top1 { --medal: #e5b143; padding-top: 22px; background: linear-gradient(180deg, rgba(229, 177, 67, 0.14), rgba(255, 255, 255, 0.03)); animation-delay: 60ms; }
  .sra-lb-step.sra-lb-top3 { --medal: #cd8a4f; animation-delay: 120ms; }
  @keyframes sra-lb-rise { from { opacity: 0; transform: translateY(8px); } }
  .sra-lb-step .sra-lb-avatar { border-radius: 50%; box-shadow: 0 0 0 2px var(--medal); }
  .sra-lb-step.sra-lb-me .sra-lb-avatar { box-shadow: 0 0 0 2px var(--medal), 0 0 0 4px #1a9fff; }
  .sra-lb-medal { position: absolute; top: 6px; left: 8px; width: 20px; height: 20px; border-radius: 50%; background: var(--medal); color: #1b2838; font-weight: 700; font-size: 12px; line-height: 20px; text-align: center; }
  .sra-lb-step-user { color: #fff; max-width: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .sra-lb-step-score { color: var(--medal); font-weight: 600; font-variant-numeric: tabular-nums; max-width: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .sra-lb-thead, .sra-lb-tr { display: grid; grid-template-columns: 76px minmax(0, 1fr) minmax(80px, auto) 110px; gap: 12px; align-items: center; padding: 0 12px; }
  .sra-lb-thead { color: #8b929b; font-size: 11px; letter-spacing: 1px; text-transform: uppercase; padding-bottom: 6px; border-bottom: 1px solid rgba(255, 255, 255, 0.08); margin-bottom: -12px; position: sticky; top: -20px; background: #1b2838; z-index: 1; padding-top: 8px; }
  .sra-lb-table { display: flex; flex-direction: column; }
  .sra-lb-tr { min-height: 40px; border-radius: 2px; font-variant-numeric: tabular-nums; }
  .sra-lb-tr:nth-child(odd) { background: rgba(255, 255, 255, 0.025); }
  .sra-lb-tr:hover { background: rgba(255, 255, 255, 0.07); }
  .sra-lb-td-rank { color: #8b929b; font-weight: 600; }
  .sra-lb-top1 .sra-lb-td-rank { color: #e5b143; } .sra-lb-top2 .sra-lb-td-rank { color: #c0c8d0; } .sra-lb-top3 .sra-lb-td-rank { color: #cd8a4f; }
  .sra-lb-td-user { display: flex; align-items: center; gap: 10px; min-width: 0; color: #fff; }
  .sra-lb-td-user span:first-of-type { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .sra-lb-td-user .sra-lb-avatar { border-radius: 50%; flex: none; }
  .sra-lb-td-score { color: #fff; text-align: right; white-space: nowrap; }
  .sra-lb-td-date { color: #8b929b; font-size: 12px; text-align: right; white-space: nowrap; }
  .sra-lb-tr.sra-lb-me { background: rgba(26, 159, 255, 0.2); box-shadow: inset 3px 0 0 #1a9fff; }
  .sra-lb-tr.sra-lb-me .sra-lb-td-rank { color: #67c1f5; }
  .sra-lb-you { flex: none; padding: 0 6px; border-radius: 2px; background: #1a9fff; color: #fff; font-size: 10px; font-weight: 700; letter-spacing: 0.5px; text-transform: uppercase; line-height: 16px; }
  .sra-lb-flash { animation: sra-lb-flash 1.2s ease-out; }
  @keyframes sra-lb-flash { 0%, 30% { background: rgba(26, 159, 255, 0.55); } }
  .sra-lb-gap { padding: 10px; text-align: center; color: #8b929b; font-size: 12px; letter-spacing: 2px; }
  .sra-lb-gap::before, .sra-lb-gap::after { content: " ⋯ "; }
  .sra-lb-loading { padding: 24px; text-align: center; display: flex; flex-direction: column; align-items: center; gap: 10px; }
  .sra-lb-strip { display: flex; flex-direction: column; gap: 12px; margin: 8px 0 24px; padding: 16px; border-radius: 4px; background: rgba(14, 20, 27, 0.72); backdrop-filter: blur(8px); font-family: "Motiva Sans", Arial, sans-serif; }
  .sra-lb-strip-head { display: flex; align-items: baseline; gap: 16px; flex-wrap: wrap; }
  .sra-lb-strip-title { color: #fff; font-size: 16px; font-weight: 600; letter-spacing: 1px; text-transform: uppercase; }
  .sra-lb-strip-head .sra-lb-summary { flex: 1; }
  .sra-lb-strip .sra-lb-card { transition: transform 120ms ease, background 120ms ease; }
  .sra-lb-strip .sra-lb-card:focus { transform: scale(1.04); background: rgba(26, 159, 255, 0.28); outline: 2px solid #fff; }
  .sra-lb-detail { display: flex; flex-direction: column; gap: 10px; padding: 14px 16px; border-radius: 4px; background: rgba(255, 255, 255, 0.04); min-height: 96px; }
  .sra-lb-detail-head { display: flex; gap: 16px; align-items: flex-start; }
  .sra-lb-detail-title { font-size: 18px; white-space: normal; }
  .sra-lb-detail .sra-lb-row-sub { white-space: normal; }
  .sra-lb-next { color: #c6d4df; font-size: 14px; font-variant-numeric: tabular-nums; }
  .sra-lb-next .sra-lb-you-label { margin-right: 6px; color: #67c1f5; }
  .sra-lb-standing { display: flex; flex-direction: column; gap: 8px; animation: sra-lb-rise 240ms ease both; }
  /* Steam leaves two 16px gaps above and one below. Keep 24px each way, including room for the carousel's focus ring. */
  .sra-views { display: flex; flex-wrap: wrap; gap: 8px; margin: -8px 0 8px; }
  .sra-view { display: block; flex: none; width: 36px; height: 36px; padding: 0; border: 0; border-radius: 2px; background: #0e141b; cursor: pointer; }
  .sra-views-pad { display: block; margin: -14px 0 2px; }
  .sra-views-pad .sra-view { width: 46px; height: 46px; margin: 6px 10px 6px 0; }
  .sra-view-icon, .sra-view:empty::before { display: block; width: 100%; height: 100%; border-radius: inherit; object-fit: cover; opacity: var(--sra-view-opacity, 0.45); }
  .sra-view:empty::before { content: ""; background: #224c70 url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'%3E%3Cpath fill='%23fff' d='M12 2 1 8l11 6 11-6z'/%3E%3Cpath fill='none' stroke='%2367c1f5' stroke-width='2' d='m2 12 10 5.5L22 12M2 16l10 5.5L22 16'/%3E%3C/svg%3E") center / 66% no-repeat; }
  .sra-view:hover { --sra-view-opacity: 0.75; }
  .sra-view.sra-view-on { --sra-view-opacity: 1; }
  .sra-view-title { margin-bottom: -12px; color: #fff; font-family: "Motiva Sans", Arial, sans-serif; font-size: 18px; font-weight: 700; line-height: 24px; overflow-wrap: anywhere; }
  .sra-view-title:empty { display: none; }
  .sra-views-pad + .sra-view-title { margin: 0; }
  .sra-views:first-child { margin-top: 6px; } .sra-views-pad:first-child { margin-top: 0; }  /* at the top of a column that scrolls, which would cut them off */
  .sra-view:focus-visible, .sra-views-pad .sra-view:focus { outline: 3px solid #fff; outline-offset: 2px; box-shadow: 0 0 0 6px #0e141b; }
  @media (max-width: 760px) {
    .sra-lb-layout { display: flex; flex-direction: column; }
    .sra-lb-side { flex: 0 0 auto; max-height: 40%; min-height: 124px; border-right: 0; border-bottom: 1px solid rgba(255, 255, 255, 0.08); }
    .sra-lb-side-top { flex-direction: row; align-items: center; padding: 8px 10px; gap: 8px; }
    .sra-lb-side-top .sra-input { flex: 1; min-width: 110px; }
    .sra-lb-tabs { flex: none; }
    .sra-lb-main { flex: 1; min-height: 0; padding: 14px 16px 18px; gap: 12px; }
    .sra-lb-thead { top: -14px; }
    .sra-lb-thead, .sra-lb-tr { grid-template-columns: 60px minmax(0, 1fr) auto; }
    .sra-lb-td-date, .sra-lb-thead > :last-child { display: none; }
    .sra-lb-you-card { padding: 10px 12px; }
    .sra-lb-you-score { font-size: 20px; }
  }
  @media (prefers-reduced-motion: reduce) { .sra-lb-step, .sra-lb-meter div, .sra-lb-flash { animation: none; } .sra-lb-row { transition: none; } }
  `;

  const el = (doc, tag, props = {}, ...children) => {
    const n = doc.createElement(tag);
    for (const [k, v] of Object.entries(props)) {
      if (k === "class") n.className = v;
      else if (k.startsWith("on")) n.addEventListener(k.slice(2), safe(v));
      else if (v !== undefined && v !== null) n.setAttribute(k, v);
    }
    for (const c of children.flat()) if (c !== null && c !== undefined && c !== false) n.append(typeof c === "string" ? doc.createTextNode(c) : c);
    n.setAttribute("data-sra", "");
    return n;
  };

  const ensureStyle = (doc) => {
    if (doc.querySelector("style[data-sra]")) return;
    const s = doc.createElement("style");
    s.setAttribute("data-sra", "");
    s.textContent = cssText();
    doc.head.append(s);
  };

  // ---------------------------------------------------------------- panel (built from Steam's own classes: docs/steam-internals.md Q13)
  let current = null;        // { appid, shortcut, payload, nodes }
  const pages = new Map();   // appid → its last `current`: a game seen before is drawn from here at once, and refreshed behind it
  let hoverCard = null;
  const c = (mod, ...keys) => keys.map((k) => mod[k] ?? "").join(" ");
  const K = {
    section: () => steamUI.classes("SectionHeader", "PadLeft", "LabelText"),
    details: () => steamUI.classes("AppDetailsSectionContainer", "AppDetailsSectionHasLabel", "RightColumnSection"),
    ach: () => steamUI.classes("RightAchievementSection", "UnachievedSection"),
    icon: () => steamUI.classes("AchievementIconWrapper", "Icon"),
    button: () => steamUI.classes("AppDetailsButton", "BottomRight"),
    hover: () => steamUI.classes("HoverPositionOuter", "HoverPosition"),
    hoverBg: () => steamUI.classes("AppDetailsHover", "BlurContainer"),
    notice: () => steamUI.classes("OfflineButton", "InnerContainer", "Body"),
    bar: () => steamUI.classes("CompletedCallout", "Unlocked", "Dimmed"),
    award: () => steamUI.classes("GroupAchievementRibbon", "CompletionAward"),
    // Steam's design-system atoms, which take their values from inline CSS variables.
    flex: () => steamUI.classes("Flex", "Direction", "Gap"),
    grid: () => steamUI.classes("Grid", "Columns", "Areas"),
    box: () => steamUI.classes("Width", "MinHeight", "ZIndex"),
    text: () => steamUI.classes("Text", "TextSize-2", "Truncate"),
  };
  const steamButton = "DialogButton _DialogLayout Secondary Focusable";
  // Local and community achievement providers. Adding a new provider means adding one entry here
  // instead of wiring separate Maps, Sets, and reset branches across the script.
  const isPS3 = (p) => p?.provider === "rpcs3";
  const isRecomp = (p) => p?.provider === "recomp";
  const isSaga = (p) => p?.provider === "saga";
  const isLocal = (p) => Boolean(p?.provider);
  const isCommunity = (p) => Boolean(p?.provider) && !isPS3(p) && !isRecomp(p);
  const hasTrophies = (p) => (isPS3(p) && !steamStyle) || (isRecomp(p) && recompTrophies && !!p.achievements?.some((r) => r.grade));
  const PROVIDERS = {
    rpcs3: { pageKey: "ps3", hasPlaytime: false, refresh: () => loadTrophyIcons().catch((e) => log("error", `trophy icons: ${e?.message ?? e}`)) },
    recomp: { pageKey: "recomp", hasPlaytime: true },
    saga: { pageKey: null, hasPlaytime: false },
  };
  const localGames = new Map(), providerGen = new Map();
  const providerGames = (name) => {
    let set = localGames.get(name);
    if (!set) localGames.set(name, set = new Set());
    return set;
  };
  const genOf = (name) => providerGen.get(name) ?? 0;
  const bumpGen = (name) => { providerGen.set(name, genOf(name) + 1); };
  const snapshotGens = () => new Map(providerGen);
  const genUnchanged = (name, snap) => !name || genOf(name) === (snap.get(name) ?? 0);
  const ps3Games = providerGames("rpcs3"), recompGames = providerGames("recomp");
  const showGrade = (r) => !!r?.grade && (r.localID?.startsWith("recomp:") ? recompTrophies : !steamStyle);
  const trophy = (doc, item, extra = "") => {
    const grade = typeof item === "string" ? item : showGrade(item) && item.grade;
    return grade && el(doc, "span", { class: `sra-trophy sra-trophy-${grade.toLowerCase()}${extra}`, role: "img", "aria-label": `${grade} trophy` });
  };
  const rowKey = (r) => r.localID ?? r.id;
  const mode = (r) => r?.localID?.startsWith("saga:") ? null : r?.grade && !r.localID?.startsWith("recomp:") ? r.group : r?.unlocked && r.hardcore !== undefined ? (r.localID?.startsWith("recomp:") ? (r.hardcore ? "Ranked" : "Casual") : (r.hardcore ? "Hardcore" : "Softcore")) : null;
  // Gold is Steam's sign for an unlock under 10% of players have, not RetroAchievements' for hardcore. Unknown shares get none.
  const rare = (r) => !!r?.unlocked && r.rarity != null && r.rarity < 10;
  // An icon as Steam draws it: with the light rays behind it when it's rare, standing still, as a set can have dozens.
  const iconIn = (doc, r, I) => [rare(r) && I.Glow && el(doc, "div", { class: c(I, "Glow") }, el(doc, "div", { class: c(I, "GlowMask") }, el(doc, "div", { class: c(I, "GlowRays") }))),
    r.hidden ? el(doc, "div", { class: "sra-hidden" }, "?") : el(doc, "img", { class: c(I, "Icon"), src: r.badgeURL, alt: "" })];
  const rareIn = (r, I) => rare(r) ? ` sra-rare ${c(I, "Paused")}` : "";
  const missableTag = (doc, r) => r?.missable && el(doc, "span", { class: "sra-missable" }, "Missable");
  // Icon rows have no room for the word: a mark on the icon, and the hover card or focused card says it.
  const missableMark = (doc, r) => r?.missable && el(doc, "span", { class: "sra-missable-mark", role: "img", "aria-label": "Missable" }, "!");
  const progOf = (r) => !r?.unlocked && r?.progress?.target > 1 ? r.progress : null;
  const progressRow = (doc, row) => {
    const pr = progOf(row);
    return pr && el(doc, "div", { class: "sra-progress" },
      el(doc, "div", { class: "sra-progress-bar" }, el(doc, "div", { style: `width: ${Math.max(0, Math.min(100, (pr.value / pr.target) * 100))}%` })),
      el(doc, "span", { class: "sra-muted" }, `${num(pr.value)} / ${num(pr.target)}`));
  };
  const achievementURL = (r) => r.localID ? null : `https://retroachievements.org/achievement/${r.id}`;
  const isHTTPS = (url) => typeof url === "string" && /^https:\/\//i.test(url);
  // Big Picture (and the Deck's Game Mode) gets Steam's own browser: a desktop browser opened by the app wouldn't show there.
  const openRA = safe((url) => {
    if (!isHTTPS(url)) return;
    return current?.bpm ? SteamClient.URL.ExecuteSteamURL(`steam://openurl/${url}`) : call("openURL", { url });
  });

  // The game's own set, then its subsets. Only the game's own counts toward its totals and its trophy: that alone is 100%.
  // Whether two answers show the same. A PS3 game's are compared without the pictures, which the quick answer (`bare`) doesn't have.
  const pictures = new Set(["badgeURL", "colour", "lockedURL", "iconURL"]);
  const same = (a, b) => {
    const text = (p) => JSON.stringify(p, isLocal(p) ? (k, v) => pictures.has(k) ? undefined : v : undefined);
    return !!a && !a.bare && text(a) === text(b);
  };
  const setsOf = (p) => [p, ...(p.subsets ?? []).filter((sp) => sp.state === "matched")];
  const earnedIn = (sp) => (sp.achievements ?? []).filter((r) => r.unlocked).length;
  const percent = (n, of) => !of ? 0 : n === of ? 100 : Math.min(99, Math.round(n * 100 / of));
  // Steam's own achievements page (View My Achievements), which draws what feedSteam gave it.
  const openPage = safe((viewKey = null) => {
    if (!current) return;
    hideCard();
    const key = typeof viewKey === "string" ? viewKey : null;
    selectView(current.appid, key, !!key);
    const path = `/library/app/${current.appid}/achievements/my/individual`;
    current.bpm ? SteamUIStore.Navigate(path) : MainWindowBrowserManager.m_history.push(path);
  });

  const showCard = (doc, target, row) => {
    hideCard();
    const A = K.ach(), I = K.icon(), H = K.hover(), B = K.hoverBg();
    const points = row.hidden ? null : row.localID?.startsWith("saga:") ? String(row.points) + "G" : row.grade ? mode(row) : [`${row.points} points`, mode(row)].filter(Boolean).join(" · ");
    // As on Steam's own card.
    const date = row.unlockedAt && "Unlocked on " + new Date(row.unlockedAt * 1000).toLocaleDateString(window.LocalizationManager?.GetPreferredLocales?.(),
      { year: "numeric", month: "short", day: "numeric", hour: "numeric", minute: "numeric" });
    const pos = el(doc, "div", { class: c(H, "HoverPosition", "Ready") },
      el(doc, "div", {}, el(doc, "div", { class: c(B, "AppDetailsHover") + " " + c(A, "Hover") + (row.unlocked ? " " + c(A, "Achieved") : "") },
        el(doc, "div", { class: c(B, "Background") }, el(doc, "div", { class: c(B, "BlurContainer") }, !row.hidden && el(doc, "img", { src: row.badgeURL, alt: "" }))),
        el(doc, "div", { class: c(A, "TopSection") },
          el(doc, "div", { class: c(I, "AchievementIconWrapper") + " " + c(A, "TopSectionAchievementIcon", "Icon") + rareIn(row, I) }, iconIn(doc, row, I)),
          el(doc, "div", { class: c(A, "TextSection") }, el(doc, "div", { class: c(A, "Name") }, row.title), el(doc, "div", { class: c(A, "Desc") }, missableTag(doc, row), trophy(doc, row), row.description), progressRow(doc, row))),
        (date || points || row.rarityText) && el(doc, "div", { class: c(A, "Unlocked") }, date && el(doc, "div", {}, date),
          points && el(doc, "div", {}, points), row.rarityText && el(doc, "div", {}, row.rarityText)))));
    hoverCard = el(doc, "div", { class: c(H, "HoverPositionOuter"), popover: "manual" }, pos);
    doc.body.append(hoverCard);
    try { hoverCard.showPopover(); } catch (_) {}   // top layer, above Steam's own stacking contexts
    hoverCard.style.display = "block";
    const r = target.getBoundingClientRect(), { width: w, height: h } = pos.getBoundingClientRect(), win = doc.defaultView;
    pos.style.left = `${Math.max(8, Math.min(r.left, win.innerWidth - (w || 320) - 8))}px`;
    pos.style.top = `${r.bottom + 8 + h > win.innerHeight ? Math.max(8, r.top - 8 - h) : r.bottom + 8}px`;  // above when there's no room below
  };
  const hideCard = () => { hoverCard?.remove(); hoverCard = null; };

  // Big Picture's controller navigation only reaches elements registered in Steam's focus tree (what its own Focusable component does):
  // a node under the nearest registered ancestor, then the element. A failure just leaves the items mouse/touch-only.
  let navCleanups = [];
  const FLOW_COLUMN = 1, FLOW_ROW = 2, FLOW_GEOMETRIC = 6;  // Steam's layout enum: NONE, COLUMN, ROW, ...
  const BTN = { OK: 1, CANCEL: 2, SECONDARY: 3, BUMPER_LEFT: 5, BUMPER_RIGHT: 6, DIR_UP: 9, DIR_DOWN: 10, DIR_LEFT: 11, DIR_RIGHT: 12 };  // Steam's gamepad buttons
  const handled = (e) => { e.stopPropagation(); e.preventDefault(); };  // how Steam's own handlers claim a button
  // Each .sra-carousel is a row (left/right) and each .sra-column a column (up/down) of .sra-item, and .sra-mosaic a grid where the nearest one is next; returns the items' nodes in order.
  const navNodeFor = (doc, root) => {
    const context = FocusNavController.m_rgAllContexts.find((x) => x.m_rootWindow === doc.defaultView);
    const deepest = (node) => node.m_rgChildren.reduce((best, ch) => deepest(ch) ?? best, node.m_element?.contains(root) ? node : null);
    let parent = null;
    for (const tree of context?.m_rgGamepadNavigationTrees ?? []) parent = deepest(tree.m_Root) ?? parent;
    return parent;
  };
  const registerNav = (doc, root, cleanups = navCleanups, actions = { [BTN.OK]: hasTrophies(current?.payload) ? "View My Trophies" : "View My Achievements" }) => {
    try {
      const parent = navNodeFor(doc, root);
      if (!parent) return [];
      const add = (under, element, props) => {
        const node = under.Tree.CreateNode(under, undefined);
        node.SetProperties(props);
        const raw = under.Tree.RegisterNavigationItem(node, element);
        let removed = false;
        const unregister = () => { if (!removed) { removed = true; raw?.(); } };
        cleanups.push(unregister);
        element.sraUnregister = unregister;
        return node;
      };
      return [...root.querySelectorAll(".sra-carousel, .sra-column, .sra-mosaic")].flatMap((group) => {
        // A group: focus goes to its items, not to it.
        const groupNode = add(parent, group, { focusable: false, layout: group.classList.contains("sra-carousel") ? FLOW_ROW : group.classList.contains("sra-mosaic") ? FLOW_GEOMETRIC : FLOW_COLUMN });
        return [...group.querySelectorAll(".sra-item")].map((item) => {
          // Steam delivers its gamepad buttons to the element as DOM events (what Focusable's onOKButton listens for).
          item.addEventListener("vgp_onok", (e) => { handled(e); item.click(); });
          // X (□ on PlayStation) opens the item's RetroAchievements page, when it has one.
          if (item.sraURL) item.addEventListener("vgp_onbuttondown", (e) => { if (e.detail?.button === BTN.SECONDARY) { handled(e); openRA(item.sraURL); } });
          return (item.sraNode = add(groupNode, item, { focusable: true,
            actionDescriptionMap: { ...actions, ...item.sraActions, ...(item.sraURL && { [BTN.SECONDARY]: isRecomp(current?.payload) ? "View on RecompLauncher" : "View on RetroAchievements" }) } }));
        });
      });
    } catch (e) { log("error", `controller focus unavailable: ${e?.message ?? e}`); return []; }
  };
  const takeFocus = (node) => { try { node?.BTakeFocus(); } catch (_) {} };

  const removePanel = () => {
    navCleanups.reverse().forEach((fn) => { try { fn(); } catch (_) {} });  // children before their group
    navCleanups = [];
    hideCard();
    const doc = steamUI.doc();
    doc?.querySelectorAll("[data-sra-panel]").forEach((n) => n.remove());
    doc?.querySelectorAll("[data-sra-hid]").forEach((n) => { n.style.display = ""; n.removeAttribute("data-sra-hid"); });
  };

  // A Steam library section: uppercase heading over a panel.
  const section = (doc, title, containerKeys, ...content) => {
    const S = K.section(), D = K.details();
    return el(doc, "div", { class: c(D, "AppDetailsSection") + " Panel", "data-sra-panel": "" },
      el(doc, "h2", { class: c(S, "SectionHeader", "PadLeft") + " sra-h2" }, el(doc, "div", { class: c(S, "Label") }, el(doc, "div", { class: c(S, "LabelText") }, title))),
      el(doc, "div", { class: c(D, "AppDetailsSectionContainer", ...containerKeys) + " Panel" }, ...content));
  };

  const iconOf = (doc, row, extra = "") => el(doc, "div", { class: c(K.icon(), "AchievementIconWrapper") + " " + extra + " sra-stat" + rareIn(row, K.icon()),
      onmouseenter: (e) => showCard(doc, e.currentTarget, row), onmouseleave: hideCard, onclick: row.localID ? openPage : () => openRA(achievementURL(row)) },
    ...iconIn(doc, row, K.icon()), missableMark(doc, row));

  // Steam's icon row: as many icons as fit on one line, the rest as a "+ N" tile (filled in once it's on screen and has a width).
  const ICON = 48, ICON_GAP = 4;  // Steam's --icon-size here, and --spacing-1
  const iconGrid = (doc) => el(doc, "div", { class: c(K.grid(), "Columns", "Rows", "Gap", "Grid") + " " + c(K.ach(), "IconRow") + " sra-iconrow",
    style: `--grid-columns: repeat(auto-fill, var(--icon-size)); --grid-rows: repeat(1, var(--icon-size)); --grid-gap: var(--spacing-1); --icon-size: ${ICON}px;` });
  const iconRow = (doc, rows) => {
    const X = K.box(), F = K.flex(), T = K.text(), row = iconGrid(doc);
    const more = (n) => el(doc, "div", { class: c(X, "Width", "Height", "FlexShrink", "Border", "BorderColor", "TextAlign") + " " + c(F, "Direction", "Justify", "Flex") + " sra-stat", onclick: openPage,
        style: "--width: var(--icon-size); --height: var(--icon-size); --flex-shrink: 0; --border-color: var(--color-dull-9); --text-align: center; --direction: column; --justify: space-around;" },
      el(doc, "span", { class: c(T, "TextWeight", "TextSize-4", "Text"), style: "--text-weight: var(--font-weight-heavy); --text-color: var(--color-text-body-title);" }, `+ ${n}`));
    row.sraFit = () => {
      const fit = Math.max(1, Math.floor((row.clientWidth + ICON_GAP) / (ICON + ICON_GAP)));
      row.replaceChildren(...(rows.length > fit ? [...rows.slice(0, fit - 1).map((r) => iconOf(doc, r)), more(rows.length - fit + 1)] : rows.map((r) => iconOf(doc, r))));
    };
    return row;
  };

  // One icon per subset (RetroAchievements lists each as its own game). Matched subsets open on Steam's achievements
  // page already switched to that set; unmatched or empty ones still open on RetroAchievements.
  const subsetName = (sp) => /\[Subset - ([^\]]+)\]/.exec(sp.game?.title ?? "")?.[1] ?? sp.game?.title ?? "Subset";
  // Recomp bonus sets share the base game's id, so localID distinguishes them.
  const setKey = (sp) => String(sp.game?.localID ?? sp.game?.id ?? "");
  const subsetViewKey = (sp) => `set:${setKey(sp)}`;
  const hasSet = (sp) => sp?.state === "matched" && !!sp.achievements?.length;
  const setViews = (p, appid) => {
    if (!p || p.state !== "matched" || isPS3(p) || isCommunity(p)) return [];
    const subs = (p.subsets ?? []).filter(hasSet);
    if (!subs.length) return [];
    const app = appStore.GetAppOverviewByAppID(appid);
    const view = (key, label, icon, set) => ({ key, label, icon, raURL: set.game?.raURL || "", set, earned: earnedIn(set), total: set.achievements.length });
    return [view("default", "Base Game", p.game?.iconURL || (app && appStore.GetIconURLForApp?.(app)) || "", p),  // a recomp has no icon of its own
      ...subs.map((sp) => view(subsetViewKey(sp), subsetName(sp), sp.game?.iconURL || "", sp))];
  };
  const subsetRow = (doc, p) => {
    const I = K.icon(), row = iconGrid(doc);
    row.append(...p.subsets.map((sp) => el(doc, "div", { class: c(I, "AchievementIconWrapper") + " sra-stat",
        title: hasSet(sp) ? `${subsetName(sp)}: ${earnedIn(sp)} of ${sp.achievements.length}` : subsetName(sp),
        onclick: () => hasSet(sp) ? openPage(subsetViewKey(sp)) : sp.game?.raURL && openRA(sp.game.raURL) },
      el(doc, "img", { class: c(I, "Icon"), src: sp.game?.iconURL ?? "", alt: "" }))));
    return row;
  };

  // Steam's "set complete" trophy.
  const AWARD_SVG = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 24" fill="none"><defs><linearGradient id="sra-award" x1="7.8579" y1="14.3641" x2="7.8579" y2="25.1901" gradientUnits="userSpaceOnUse"><stop offset="0.168269" stop-color="#1A9FFF"></stop><stop offset="1" stop-color="#1465CF"></stop></linearGradient></defs><g><path fill-rule="evenodd" clip-rule="evenodd" fill="url(#sra-award)" d="M13.48 23.2439V23.8926H2.23582V23.2439H13.48ZM12.637 22.3516H3.07869V23.2439H12.637V22.3516ZM9.24241 21.1553H11.0107L13.0475 16.1082H11.3176L9.24241 17.4056L9.24348 21.1553L9.24241 21.1553Z"></path><path fill="url(#sra-award)" d="M6.47385 21.1553H4.70556L2.66825 16.1082H4.80856L6.47385 17.4056V21.1553Z"></path><path fill-rule="evenodd" clip-rule="evenodd" fill="#1A9FFF" d="M10.0846 2.33648H13.3393V5.59121L15.5688 7.89135L13.3393 10.1915V13.4462H10.0846L7.78442 15.6758L5.48428 13.4462H2.22955V10.1915L0 7.89135L2.22955 5.59121V2.33648H5.48428L7.78442 0.106934L10.0846 2.33648ZM9.06155 4.80929C8.45205 4.55683 7.78095 4.49061 7.1339 4.61924C6.48675 4.74797 5.89221 5.066 5.42563 5.53257C4.95906 5.99914 4.64104 6.59368 4.51231 7.24084C4.38367 7.88789 4.4499 8.55898 4.70236 9.16848C4.95484 9.77777 5.38229 10.2985 5.93062 10.665C6.47925 11.0316 7.12458 11.2275 7.78442 11.2275C8.2228 11.2285 8.65743 11.1429 9.06263 10.9756C9.46772 10.8083 9.83546 10.5622 10.1454 10.2523C10.4553 9.94239 10.7013 9.57465 10.8686 9.16957C11.036 8.76436 11.1216 8.32974 11.1206 7.89135C11.1206 7.23152 10.9246 6.58619 10.558 6.03756C10.1916 5.48922 9.67084 5.06177 9.06155 4.80929Z"></path></g></svg>';

  // "You've unlocked 3/35 (9%)" over Steam's progress bar, and a trophy once the game's own set is complete.
  const progressHighlight = (doc, p) => {
    const A = K.ach(), D = K.details(), F = K.flex(), X = K.box(), W = K.award(), s = p.summary;
    const total = s ? p.achievements.length : 0, earned = s ? earnedIn(p) : 0, complete = total > 0 && earned === total;
    // A PS3 game finished to 100%, or with its Platinum earned, shows that instead.
    const platinum = hasTrophies(p) && (complete || p.achievements.some((r) => r.grade === "Platinum" && r.unlocked));
    const award = () => { const n = el(doc, "span", { class: c(W, "CompletionAward"), style: "--shine-index: 0;" }); n.innerHTML = AWARD_SVG; return n; };
    return el(doc, "div", { class: c(D, "Highlight") + " " + c(A, "HighlightDiv") + (hasTrophies(p) ? " sra-ps3" : "") },
      el(doc, "div", { class: c(A, "UnlockedLabel") }, s ? [el(doc, "span", {}, hasTrophies(p) ? `${earned}/${total} trophies` : `You've unlocked ${earned === total ? "all achievements! " : ""}${earned}/${total}`), " ",
        el(doc, "span", { class: c(A, "UnlockedLabelPercent") }, `(${hasTrophies(p) ? s.percent : percent(earned, total)}%)`), s.awardText && ` · ${s.awardText}`] : el(doc, "span", {}, p.message)),
      s && el(doc, "div", { class: c(A, "ProgressRow") },
        platinum ? trophy(doc, "Platinum", " sra-award") : complete && el(doc, "div", { class: c(F, "Direction", "Align", "Gap", "Flex"), style: "--direction: row; --align: center; --gap: var(--spacing-0);" },
          el(doc, "span", { class: c(W, "CompletionAwardStack"), style: "--award-base: 32px;" }, award())),
        el(doc, "div", { class: c(A, "ProgressBar") }, el(doc, "div", { class: c(X, "Height", "Radius-lg", "Background", "Overflow") + " " + c(K.grid(), "Columns", "Grid"),
            style: `--height: 10px; --background: var(--color-dull-1); --overflow: hidden; --grid-columns: ${earned}fr ${total - earned}fr;` },
          el(doc, "div", { class: c(K.bar(), "Unlocked") }), el(doc, "div", {})))));
  };

  const achievementsSection = (doc, p) => {
    const A = K.ach(), D = K.details(), s = p.summary;
    const unlocked = p.achievements.filter((r) => r.unlocked), locked = p.achievements.filter((r) => !r.unlocked);
    const labelled = (label, row, divider) => el(doc, "div", { class: c(A, "UnachievedSection") + (divider ? " " + c(A, "ShowDivider") : "") }, el(doc, "div", { class: c(A, "Label") }, label), row);
    const rows = [];
    if (unlocked.length) {
      const r = unlocked[0];  // most recent first (PanelBuilder sorts)
      rows.push(el(doc, "div", { class: c(A, "Featured", "RightAchievementSection") + " Panel" }, iconOf(doc, r, c(A, "Icon")),
        el(doc, "div", { class: c(A, "TextSection") }, el(doc, "div", { class: c(A, "Name") }, r.title), el(doc, "div", { class: c(A, "Desc") }, r.grade ? [trophy(doc, r), describe(r)] : r.description))));
    }
    if (unlocked.length > 1) rows.push(iconRow(doc, unlocked.slice(1)));
    if (locked.length) rows.push(labelled(hasTrophies(p) ? "Locked Trophies" : "Locked Achievements", iconRow(doc, locked), unlocked.length > 0));
    if (p.subsets?.length) rows.push(labelled("Subsets", subsetRow(doc, p), unlocked.length > 0 || locked.length > 0));
    const body = s && el(doc, "div", { class: c(D, "Body") }, isCommunity(p) && p.notice && el(doc, "div", { class: "sra-notice" }, p.notice), rows,
      el(doc, "button", { class: c(K.button(), "AppDetailsButton", "BottomRight") + " " + steamButton, onclick: openPage }, hasTrophies(p) ? "View My Trophies" : "View My Achievements"));
    return section(doc, hasTrophies(p) ? "Trophies" : isPS3(p) || isCommunity(p) ? "Achievements" : isRecomp(p) ? "Recomp Achievements" : "RetroAchievements", ["AppDetailsSectionHasLabel", "RightColumnSection"], progressHighlight(doc, p), body);
  };


  const pointsText = (p) => [p.summary.pointsText, p.summary.hardcoreText].filter(Boolean).join(" · ");

  // Desktop: the (i) button beside settings, controller and favourite, opening the game-details panel under the play bar, like a Steam game's.
  const INFO_SVG = '<svg xmlns="http://www.w3.org/2000/svg" class="SVGIcon_Button SVGIcon_Information" width="256px" height="256px" viewBox="0 0 256 256"><polyline class="I" points="86.883,110.957 152.894,110.957 152.894,181.406 177.117,181.406 177.117,202.485 86.883,202.485 86.883,181.775 109.441,181.775 109.441,130.372 86.883,130.372 "></polyline><circle class="I" cx="128.47" cy="67.607" r="25.517"></circle><circle fill="none" stroke="#000000" stroke-width="14" stroke-miterlimit="10" cx="128" cy="128" r="116.833"></circle></svg>';
  const gameInfo = (doc, p) => {
    const B = steamUI.classes("GameStatsSection", "MiniAchievements", "AchievementProgressRow");
    const G = steamUI.classes("AppGameInfoContainer", "AppDetailsCollapsed"), N = steamUI.classes("AssociationList", "GameDescription", "Portrait");
    const IM = steamUI.classes("GreyBackground", "Visibility", "Visible");
    if (!B.AppButtonsContainer || !G.AppGameInfoContainer || !N.Portrait) return [];
    const play = [...doc.querySelectorAll(sel(B.Container))].find((n) => n.matches(sel(B.InPage)));
    const bars = [...doc.querySelectorAll(sel(B.AppButtonsContainer))];  // the in-page play bar and its sticky copy
    if (!play || !bars.length) return [];
    const g = p.game;
    // The shortcut's own portrait capsule (jpg or png), else the game's icon or Steam's icon for the shortcut.
    const overview = appStore.GetAppOverviewByAppID(current.appid);
    const art = [...(appStore.GetCustomVerticalCapsuleURLs?.(overview) ?? []), g.iconURL || appStore.GetIconURLForApp?.(overview)].filter(Boolean);
    let at = 0;
    const img = el(doc, "img", { class: c(IM, "Image", "Visibility", "Visible"), src: art[0], alt: "", onerror: () => { if (++at < art.length) img.src = art[at]; else img.remove(); } });
    const row = (label, value) => el(doc, "div", { class: c(N, "AssociationList") }, el(doc, "div", { class: c(N, "Label") }, `${label}:`),
      el(doc, "div", { class: c(N, "Association") }, el(doc, "span", { class: c(N, "Name") }, value)));
    const panel = el(doc, "div", { "data-sra-panel": "" }, el(doc, "div", { class: c(N, "Container") }, el(doc, "div", { class: c(N, "InnerContainer") },
      art.length > 0 && el(doc, "div", { class: c(N, "Portrait") }, el(doc, "div", { class: c(IM, "Container", "GreyBackground") + " " + c(N, "PortraitImage", "BoxArt") }, img)),
      el(doc, "div", { class: c(N, "Description", "SectionContainer") + " sra-info" },
        p.notice && el(doc, "div", { class: "sra-notice" }, p.notice),
        el(doc, "div", { class: "sra-actions" },
          !isPS3(p) && g.raURL && el(doc, "button", { class: "sra-link", onclick: () => call("openURL", { url: g.raURL }) }, isRecomp(p) ? "View on RecompLauncher" : "View on RetroAchievements"),
          !isLocal(p) && !library.games.has(current.appid) && el(doc, "button", { class: "sra-link", onclick: () => openChooser(p.consoleId) }, "Wrong game?"),
          !current.bpm && !library.games.has(current.appid) && el(doc, "button", { class: "sra-link", onclick: () => openArtwork(current.appid, appStore.GetAppOverviewByAppID(current.appid)?.display_name) }, "Choose artwork")),
        p.updatedText && el(doc, "div", { class: "sra-muted" }, p.updatedText)),
      el(doc, "div", { class: c(N, "Stats", "SectionContainer") }, g.details.map((d) => row(d.label, d.value)), p.summary && !isPS3(p) && !hasTrophies(p) && row("Points", pointsText(p)),
        isRecomp(p) && current.recomp?.about?.version && row("Version", current.recomp.about.version),
        isRecomp(p) && current.recomp?.about?.name && row("Port", current.recomp.about.name)))));
    const buttons = bars.map((bar) => {
      const b = el(doc, "div", { class: c(B, "MenuButton") + " Focusable", "data-sra-panel": "", onclick: () => toggle(!current.infoOpen) });
      b.innerHTML = `<div class="${c(B, "DotDotDot")}">${INFO_SVG}</div>`;
      bar.insertBefore(b, bar.querySelector(sel(B.FavoriteButton)));
      return b;
    });
    const toggle = (open) => {
      current.infoOpen = open;
      panel.className = c(G, "AppGameInfoContainer", open ? "AppDetailsExpanded" : "AppDetailsCollapsed", "Glassy");
      panel.style.height = open ? `${panel.firstElementChild.offsetHeight}px` : "0px";
      for (const b of buttons) { b.classList.toggle((B.MenuActive ?? "sra-active").split(" ")[0], open); b.title = open ? "Hide game details" : "Show game details"; }
    };
    play.after(panel);
    toggle(!!current.infoOpen);  // stays open across re-renders of the same page
    return [panel, ...buttons];
  };

  const sel = (cls) => "." + CSS.escape((cls ?? "").split(" ")[0]);

  // Signing in and choosing the game happen on the desktop library page; Big Picture only says so.
  const messageSection = (doc, p) => section(doc, hasTrophies(p) ? "Trophies" : current?.bpm || isPS3(p) || isCommunity(p) ? "Achievements" : isRecomp(p) ? "Recomp Achievements" : "RetroAchievements", ["AppDetailsSectionHasLabel", "RightColumnSection"],
    el(doc, "div", { class: c(K.details(), "Body") + " sra-message" },
      el(doc, "div", {}, current?.bpm && (p.state === "signedOut" || p.state === "notMatched") ? `${p.message} Do this on the desktop library page.` : p.message),
      !current?.bpm && p.state === "signedOut" && el(doc, "button", { class: steamButton, onclick: () => openSettings(null, "account") }, "Sign In"),
      !current?.bpm && p.state === "notMatched" && el(doc, "button", { class: steamButton, onclick: () => openChooser(p.consoleId) }, "Choose game"),
      !current?.bpm && p.state === "error" && el(doc, "button", { class: steamButton, onclick: () => load(current.appid, "getPanel") }, "Try Again"),
      !current?.bpm && !library.games.has(current?.appid) && el(doc, "button", { class: "sra-link", onclick: () => openArtwork(current.appid, appStore.GetAppOverviewByAppID(current.appid)?.display_name) }, "Choose artwork")));

  // Whether an element is still the page being left. The desktop makes a new one per game; Big Picture keeps it, and only React knows whose it is.
  const isLeaving = (host) => {
    if (host !== current.leaving) return false;
    let fiber = host[Object.keys(host).find((k) => k.startsWith("__reactFiber"))];
    const appid = (props) => props?.overview?.appid ?? props?.appid;
    while (fiber && !appid(fiber.memoizedProps)) fiber = fiber.return;
    return appid(fiber?.memoizedProps) !== current.appid;
  };
  // Steam can draw the column our section goes in before the play bar and the feed's column.
  const pageDrawn = (doc) => !!(steamUI.findClass(doc, "LeftColumn") && steamUI.findClass(doc, "AppButtonsContainer"));

  const render = (payload) => {
    const doc = steamUI.doc();
    if (!doc || !current) return;
    current.payload = payload;
    feedSteam(current.appid, payload);
    if (payload.game && !isLocal(payload)) ensureLeaderboards(payload);
    const refocus = current.bpm && current.tab === bpmTab(doc) ? [...doc.querySelectorAll("[data-sra-panel] .sra-item")].indexOf(doc.activeElement) : -1;
    const focusKey = doc.activeElement?.sraKey ?? doc.activeElement?.sraURL;  // what it shows: entries that arrive later move its place
    removePanel();
    current.nodes = [];
    if (payload.state === "hidden") return;
    const host = steamUI.panelHost(doc, current.bpm);
    if (!host || isLeaving(host)) return;
    // Only now is the selected tab this page's, which decides what these ask for.
    if (isPS3(payload)) ensurePS3(); else if (isRecomp(payload)) ensureRecomp(); else if (payload.game && !isLocal(payload)) ensureCommunity(payload);
    ensureStyle(doc);
    if (current.bpm) {
      // Like a Steam game: unlocks in the ACTIVITY feed, the achievements section under YOUR STUFF, other players under COMMUNITY, details and links under GAME INFO.
      const tab = bpmTab(doc), p = payload, S = steamUI.classes("SeekTarget", "SpotlightLeftColumn").SeekTarget;
      if (isCommunity(p)) { current.tab = tab; return; } // Steam renders its own tabs for regular library games.
      const nodes = (tab === 0 ? [p.game ? activitySection(doc, p) : messageSection(doc, p)]
        : tab === 1 ? [p.summary ? bpmStuff(doc, p) : messageSection(doc, p), boardSets(p).length && bpmLeaderboards(doc, boardSets(p), p)]
        : tab === 2 ? [p.game ? bpmCommunity(doc, p) : messageSection(doc, p)]
        : tab === 3 ? [p.game && gameLinks(p).length > 0 && bpmLinks(doc, p)] : []).filter(Boolean);
      // GAME INFO: under the game's box art, where a Steam game has its links.
      ((S && host.querySelector(sel(S))) ?? host)[tab === 3 ? "append" : "prepend"](...nodes);
      current.nodes.push(...nodes, ...(tab === 3 && p.game ? bpmInfo(host, p) : []));
      current.tab = tab;
      const items = nodes.flatMap((n) => registerNav(doc, n, navCleanups, n.querySelector(".sra-lb-card") ? (isRecomp(p) ? {} : { [BTN.OK]: "View Leaderboard" }) : undefined));
      if (refocus >= 0) takeFocus((focusKey && items.find((n) => focusKey === (n.m_element?.sraKey ?? n.m_element?.sraURL))) || items[refocus]);  // the update rebuilt the item that had focus
      return;
    }

    // A local game whose files can't be read is still known: the message, with its Try Again.
    const p = payload, main = p.game && !(isLocal(p) && p.state === "error") ? achievementsSection(doc, p) : messageSection(doc, p);
    host.prepend(main);
    current.nodes.push(main);
    const sets = boardSets(p);
    if (p.game && sets.length && !(isLocal(p) && p.state === "error")) { const lb = leaderboardsSection(doc, sets, p); main.after(lb); current.nodes.push(lb); }
    main.querySelectorAll(".sra-iconrow").forEach((w) => w.sraFit?.());  // the subset row shows every icon
    current.partial = !!p.game && !pageDrawn(doc);
    if (isCommunity(p)) {
      // The seeded Steam app can also draw a second achievements card.
      // Keep its store links, game info and native activity. Add only the local unlocks.
      const highlight = K.ach().HighlightDiv;
      if (highlight) {
        main.setAttribute("data-sra-community", "");
        main.append(el(doc, "style", {}, `[data-sra-community] ~ * [role="region"]:has(${sel(highlight)}) { display: none; }`));
      }
      if (activity.mine && p.achievements?.some((r) => r.unlockedDay)) {
        const feed = steamUI.findClass(doc, "ActivityFeedContainer");
        const firstDay = feed && steamUI.findClass(feed, "AppActivityDay");
        const inner = feed && steamUI.findClass(feed, "InnerContainer");
        if (firstDay || inner) {
          const days = activitySection(doc, p).querySelectorAll(sel(steamUI.classes("AppActivityDay", "EventHeadline").AppActivityDay));
          for (const day of days) day.setAttribute("data-sra-panel", "");
          if (firstDay) firstDay.before(...days); else inner.append(...days);
          current.nodes.push(...days);
        }
      }
      return;
    }
    const left = p.game && steamUI.findClass(doc, "LeftColumn");
    if (left) {
      const notice = K.notice().Body && left.querySelector("." + CSS.escape(K.notice().Body.split(" ")[0]));
      const box = notice?.closest("." + CSS.escape(c(K.details(), "AppDetailsSection").split(" ")[0]));
      if (box) { box.style.display = "none"; box.setAttribute("data-sra-hid", ""); }
      const activity = activitySection(doc, p);
      left.prepend(activity);
      current.nodes.push(activity);
    }
    if (p.game) { const info = gameInfo(doc, p); current.nodes.push(...info, ...linkBar(doc, p, info[0])); }
  };

  // ---------------------------------------------------------------- Big Picture (Steam's own game-page markup: docs/steam-internals.md Q14)
  // Selected tab of Big Picture's game page (0 ACTIVITY, 1 YOUR STUFF, ...); the achievements page's own tabs don't count.
  const bpmTab = (doc) => {
    const T = steamUI.classes("GamepadTabbedPage", "TabRow", "TabTitle");
    if (!T.Tab || !T.Selected) return 0;
    const tabs = [...doc.querySelectorAll(sel(T.Tab))].filter((t) => !t.hasAttribute("data-sra") && t.querySelector(sel(T.TabTitle)));
    return Math.max(0, tabs.findIndex((t) => t.classList.contains(T.Selected.split(" ")[0])));
  };

  // A row of items that scrolls sideways (Steam's BoxCarousel, with the inline styles Steam gives it).
  const carousel = (doc, items, extraClass = "") => {
    const C = steamUI.classes("BoxCarousel", "BoxCarouselContents", "ListElement");
    return el(doc, "div", { style: "margin: 0 -10px" }, el(doc, "div", { class: "Panel sra-carousel" },
      el(doc, "div", { class: c(steamUI.classes("FocusRingRoot", "FocusRing"), "FocusRingRoot") }),
      el(doc, "div", { class: c(C, "BoxCarousel") + " " + extraClass },
        el(doc, "div", { class: c(C, "BoxCarouselContents"), style: "padding: 0 10px; scroll-padding: 0 10px" },
          el(doc, "div", { class: c(C, "ListElement"), role: "list", style: "display: contents" }, items.map((i) => el(doc, "div", { role: "listitem", style: "display: contents" }, i)))))));
  };

  // The focused icon opens into a card with its name, description and rarity, like Steam's; one per carousel.
  const detail = (item) => {
    const A = K.ach(), r = item.sraRow;
    for (const n of item.closest(".sra-carousel").querySelectorAll(".sra-item")) { n.classList.remove(...c(A, "Detailed").split(" ").filter(Boolean)); n.querySelector(".sra-card")?.remove(); }
    item.classList.add(...c(A, "Detailed").split(" ").filter(Boolean));
    item.append(el(item.ownerDocument, "div", { class: c(A, "AchivementCarouselItemDetails") + " sra-card" }, el(item.ownerDocument, "div", { class: c(A, "Name") }, r.title),
      el(item.ownerDocument, "div", { class: c(A, "Description") }, missableTag(item.ownerDocument, r), trophy(item.ownerDocument, r), r.description), progressRow(item.ownerDocument, r), el(item.ownerDocument, "div", { class: c(A, "Achieved") }, [mode(r), r.rarityText].filter(Boolean).join(" · "))));
  };
  const carouselItem = (doc, r, open, big, url) => {
    const A = K.ach(), I = K.icon();
    const item = el(doc, "div", { class: c(A, "AchievementCarouselItem") + " Panel Focusable sra-item", role: "button", tabindex: "0", "aria-label": r.title, onclick: open,
        onfocus: () => { detail(item); item.scrollIntoView({ block: "nearest", inline: "nearest" }); } },
      el(doc, "div", { class: c(A, r.unlocked ? "Achieved" : "NotAchieved") + " Panel" }, el(doc, "div", { class: c(A, "AchievementHoverContainer") + " Panel" },
        el(doc, "div", { class: c(I, "AchievementIconWrapper") + " " + c(A, "Icon", "CarouselIcon", ...(big ? ["Prioritized"] : [])) + rareIn(r, I) }, iconIn(doc, r, I)), missableMark(doc, r))));
    item.sraRow = r;
    item.sraURL = url;
    return item;
  };

  // YOUR STUFF: Steam's Achievements section; unlocked icons, then locked, then one icon per subset. A opens the achievements page.
  const bpmStuff = (doc, p) => {
    const A = K.ach(), D = K.details(), open = openPage;
    const unlocked = p.achievements.filter((r) => r.unlocked), locked = p.achievements.filter((r) => !r.unlocked);
    const label = (text) => el(doc, "h3", { class: c(A, "LockedAchievementsLabel") + " sra-h2" }, text);
    const parts = [];
    if (unlocked.length) parts.push(carousel(doc, unlocked.map((r) => carouselItem(doc, r, open, true, achievementURL(r)))));
    if (locked.length) parts.push(label(hasTrophies(p) ? "Locked Trophies" : "Locked Achievements"), carousel(doc, locked.map((r) => carouselItem(doc, r, open, false, achievementURL(r)))));
    if (p.subsets?.length) parts.push(label("Subsets"), carousel(doc, p.subsets.map((sp) => carouselItem(doc, { title: subsetName(sp), description: sp.game?.title ?? "",
      badgeURL: sp.game?.iconURL, unlocked: true, rarityText: sp.summary?.text ?? sp.message }, () => hasSet(sp) ? open(subsetViewKey(sp)) : sp.game?.raURL && openRA(sp.game.raURL), true, sp.game?.raURL))));
    const first = parts[0]?.querySelector(".sra-item");
    if (first) detail(first);  // the most recent unlock, before anything has focus
    return section(doc, hasTrophies(p) ? "Trophies" : "Achievements", ["AppDetailsSectionHasLabel", "RightColumnSection"], progressHighlight(doc, p),
      el(doc, "div", { class: c(D, "Body") + " " + c(A, "BodyStopJiggle", "BasicAppDetailsAchievementsSectionBody") },
        p.notice && el(doc, "div", { class: "sra-notice" }, p.notice), parts, p.updatedText && el(doc, "div", { class: "sra-muted" }, p.updatedText)));
  };

  // ---------------------------------------------------------------- activity feed
  // What the feed may show, picked in the settings (or, in Big Picture, from the menu under the feed). It starts with the user
  // and the game; other players, comments and site news are there to switch on.
  const ACTIVITY_KEY = "sra-activity";
  const ACTIVITY_PARTS = [
    ["mine", "Your achievements", "What you unlock, and the games you beat or master."],
    ["scores", "Your leaderboard scores", "Your best score on each of the game's leaderboards."],
    ["game", "Game news", "New achievement sets, achievements added later, and the game's release. For PS3 games, how well RPCS3 runs them. For RecompLauncher games, the project's updates."],
    ["masters", "Players who mastered the game", "The latest three."],
    ["comments", "Comments", "The latest three from the game's page. They can contain spoilers."],
    ["news", "RetroAchievements news", "The latest three posts from the site, on every game."],
  ];
  const FRIENDS_PART = ["friends", "Your achievements in the Friends tab", "On Big Picture's home, next to what you and your friends do in Steam. Only you see them there, on this device."];
  const activity = { mine: true, scores: true, game: true, masters: false, comments: false, news: false, friends: true, ...stored(ACTIVITY_KEY) };
  const setActivity = (part, on) => {
    activity[part] = on;
    saveSetting(ACTIVITY_KEY, JSON.stringify(activity));
    if (part === "friends") syncFriends(); else if (current?.payload) render(current.payload);
  };

  // Other players and site news: once per game page, and again when another part is switched on. The feed never waits for them.
  // Big Picture has a tab for the players, which is always filled: they're asked for when it's first opened, whatever the switches say.
  const ensureCommunity = (p) => {
    if (current.community?.gameId !== p.game.id) current.community = null;  // "Wrong game?" picked another one
    const tab = current.bpm && (current.community?.tab || bpmTab(steamUI.doc()) === 2), players = (part) => current.bpm ? tab : activity[part];
    const want = { masters: players("masters"), comments: players("comments"), news: activity.news }, key = `${p.game.id}:${JSON.stringify(want)}`;
    if (current.community?.key === key || !Object.values(want).includes(true)) return;
    const page = current, community = page.community = { key, tab, gameId: p.game.id, data: page.community?.data };
    call("activity", { gameId: p.game.id, ...want }, 60000).then(safe((data) => {
      if (current !== page || page.community !== community) return;
      const unchanged = JSON.stringify(data) === JSON.stringify(community.data);
      community.data = data;
      if (unchanged) return;
      if (page.payload) render(page.payload);
    }), (e) => log("error", `activity: ${e?.message ?? e}`));
  };

  // PS3 games: how well RPCS3 runs the game, its forum and wiki pages, and its pictures. What this computer knows shows at once; rpcs3.net is
  // asked at most once a week, and the pictures are read when Big Picture's COMMUNITY tab is first opened. The page never waits for either.
  const ensurePS3 = () => {
    const { shortcut } = current;
    if (!shortcut) return;
    const state = current.ps3 ??= { pictures: [] };
    const redraw = () => { if (current?.ps3 === state && current.payload) render(current.payload); };
    const failed = (e) => log("error", `ps3: ${e?.message ?? e}`);
    if (!state.asked) {
      state.asked = true;
      const ask = async (fetch) => {
        const about = await call("ps3About", { shortcut, fetch }, 60000), same = JSON.stringify({ ...about, stale: 0 }) === JSON.stringify({ ...state.about, stale: 0 });
        state.about = about;
        if (!same) redraw();
        if (about.stale && !fetch) await ask(true);
      };
      ask(false).catch(failed);
    }
    if (current.bpm && !state.looked && bpmTab(steamUI.doc()) === 2) {
      state.looked = true;
      (async () => {
        for (let index = 0; index < 5; index++) state.pictures.push(await call("ps3Picture", { shortcut, index }, 60000));
        if (state.pictures.some(Boolean)) redraw();
      })().catch(failed);
    }
  };
  // RecompLauncher games: the project's GitHub page, updates, install history, and pictures. What this computer knows shows at once;
  // GitHub is asked again when stale. The page never waits for it.
  const ensureRecomp = () => {
    const page = current, { shortcut } = page;
    if (!shortcut) return;
    const state = page.recomp ??= {};
    const redraw = () => { if (current === page && page.recomp === state && page.payload) render(page.payload); };
    const key = (x) => JSON.stringify(x ? { ...x, stale: 0 } : null);
    if (!state.asked) {
      state.asked = true;
      const ask = async (fetch) => {
        const about = await call("recompAbout", { shortcut, fetch }, 60000);
        if (current !== page || page.recomp !== state) return;
        const unchanged = key(about) === key(state.about);
        state.about = about;
        if (!unchanged) redraw();
        if (about?.stale && !fetch) await ask(true);
      };
      ask(false).catch((e) => log("error", `recomp: ${e?.message ?? e}`));
    }
  };
  const RPCS3_STATUS = {
    Playable: "The game can be finished, at a good speed and without serious glitches.",
    Ingame: "The game starts, but can't be finished, or has serious glitches or a low speed.",
    Intro: "The game shows a picture, but doesn't get past its menus.",
    Loadable: "The game shows a black screen.",
    Nothing: "The game doesn't start yet.",
  };

  const RA = "https://retroachievements.org";
  const NEWS_SVG = '<svg viewBox="0 0 36 36" fill="currentColor" aria-hidden="true"><path fill-rule="evenodd" d="M7 7h18v4h4v15a3 3 0 0 1-3 3H10a3 3 0 0 1-3-3zm3 4v4h12v-4zm0 6.5v2h12v-2zm0 4.5v2h8v-2zm15-8V26a1 1 0 0 0 2 0V14z"/></svg>';
  const GUIDE_SVG = '<svg viewBox="0 0 36 36" fill="currentColor" aria-hidden="true"><path d="M17 11.2C14.6 9.3 11 8.5 6 8.5v17c5 0 8.6.8 11 2.7zM19 11.2c2.4-1.9 6-2.7 11-2.7v17c-5 0-8.6.8-11 2.7z"/></svg>';
  const TALK_SVG = '<svg viewBox="0 0 36 36" fill="currentColor" aria-hidden="true"><path fill-rule="evenodd" d="M9 7h18a3 3 0 0 1 3 3v12a3 3 0 0 1-3 3H17l-6 5v-5H9a3 3 0 0 1-3-3V10a3 3 0 0 1 3-3zm2 5v2h14v-2zm0 5v2h9v-2z"/></svg>';
  // Something in the feed or the links that opens a page. Big Picture's controller focuses it; the desktop uses the mouse or Tab.
  const okHint = (url) => isPS3(current.payload) ? "View on RPCS3's Site"
    : isRecomp(current.payload) ? (/^https?:\/\/(?:www\.)?github\.com(?:\/|$)/i.test(url ?? "") ? "View on GitHub" : "View on RecompLauncher")
    : "View on RetroAchievements";
  const pressable = (doc, className, open, key, ...children) => {
    const bpm = current.bpm;
    return Object.assign(el(doc, "div", { class: `${className} Panel${bpm ? " Focusable sra-item" : ""}`, role: "link", tabindex: "0", onclick: open,
      ...(bpm ? { onfocus: (e) => e.currentTarget.scrollIntoView({ block: "nearest", inline: "nearest" }) } : { onkeydown: (e) => { if (e.key === "Enter") open(); } }) }, ...children),
    { sraKey: key, sraActions: { [BTN.OK]: okHint(key) } });
  };

  // Steam's activity feed, day by day, newest first: Big Picture's ACTIVITY tab or the desktop page's left column. The markup is Steam's
  // for what people did (each a focusable carousel in Big Picture, a plain grid on the desktop); the news cards are drawn like Steam's.
  const activitySection = (doc, p) => {
    const ACT = steamUI.classes("AppActivityDay", "EventHeadline"), F = steamUI.classes("ActivityFeedContainer", "Rollup", "FetchMoreContainer");
    const AV = steamUI.classes("avatarHolder", "avatarStatus", "avatarFrame"), N = steamUI.classes("playerName", "statusAndName");
    const A = K.ach(), I = K.icon(), persona = window.friendStore?.m_FriendsUIFriendStore?.self?.persona, bpm = current.bpm;
    const me = { name: persona?.m_strPlayerName ?? "You", avatar: persona?.avatar_url_full, state: "online" };
    const them = (x) => ({ name: x.user, avatar: x.avatarURL, state: "offline" });
    const inColumn = (node) => bpm ? el(doc, "div", { class: "sra-column" }, node) : node;

    // Big Picture: A opens the achievements page and X the achievement's web page; a desktop click opens the web page.
    const item = (r, url, open) => Object.assign(el(doc, "div", { class: c(ACT, "PrimaryAchievement") + " " + c(A, "Achieved", "Featured") + (bpm ? " Panel Focusable sra-item" : " Panel sra-stat"),
        tabindex: bpm ? "0" : undefined, onclick: (bpm || isLocal(p)) && open ? open : () => openRA(url), onfocus: (e) => e.currentTarget.scrollIntoView({ block: "nearest", inline: "nearest" }) },
      el(doc, "div", { class: c(A, "AchievementHoverContainer") + " Panel" }, el(doc, "div", { class: c(I, "AchievementIconWrapper") + " " + c(A, "Icon") + rareIn(r, I) }, r.badgeURL && iconIn(doc, r, I))),
      el(doc, "div", { class: c(A, "TextSection") }, el(doc, "div", { class: c(A, "Name") }, r.title), el(doc, "div", { class: c(A, "Desc") }, r.grade ? [trophy(doc, r), describe(r)] : r.description))),
    open ? { sraURL: url } : { sraKey: url, sraActions: { [BTN.OK]: isRecomp(p) ? "View on RecompLauncher" : "View on RetroAchievements" } });
    const items = (nodes) => bpm ? carousel(doc, nodes, c(ACT, "ActivityAchievementUnlocked"))
      : el(doc, "div", { class: c(ACT, "ActivityAchievementUnlocked") + " Panel", style: "grid-template-columns: repeat(auto-fit, [col-start] minmax(49%, 260px) [col-end])" },
        nodes.map((n) => el(doc, "div", { role: "listitem", style: "display: contents" }, n)));
    const did = (who, what, ...body) => el(doc, "div", { class: c(ACT, "Event", "NoCommentSupport") + " Panel" },
      el(doc, "div", { class: c(ACT, "EventHeadline") + " Panel" },
        el(doc, "div", { class: c(ACT, "EventActorAvatar") + " Panel" }, el(doc, "div", { class: c(AV, "avatarHolder") + ` avatarHolder no-drag FillArea ${who.state}` },
          el(doc, "div", { class: c(AV, "avatarStatus") + " avatarStatus right" }), who.avatar && el(doc, "img", { class: c(AV, "avatar") + " avatar", src: who.avatar, alt: "" }))),
        el(doc, "span", { class: c(ACT, "SpanEvent") }, el(doc, "span", { class: c(ACT, "ActorName") + ` ${who.state}` }, el(doc, "span", { class: c(N, "playerName") }, who.name)), " ", el(doc, "span", {}, what))),
      body.length > 0 && el(doc, "div", { class: c(ACT, "EventBody") }, ...body));

    const label = { set: "Major Update", added: "Regular Update", release: "Game Release" };
    const news = (sp, n) => {
      const subset = sp !== p && subsetName(sp), major = !subset && n.kind !== "added";
      const pictures = n.kind === "added" ? n.badgeURLs : subset ? [sp.game.iconURL] : n.imageURL ? [n.imageURL] : [];
      return inColumn(pressable(doc, `sra-news${major ? " sra-major" : ""} sra-${n.kind}`, () => openRA(sp.game.raURL), `${n.kind}:${sp.game.id}:${n.at}`, el(doc, "div", { class: "sra-news-in" },
        major && pictures[0] && el(doc, "img", { class: "sra-news-blur", src: pictures[0], alt: "" }),
        pictures.length > 0 && el(doc, "div", { class: "sra-news-pic" + (major ? "" : " sra-news-badges") }, pictures.map((src) => el(doc, "img", { src, alt: "" }))),
        el(doc, "div", { class: "sra-news-main" }, el(doc, "div", { class: "sra-news-kind" }, subset && n.kind === "set" ? label.added : label[n.kind]),
          el(doc, "div", { class: "sra-news-title" }, !subset ? n.title : n.kind === "set" ? `New subset: ${subset}` : `${n.title} in ${subset}`),
          el(doc, "div", { class: "sra-news-text" }, n.text)))));
    };
    const newsIcon = () => { const icon = el(doc, "div", { class: "sra-news-icon" }); icon.innerHTML = NEWS_SVG; return icon; };
    const linkCard = (card, url) => {
      if (url) card.sraActions = { [BTN.OK]: okHint(url) };
      else { card.removeAttribute("role"); if (!bpm) card.removeAttribute("tabindex"); card.sraActions = { [BTN.OK]: null }; card.classList.add("sra-still"); }
      return inColumn(card);
    };
    const post = (n, kind = "RetroAchievements News") => {
      const card = pressable(doc, "sra-news", () => n.url && openRA(n.url), `news:${n.url ?? n.title}`, el(doc, "div", { class: "sra-news-in" }, newsIcon(), el(doc, "div", { class: "sra-news-main" },
        el(doc, "div", { class: "sra-news-kind" }, kind), el(doc, "div", { class: "sra-news-title" }, n.title), n.text && el(doc, "div", { class: "sra-news-text" }, n.text))));
      return linkCard(card, n.url);
    };
    const recompUpdate = (u, image) => {
      const kind = u.version ? `Update ${u.version}` : "Update";
      if (!image) return post(u, kind);
      const drop = () => {
        if (!picBox.parentElement) return;
        blur.remove();
        picBox.remove();
        card.classList.remove("sra-major", "sra-update");
        inner.prepend(newsIcon());
      };
      const blur = el(doc, "img", { class: "sra-news-blur", src: image, alt: "", onerror: drop });
      const picBox = el(doc, "div", { class: "sra-news-pic" }, el(doc, "img", { src: image, alt: "", onerror: drop }));
      const inner = el(doc, "div", { class: "sra-news-in" }, blur, picBox, el(doc, "div", { class: "sra-news-main" },
        el(doc, "div", { class: "sra-news-kind" }, kind), el(doc, "div", { class: "sra-news-title" }, u.title), u.text && el(doc, "div", { class: "sra-news-text" }, u.text)));
      const card = pressable(doc, "sra-news sra-major sra-update", () => u.url && openRA(u.url), `news:${u.url ?? u.version ?? u.at}`, inner);
      return linkCard(card, u.url);
    };
    const score = (b) => {
      const icon = el(doc, "span", { style: "display: contents" });
      icon.innerHTML = b.kind === "time" ? LB_TIME_SVG : LB_SCORE_SVG;
      const body = [icon, el(doc, "div", {}, el(doc, "strong", {}, b.title), [b.mine.rank && `Rank ${rankText(b.mine.rank)}`, b.description].filter(Boolean).join(" · ")), el(doc, "div", { class: "sra-feed-score" }, b.mine.score)];
      const still = isRecomp(p) && !b.url;  // nothing to open, but the controller has to reach it
      const row = pressable(doc, "sra-feed-row" + (still ? " sra-still" : ""), () => { if (!still) isRecomp(p) || bpm ? openRA(b.url) : openLeaderboards(b.id); }, `board:${b.id}`, ...body);
      if (still) { row.removeAttribute("role"); if (!bpm) row.removeAttribute("tabindex"); row.sraActions = { [BTN.OK]: null }; }
      return row;
    };

    // Everything that happened: when (Unix seconds), its day heading, and how to draw it.
    const events = [], add = (x, draw) => events.push({ at: x.at, day: x.day, draw });
    const byDay = (rows, day) => rows.reduce((days, r) => { const last = days.at(-1); last && day(last[0]) === day(r) ? last.push(r) : days.push([r]); return days; }, []);
    const all = p.achievements.length, everyOne = `Unlocked all ${all} achievements`;
    if (activity.mine) {
      const w = p.award;
      if (w) {
        const full = w.kind === "mastered" || w.kind === "completed";
        add(w, () => did(me, `${full ? w.kind : "beat"} this game`, items([item({ title: p.game.title, badgeURL: p.game.iconURL, description: full ? everyOne : p.summary?.awardText ?? "Beaten" }, p.game.raURL)])));
      }
      const unlocked = setsOf(p).flatMap((sp) => sp.achievements.filter((r) => r.unlocked && (!isLocal(p) || r.unlockedDay))).sort((x, y) => (y.unlockedAt ?? 0) - (x.unlockedAt ?? 0));
      for (const rows of byDay(unlocked, (r) => r.unlockedDay)) add({ at: rows[0].unlockedAt, day: rows[0].unlockedDay }, () => did(me, hasTrophies(p) ? (rows.length === 1 ? "earned a trophy" : `earned ${rows.length} trophies`) : "achieved", items(rows.map((r) => item(r, achievementURL(r), openPage)))));
    }
    if (activity.scores) {
      const mine = allBoards(boardSets(p)).filter((b) => b.mineAt).sort((x, y) => y.mineAt - x.mineAt);
      for (const rows of byDay(mine, (b) => b.mineDay)) add({ at: rows[0].mineAt, day: rows[0].mineDay }, () => did(me, rows.length > 1 ? `set ${rows.length} leaderboard scores` : "set a leaderboard score", el(doc, "div", { class: "sra-column" }, rows.map(score))));
    }
    if (activity.game) setsOf(p).forEach((sp) => (sp.news ?? []).filter((n) => sp === p || n.kind !== "release").forEach((n) => add(n, () => news(sp, n))));
    const others = isLocal(p) ? null : current.community?.data;
    if (!bpm && activity.masters) others?.masters?.slice(0, 3).forEach((x) => add(x, () => did(them(x), "mastered this game", items([item({ title: p.game.title, badgeURL: p.game.iconURL, description: everyOne }, `${RA}/user/${encodeURIComponent(x.user)}`)]))));
    if (!bpm && activity.comments) others?.comments?.slice(0, 3).forEach((x) => add(x, () => did(them(x), "commented", inColumn(pressable(doc, "sra-feed-row sra-quote", () => openRA(`${RA}/game/${p.game.id}/comments`), `comment:${x.user}:${x.at}`, el(doc, "span", {}, x.text))))));
    if (activity.news) others?.news?.forEach((n) => add(n, () => post(n)));
    const about = isPS3(p) && activity.game && current.ps3?.about;
    if (about?.at) add(about, () => post({ url: about.url, title: about.status, text: RPCS3_STATUS[about.status] }, "RPCS3 Compatibility"));
    const recompAbout = isRecomp(p) && current.recomp?.about;
    if (recompAbout) {
      if (activity.mine) for (const h of recompAbout.history ?? []) {
        const what = h.kind === "installed" ? "installed this game" : h.kind === "updated" ? (h.version ? `updated to version ${h.version}` : "updated this game") : null;
        if (what) add(h, () => did(me, what));
      }
      if (activity.game) {
        const updates = recompAbout.updates ?? [], hero = recompAbout.pictures?.[0]?.url;
        updates.forEach((u, i) => add(u, () => recompUpdate(u, i === 0 ? hero : null)));
      }
    }

    events.sort((x, y) => (y.at ?? 0) - (x.at ?? 0));
    const more = bpm ? Object.assign(pressable(doc, "sra-solid", () => openActivityMenu(doc), "activity-menu", "Activity Settings"), { sraActions: { [BTN.OK]: "Select" } })
      : el(doc, "button", { class: c(K.button(), "AppDetailsButton", "BottomRight") + " " + steamButton, onclick: () => openSettings(null, "library") }, "Activity Settings");
    const node = section(doc, "Activity", ["AppDetailsSectionHasLabel"], el(doc, "div", { class: c(K.details(), "Body") + " " + c(F, "InnerContainer") },
      el(doc, "div", { class: "Panel" }, byDay(events, (e) => e.day).map((day) => el(doc, "div", { class: c(ACT, "AppActivityDay") },
        el(doc, "h4", { class: c(ACT, "AppActivityDate") + " sra-h2" }, day[0].day ?? "", el(doc, "div", { class: c(ACT, "Rule") })), el(doc, "div", {}, day.map((e) => e.draw()))))),
      el(doc, "div", { class: "sra-feed-end" }, el(doc, "span", {}, events.length ? "End of Activity" : "No Activity Yet")),
      el(doc, "div", { class: "sra-feed-more sra-column" }, more)));
    node.classList.add(...c(F, "ActivityFeedContainer").split(" ").filter(Boolean));
    return node;
  };
  const openActivityMenu = (doc) => openToggleMenu(doc, steamUI.panelHost(doc, true), ACTIVITY_PARTS.filter(([part]) => part !== "masters" && part !== "comments").map(([part, label]) => ({ label, on: () => activity[part], toggle: () => setActivity(part, !activity[part]) })),
    () => [...doc.querySelectorAll("[data-sra-panel] .sra-item")].find((n) => n.sraKey === "activity-menu")?.sraNode, "What shows in Activity, for all games");

  // COMMUNITY: Steam's grid of what players made, filled with what RetroAchievements has: comments, masteries, the leaderboards' best,
  // and the game's own pictures and pages, which every game has. So it's never empty, and there's no switch for it.
  const bpmCommunity = (doc, p) => {
    const g = p.game, total = p.achievements.length, page = `${RA}/game/${g.id}`, others = current.community?.data;
    const site = { user: g.title, avatarURL: g.iconURL || appStore.GetIconURLForApp?.(appStore.GetAppOverviewByAppID(current.appid)) };
    const card = (className, open, key, by, ...body) => pressable(doc, `sra-tile ${className}`, open, key, ...body,
      el(doc, "div", { class: "sra-tile-by" }, by.avatarURL && el(doc, "img", { src: by.avatarURL, alt: "" }), el(doc, "div", {}, by.user)));
    const pic = (kind, src, caption) => el(doc, "div", { class: `sra-tile-pic ${kind}` }, el(doc, "img", { src, alt: "" }), el(doc, "img", { src, alt: "" }), el(doc, "div", {}, caption));
    const picture = (shape, src, caption) => src && card(shape, () => openRA(g.raURL), `picture:${caption}`, site, pic("", src, caption));
    const thumb = (x) => { if (!x.startsWith("<svg")) return el(doc, "img", { src: x, alt: "" }); const n = el(doc, "span"); n.innerHTML = x; return n; };
    const tile = (kind, icon, title, text, by, url) => card("", () => url && openRA(url), url, by, el(doc, "div", { class: "sra-tile-kind" }, kind),
      el(doc, "div", { class: "sra-tile-head" }, thumb(icon), el(doc, "div", { class: "sra-tile-title" }, title)), el(doc, "div", { class: "sra-tile-text" }, el(doc, "div", {}, text)));

    // The set's badges as one panorama, in as many columns as they fill: [columns, badges]. A PS3 game's hidden trophies have none.
    const colour = (r) => r.colour ?? r.badgeURL.replace("_lock.png", ".png"), shown = p.achievements.filter(colour);
    const [columns, badges] = [[10, 40], [9, 36], [8, 24], [6, 18], [5, 10]].find(([, n]) => shown.length >= n) ?? [], noun = hasTrophies(p) ? "trophies" : "achievements";
    const wall = columns && Object.assign(card("sra-pano", openPage, "wall", site, el(doc, "div", { class: "sra-tile-pic sra-wall", style: `grid-template-columns: repeat(${columns}, 1fr)` },
      shown.slice(0, badges).map((r) => el(doc, "img", { src: colour(r), alt: "" })), el(doc, "div", {}, `${total} ${noun}`))), { sraActions: { [BTN.OK]: hasTrophies(p) ? "View My Trophies" : "View My Achievements" } });
    const wallOf = (cards) => section(doc, "Community Content", ["AppDetailsSectionHasLabel"], el(doc, "div", { class: "sra-mosaic" }, cards));

    // Only to look at.
    const still = (src, caption, key) => { const n = card("sra-wide sra-still", () => {}, key, site, pic("", src, caption)); n.setAttribute("role", "img"); return Object.assign(n, { sraActions: { [BTN.OK]: null } }); };
    if (isPS3(p)) {
      const { about = {}, pictures: [art, ...shots] = [] } = current.ps3 ?? {};
      const cards = [wall,
        about.status && tile("RPCS3 Compatibility", NEWS_SVG, about.status, [RPCS3_STATUS[about.status], about.day && ` Since ${about.day}.`], site, about.url),
        art && still(art, "Artwork", "artwork"),
        ...shots.map((src, i) => src && still(src, "Your screenshot", `shot:${i}`)),
        about.forumURL && tile("Discussion", NEWS_SVG, "RPCS3 forum topic", "How the game runs for other players, and which settings they use.", site, about.forumURL),
        about.wikiURL && tile("Wiki", NEWS_SVG, "RPCS3 wiki page", "Known problems and recommended settings.", site, about.wikiURL)].filter(Boolean);
      return cards.length ? wallOf(cards) : wallOf([el(doc, "div", { class: "sra-message" }, "Nothing to show for this game yet.")]);
    }
    if (isRecomp(p)) {
      const about = current.recomp?.about ?? {};
      const recompWall = new Set(shown.map(colour)).size >= 5 ? wall : null;
      const recompPic = (src, caption, key, url, checkSize) => {
        const body = pic("", src, caption);
        const node = url ? Object.assign(card("sra-wide", () => openRA(url), key, site, body), { sraActions: { [BTN.OK]: okHint(url) } })
          : Object.assign(card("sra-wide sra-still", () => {}, key, site, body), { sraActions: { [BTN.OK]: null } });
        if (!url) node.setAttribute("role", "img");
        const drop = () => {
          const parent = node.parentElement ?? node.parentNode;
          if (!node.isConnected && !parent) return;
          const focused = doc.activeElement === node;
          const siblings = [...(parent?.querySelectorAll(".sra-item") ?? [])];
          const idx = siblings.indexOf(node);
          const next = siblings[idx + 1] ?? siblings[idx - 1];
          node.sraUnregister?.();
          node.remove();
          if (focused && next) takeFocus(next.sraNode);
        };
        for (const img of body.querySelectorAll("img")) {
          img.addEventListener("error", drop);
          if (checkSize) img.addEventListener("load", (e) => {
            const { naturalWidth: w, naturalHeight: h } = e.target;
            if (w < 400 || (h > 0 && w / h > 3)) drop();
          });
        }
        return node;
      };
      const rawPics = (about.pictures ?? []).filter((x) => x?.url);
      const pics = rawPics.map((x, i) => recompPic(x.url, x.caption || "From the project's page", `pic:${i}`, about.repoURL, true));
      if (rawPics.length < 2) {
        const overview = appStore.GetAppOverviewByAppID(current.appid);
        const steamArt = overview && appStore.GetCustomImageURLs && appStore.GetIconURLForApp ? artOf(current.appid) : null;
        const hero = steamArt?.hero || steamArt?.wide || steamArt?.grid || appStore.GetCustomVerticalCapsuleURLs?.(overview)?.[0];
        if (hero) pics.push(recompPic(hero, "Artwork", "artwork", null, false));
      }
      const updateTile = (u, i) => {
        const n = tile(i ? "Earlier Update" : "Latest Update", NEWS_SVG, u.title || (u.version ? `Update ${u.version}` : "Update"),
          [u.version && el(doc, "strong", {}, u.version), u.text].filter(Boolean), site, u.url ?? "");
        if (!u.url) { n.removeAttribute("role"); n.classList.add("sra-still"); n.sraActions = { [BTN.OK]: null }; }
        return n;
      };
      const [latest, ...earlier] = (about.updates ?? []).slice(0, 4).map(updateTile);
      const tiles = [
        latest,
        about.guideURL && tile("Guide", GUIDE_SVG, `${about.name || g.title} on GitHub`, "How to set it up, what works, and what's still missing.", site, about.guideURL),
        about.issuesURL && tile("Feedback", TALK_SVG, "Report a problem", "See what others ran into, or tell the makers what went wrong.", site, about.issuesURL),
        ...earlier,
      ].filter(Boolean);
      const cards = [];
      for (let i = 0; i < Math.max(pics.length, tiles.length); i++) {
        if (pics[i]) cards.push(pics[i]);
        if (tiles[i]) cards.push(tiles[i]);
      }
      if (recompWall) cards.splice(pics.length ? 1 : 0, 0, recompWall);
      return cards.length ? wallOf(cards) : wallOf([el(doc, "div", { class: "sra-message" }, "Nothing to show for this game yet.")]);
    }

    // A long comment gets a wide or a tall card, in turn.
    let long = 0;
    const comments = (others?.comments ?? []).map((x) => card(`sra-said${x.text.length > 280 ? long++ % 2 ? " sra-tall" : " sra-wide" : ""}`, () => openRA(`${page}/comments`), `comment:${x.user}:${x.at}`, x,
      el(doc, "div", { class: "sra-tile-kind" }, "Comment", el(doc, "span", {}, x.day)), el(doc, "div", { class: "sra-tile-text" }, el(doc, "div", {}, x.text.replace(/\s*\n\s*/g, "\n")))));
    const masters = (others?.masters ?? []).slice(0, 6).map((x) => card("", () => openRA(`${RA}/user/${encodeURIComponent(x.user)}`), `master:${x.user}`, x, pic("sra-emblem sra-gold", x.avatarURL, `Mastered ${x.day}`)));
    const best = allBoards(showBoards ? current.lb?.sets ?? [] : []).filter((b) => b.top).slice(0, 8).map((b) => tile(b.kind === "time" ? "Best Time" : "Top Score", b.kind === "time" ? LB_TIME_SVG : LB_SCORE_SVG, b.title,
      [el(doc, "strong", {}, b.top.score), b.description], b.top, b.url));
    const rarest = p.achievements.filter((r) => r.rarity != null).sort((x, y) => x.rarity - y.rarity)[0];
    const pages = [others && !comments.length && tile("Comments", NEWS_SVG, `Comments on ${g.title}`, "Read what players say about this game, or add your own.", site, `${page}/comments`),
      rarest && card("", () => openRA(achievementURL(rarest)), "rarest", { user: rarest.title, avatarURL: colour(rarest) }, pic("sra-emblem sra-pixels", colour(rarest), rarest.rarity ? `Rarest: ${rarest.rarity.toFixed(1)}% of players have it` : "Rarest: nobody has it yet")),
      g.guideURL && tile("Community Guide", g.iconURL, `${g.title} guide`, "Tips for its achievements, written by players.", site, g.guideURL),
      g.forumTopicId && tile("Discussion", NEWS_SVG, `${g.title} forum topic`, "Talk about the game and its achievements with other players.", site, `${RA}/forums/topic/${g.forumTopicId}`),
      tile("Top Players", LB_SCORE_SVG, "Who has the most points", g.players ? `See the best of the ${num(g.players)} players on RetroAchievements.` : "See the best players on RetroAchievements.", site, `${page}/top-achievers`)].filter(Boolean);
    const box = picture("sra-tall", g.boxArtURL, "Box art");
    // Some systems' boxes are square or lie flat.
    box?.querySelector("img").addEventListener("load", (e) => { const shape = e.target.naturalWidth / e.target.naturalHeight; if (shape > 0.85) { box.classList.remove("sra-tall"); box.classList.toggle("sra-wide", shape > 1.2); } });
    // One of each kind in turn, with a picture in every few; the grid fills the gaps the big ones leave.
    const piles = [comments, masters, best, pages], cards = [];
    for (let i = 0; i < Math.max(...piles.map((x) => x.length)); i++) cards.push(...piles.map((x) => x[i]).filter(Boolean));
    [[0, picture("sra-wide", g.ingameURL, "In the game")], [1, wall], [5, box], [16, picture("sra-wide", g.titleURL, "Title screen")]].forEach(([at, x]) => x && cards.splice(at, 0, x));
    return wallOf(cards);
  };

  // The links a Steam game has to its store page, hub, discussions and guides, to the game's pages on RetroAchievements.
  const gameLinks = (p) => {
    if (isPS3(p)) {
      const { url, forumURL, wikiURL } = current.ps3?.about ?? {};
      return [["Compatibility", url], ["Forum", forumURL], ["Wiki", wikiURL]].filter(([, link]) => link);
    }
    if (isRecomp(p)) {
      const { releasesURL, repoURL, issuesURL } = current.recomp?.about ?? {};
      return [["Game Page", p.game.raURL], ["Updates", releasesURL], ["GitHub", repoURL], ["Report a Problem", issuesURL]].filter(([, link]) => link);
    }
    const g = p.game, page = `${RA}/game/${g.id}`, subset = (p.subsets ?? []).find((sp) => sp.game);
    return [["Game Page", g.raURL], subset && ["Subsets", subset.game.raURL], g.forumTopicId && ["Discussions", `${RA}/forums/topic/${g.forumTopicId}`], ["Comments", `${page}/comments`],
      g.guideURL && ["Guide", g.guideURL], ["Top Players", `${page}/top-achievers`], ["Similar Games", `${page}/suggestions`], ["Supported ROMs", `${page}/hashes`]].filter(Boolean);
  };
  const linkBar = (doc, p, info) => {
    const B = steamUI.classes("GameStatsSection", "MiniAchievements", "AchievementProgressRow");
    const under = info ?? (B.Container && [...doc.querySelectorAll(sel(B.Container))].find((n) => n.matches(sel(B.InPage))));
    if (!under || !gameLinks(p).length) return [];
    const bar = el(doc, "div", { class: "sra-links", "data-sra-panel": "" }, gameLinks(p).map(([title, url]) => pressable(doc, "", () => openRA(url), url, title)));
    under.after(bar);
    return [bar];
  };
  // GAME INFO: Steam leaves a shortcut's box art alone under a notice that it knows nothing about the game. This fills the places a Steam
  // game has beside it: the description, the developer to release date list, and the features.
  const SUBSETS_SVG = '<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M12 2 2 7l10 5 10-5zM2 12l10 5 10-5-2.6-1.3L12 14.4l-7.4-3.7zM2 17l10 5 10-5-2.6-1.3L12 19.4l-7.4-3.7z"/></svg>';
  const ROM_SVG = '<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path fill-rule="evenodd" d="M4 2h16v18h-3v2H7v-2H4zm3 3v7h10V5zm2 10v2h6v-2z"/></svg>';
  const bpmInfo = (host, p) => {
    const doc = host.ownerDocument, N = steamUI.classes("AssociationList", "GameDescription", "Portrait"), box = N.InnerContainer && host.querySelector(sel(N.InnerContainer));
    if (!box) return [];
    const notice = box.previousElementSibling;
    if (notice) { notice.style.display = "none"; notice.setAttribute("data-sra-hid", ""); }
    const g = p.game, total = p.achievements.length, points = p.achievements.reduce((n, r) => n + (r.points ?? 0), 0), subsets = p.subsets?.length ?? 0;
    const about = isPS3(p) ? p.summary?.text ?? p.message
      : hasTrophies(p) ? `${num(total)} ${total === 1 ? "trophy" : "trophies"}${subsets ? `, and ${subsets} subset${subsets === 1 ? "" : "s"} with more` : ""}.`
      : [total ? `${num(total)} achievement${total === 1 ? "" : "s"} worth ${num(points)} points${isRecomp(p) ? "" : " on RetroAchievements"}${subsets ? `, and ${subsets} subset${subsets === 1 ? "" : "s"} with more` : ""}.` : p.message,
        g.players && `${num(g.players)} player${g.players === 1 ? " has" : "s have"} played this ${g.consoleName} game there.`].filter(Boolean).join(" ");
    const rows = isLocal(p) ? g.details.slice() : ["Developer", "Publisher", "Console", "Genre", "Released"].map((label) => g.details.find((d) => d.label === label)).filter(Boolean);
    if (p.summary && !isPS3(p) && !hasTrophies(p)) rows.push({ label: "Points", value: pointsText(p) });
    if (isRecomp(p)) {
      if (current.recomp?.about?.version) rows.push({ label: "Version", value: current.recomp.about.version });
      if (current.recomp?.about?.name) rows.push({ label: "Port", value: current.recomp.about.name });
    }
    const feature = (label, icon) => { const n = el(doc, "div", {}, el(doc, "span"), label); n.firstChild.innerHTML = icon; return n; };
    const nodes = [
      el(doc, "div", { class: c(N, "Description", "SectionContainer"), "data-sra-panel": "" }, el(doc, "div", { class: c(N, "GameDescription") }, about)),
      el(doc, "div", { class: c(N, "Stats", "SectionContainer"), "data-sra-panel": "" }, rows.map((d) => el(doc, "div", { class: c(N, "AssociationList") },
        el(doc, "div", { class: c(N, "Label") }, d.label === "Released" ? "Release Date:" : `${d.label}:`), el(doc, "div", { class: c(N, "Association") }, el(doc, "span", { class: c(N, "Name") }, d.value))))),
      el(doc, "div", { class: "sra-features", "data-sra-panel": "" },
        total > 0 && feature(hasTrophies(p) ? "Trophies" : "Achievements", '<img src="https://steamloopback.host/images/ico_achievements.png" alt="">'),
        boardSets(p).length > 0 && feature("Leaderboards", LB_SCORE_SVG),
        subsets > 0 && feature("Subsets", SUBSETS_SVG),
        !isLocal(p) && !p.notice && !library.games.has(current.appid) && feature("Supported ROM", ROM_SVG)),
    ];
    box.append(...nodes);
    return nodes;
  };
  const bpmLinks = (doc, p) => el(doc, "div", { "data-sra-panel": "", style: "margin-top: -16px" }, carousel(doc, gameLinks(p).map(([title, url]) => pressable(doc, "sra-solid", () => openRA(url), url, title))));

  // ---------------------------------------------------------------- leaderboards
  // RetroAchievements' leaderboards for the game and its subsets: a section on the game page (YOUR STUFF in Big Picture)
  // and, on the desktop, a full view with every board's standings. Fetched once per game page; the panel never waits for them.
  const LB_TIME_SVG = '<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M9 1h6v2H9zM12 4a9 9 0 1 0 0 18 9 9 0 0 0 0-18zm0 2a7 7 0 1 1 0 14 7 7 0 0 1 0-14zm-1 2v5.4l4.3 2.6 1-1.7-3.3-2V8z"/><path d="M18.3 4.3l1.4-1.4 1.8 1.8-1.4 1.4z"/></svg>';
  const LB_SCORE_SVG = '<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M6 2h12v2h3v3a5 5 0 0 1-4.6 5A6 6 0 0 1 13 15.9V19h4v3H7v-3h4v-3.1A6 6 0 0 1 7.6 12 5 5 0 0 1 3 7V4h3zm0 4H5v1a3 3 0 0 0 1.3 2.5A6 6 0 0 1 6 8zm12 0v2a6 6 0 0 1-.3 1.5A3 3 0 0 0 19 7V6z"/></svg>';
  const lbIcon = (doc, kind, extra = "") => { const n = el(doc, "span", { class: `sra-lb-kind sra-lb-${kind} ${extra}` }); n.innerHTML = kind === "time" ? LB_TIME_SVG : LB_SCORE_SVG; return n; };
  const num = (n) => Number(n).toLocaleString();
  const rankText = (r) => r ? `#${num(r)}` : "";
  const winsText = (b) => b.kind === "time" ? (b.lowerIsBetter ? "Fastest time wins" : "Longest time wins") : (b.lowerIsBetter ? "Lowest score wins" : "Highest score wins");
  // Best placings first (by share of the board, else rank), then boards without a score, in RetroAchievements' order.
  const placing = (b) => b.mine ? (b.topPercent ?? 100) * 1e7 + (b.mine.rank ?? 0) : Infinity;
  const lbGameIds = (p) => [p.game.id, ...(p.subsets ?? []).map((sp) => sp.game?.id)].filter((id, i, all) => id && all.indexOf(id) === i);
  const lbSetName = (p, gameId) => gameId === p.game.id ? "Base Game" : subsetName((p.subsets ?? []).find((sp) => sp.game?.id === gameId) ?? {});

  // Once per game page and game: render() draws the section from current.lb when it arrives.
  const lbFresh = new Set();  // appids with a new score since their leaderboards were fetched
  const ensureLeaderboards = (p) => {
    if (!showBoards || !current || !p.game || isLocal(p)) return;
    const key = lbGameIds(p).join(",");
    if (current.lb?.key === key) return;
    // The last visit's (`seen`) stay up while they're asked for again.
    const appid = current.appid, lb = current.lb = { key, sets: current.lb?.seen === key ? current.lb.sets : null };
    const fresh = lbFresh.delete(appid);
    call("leaderboards", { gameIds: lbGameIds(p), fresh }, 90000).then(safe((sets) => {
      if (current?.appid !== appid || current.lb !== lb) return;
      const before = JSON.stringify(lb.sets ?? []);
      lb.sets = sets.map((s) => ({ ...s, name: lbSetName(p, s.gameId) })).filter((s) => s.boards.length);
      if (current.payload && JSON.stringify(lb.sets) !== before) render(current.payload);
    }), (e) => { if (current?.lb === lb) current.lb = lb.sets && { seen: key, sets: lb.sets }; log("error", `leaderboards: ${e?.message ?? e}`); });  // the next draw asks again
  };
  const allBoards = (sets) => sets.flatMap((s) => s.boards.map((b) => ({ ...b, setName: s.name, gameId: s.gameId })));
  const boardMode = (b) => b.mine?.ranked === true ? "Ranked" : b.mine?.ranked === false ? "Casual" : null;
  const boardSub = (b) => [boardMode(b), b.mineDay].filter(Boolean).join(" · ");
  const LEADERBOARDS_KEY = "sra-leaderboards";
  let showBoards = readSetting(LEADERBOARDS_KEY) !== "0";
  const setLeaderboards = (on) => {
    showBoards = on;
    saveSetting(LEADERBOARDS_KEY, on ? "1" : "0");
    removeStrip();
    if (current?.payload) render(current.payload);
  };
  const boardSets = (p) => !showBoards ? [] : isRecomp(p)
    ? (p.boards?.length ? [{ gameId: p.game?.id, name: p.game?.title ?? "", boards: p.boards.map((b) => ({
      id: b.id, title: b.title, description: b.description, kind: b.kind, lowerIsBetter: b.lowerIsBetter,
      url: p.game?.raURL ?? "",
      mine: b.score ? { score: b.score, ranked: b.ranked } : undefined,
      mineAt: b.at, mineDay: b.day,
    })) }] : [])
    : (current?.lb?.sets ?? []);
  const sortBoards = (boards, local) => local ? boards.sort((a, b) => Number(!a.mine) - Number(!b.mine)) : boards.sort((a, b) => placing(a) - placing(b));

  const lbSummary = (doc, boards, local = false) => {
    const ranked = boards.filter((b) => b.mine);
    if (local) return el(doc, "div", { class: "sra-lb-summary" },
      el(doc, "div", { class: "sra-lb-summary-main" }, ranked.length
        ? ["Results on ", el(doc, "strong", {}, num(ranked.length)), ` of ${num(boards.length)} leaderboard${boards.length === 1 ? "" : "s"}`]
        : `${num(boards.length)} leaderboard${boards.length === 1 ? "" : "s"} · play the game to set a result`));
    const best = [...ranked].sort((a, b) => placing(a) - placing(b))[0];
    return el(doc, "div", { class: "sra-lb-summary" },
      el(doc, "div", { class: "sra-lb-summary-main" }, ranked.length
        ? [el(doc, "strong", {}, `Ranked on ${ranked.length}`), ` of ${num(boards.length)} leaderboard${boards.length === 1 ? "" : "s"}`]
        : `${num(boards.length)} leaderboard${boards.length === 1 ? "" : "s"} · set a score in the game to get ranked`),
      best && el(doc, "div", { class: "sra-lb-summary-best" }, "Best: ", el(doc, "span", { class: "sra-lb-accent" }, best.topPercent ? `Top ${best.topPercent}%` : rankText(best.mine.rank)),
        ` on ${best.title}`));
  };

  // Desktop: a Steam section under the achievements, the best placings first, then the full view.
  const LB_ROWS = 4;
  const leaderboardsSection = (doc, sets, p) => {
    const local = isRecomp(p), D = K.details(), boards = sortBoards(allBoards(sets), local);
    const lbKey = p?.game?.id ?? p?.game?.title ?? true, expanded = local && current?.lbExpanded === lbKey;
    const row = (b) => {
      const clickProps = local
        ? (b.url ? { role: "button", tabindex: "0", onclick: () => openRA(b.url), onkeydown: (e) => { if (e.key === "Enter") openRA(b.url); } } : {})
        : { role: "button", tabindex: "0", onclick: () => openLeaderboards(b.id), onkeydown: (e) => { if (e.key === "Enter") openLeaderboards(b.id); } };
      const sub = local ? boardSub(b) : "";
      return el(doc, "div", { class: "sra-lb-row" + (b.mine ? " sra-lb-ranked" : ""), title: b.description, ...clickProps },
        lbIcon(doc, b.kind),
        el(doc, "div", { class: "sra-lb-row-main" }, el(doc, "div", { class: "sra-lb-row-title" }, b.title),
          el(doc, "div", { class: "sra-lb-row-sub" }, sets.length > 1 ? `${b.setName} · ${b.description}` : b.description)),
        local
          ? (b.mine
            ? el(doc, "div", { class: "sra-lb-row-side" }, el(doc, "div", { class: "sra-lb-rank" }, b.mine.score), sub && el(doc, "div", { class: "sra-lb-row-sub" }, sub))
            : el(doc, "div", { class: "sra-lb-row-side" }, el(doc, "div", { class: "sra-lb-row-sub" }, "No result yet")))
          : b.mine
            ? el(doc, "div", { class: "sra-lb-row-side" }, el(doc, "div", { class: "sra-lb-rank" }, rankText(b.mine.rank)),
              el(doc, "div", { class: "sra-lb-row-sub" }, [b.mine.score, b.topPercent && `Top ${b.topPercent}%`].filter(Boolean).join(" · ")))
            : el(doc, "div", { class: "sra-lb-row-side" }, el(doc, "div", { class: "sra-lb-record" }, b.top?.score ?? "No entries"),
              b.top && el(doc, "div", { class: "sra-lb-row-sub" }, `Record · ${b.top.user}`)));
    };
    const rows = el(doc, "div", { class: "sra-lb-rows" }, (expanded ? boards : boards.slice(0, LB_ROWS)).map(row));
    const more = local
      ? (boards.length > LB_ROWS && !expanded && el(doc, "button", { class: c(K.button(), "AppDetailsButton", "BottomRight") + " " + steamButton,
        onclick: () => { if (current) current.lbExpanded = lbKey; rows.append(...boards.slice(LB_ROWS).map(row)); more.remove(); } }, `Show All ${num(boards.length)} Leaderboards`))
      : el(doc, "button", { class: c(K.button(), "AppDetailsButton", "BottomRight") + " " + steamButton, onclick: () => openLeaderboards() },
        boards.length > LB_ROWS ? `View All ${num(boards.length)} Leaderboards` : "View Leaderboards");
    return section(doc, "Leaderboards", ["AppDetailsSectionHasLabel", "RightColumnSection"],
      el(doc, "div", { class: c(D, "Body") + " sra-lb-body" }, lbSummary(doc, boards, local), rows, more));
  };

  // Big Picture: a row of board cards; A or X opens the board on RetroAchievements in Steam's browser.
  // A board as a card for controller rows (Big Picture's YOUR STUFF, the achievements page in Big Picture and Game Mode).
  const lbCard = (doc, b, open, local = false) => Object.assign(el(doc, "div", { class: "Panel Focusable sra-item sra-lb-card" + (b.mine ? " sra-lb-ranked" : ""), role: open ? "button" : "group", tabindex: "0",
      "aria-label": b.title, ...(open && { onclick: open }), onfocus: (e) => e.currentTarget.scrollIntoView({ block: "nearest", inline: "nearest" }) },
    el(doc, "div", { class: "sra-lb-card-head" }, lbIcon(doc, b.kind), b.mine && el(doc, "span", { class: "sra-lb-rank" }, local ? b.mine.score : rankText(b.mine.rank))),
    el(doc, "div", { class: "sra-lb-row-title" }, b.title),
    el(doc, "div", { class: "sra-lb-row-sub" }, local ? (b.mine ? boardSub(b) : "No result yet") : b.mine ? [b.mine.score, b.topPercent && `Top ${b.topPercent}%`].filter(Boolean).join(" · ") : b.top ? `Record ${b.top.score} · ${b.top.user}` : "No entries yet")),
  // RecompLauncher's boards all open the game's page: A does, and the key tells the cards apart.
  { sraKey: `board:${b.id}`, sraURL: (!local && b.url) || undefined, sraBoard: b, ...(local && { sraActions: b.url ? { [BTN.OK]: "View on RecompLauncher" } : {} }) });
  const bpmLeaderboards = (doc, sets, p) => {
    const local = isRecomp(p), D = K.details(), boards = sortBoards(allBoards(sets), local);
    return section(doc, "Leaderboards", ["AppDetailsSectionHasLabel", "RightColumnSection"],
      el(doc, "div", { class: c(D, "Body") + " sra-lb-body" }, lbSummary(doc, boards, local), carousel(doc, boards.map((b) => lbCard(doc, b, b.url ? () => openRA(b.url) : null, local)))));
  };

  // Steam's achievements page in Big Picture, and the same page in Game Mode's in-game menu: a strip of boards under the
  // summary, and under it the focused board's standings: your score, the place above yours, the top three and your neighbours.
  const stripData = new Map();  // appid → { sets } once loaded, {} while loading, { retry } after a failure: when to ask again
  const strip = { node: null, cleanups: [], appid: null };
  const steamBrowser = (url) => { if (isHTTPS(url)) SteamClient.URL.ExecuteSteamURL(`steam://openurl/${url}`); };
  const removeStrip = () => {
    strip.cleanups.reverse().forEach((fn) => { try { fn(); } catch (_) {} });
    strip.cleanups = [];
    strip.node?.remove();
    strip.node = null;
  };
  const stripSets = (appid) => {
    if (!showBoards) return [];
    if (current?.appid === appid && isLocal(current.payload)) return [];
    if (current?.appid === appid && current.lb?.sets) return current.lb.sets;
    const hit = stripData.get(appid);
    if (hit && !(Date.now() >= hit.retry)) return hit.sets;
    stripData.set(appid, {});
    (async () => {
      const shortcut = await steamUI.shortcut(appid);
      if (!shortcut.exe) return stripData.delete(appid);  // details not in yet: next tick asks again
      const panel = await call("getPanel", { shortcut, artwork: false }, 180000);
      if (isLocal(panel)) return stripData.set(appid, { sets: [] });
      if (panel?.state === "error") throw new Error(panel.message);
      if (panel?.state !== "matched") return stripData.set(appid, { sets: [] });
      if (!showBoards) return stripData.delete(appid);  // turned off meanwhile
      const sets = await call("leaderboards", { gameIds: lbGameIds(panel), fresh: lbFresh.delete(appid) }, 90000);
      stripData.set(appid, { sets: sets.map((s) => ({ ...s, name: lbSetName(panel, s.gameId) })).filter((s) => s.boards.length) });
    })().catch((e) => { stripData.set(appid, { retry: Date.now() + 30000 }); log("error", `leaderboards strip: ${e?.message ?? e}`); });
    return undefined;
  };
  const standingRow = (doc, e) => el(doc, "div", { class: "sra-lb-tr" + (e.isMe ? " sra-lb-me" : "") + (e.rank <= 3 ? ` sra-lb-top${e.rank}` : "") },
    el(doc, "div", { class: "sra-lb-td-rank" }, rankText(e.rank)),
    el(doc, "div", { class: "sra-lb-td-user" }, el(doc, "img", { class: "sra-lb-avatar", src: e.avatarURL, alt: "", width: "28", height: "28" }), el(doc, "span", {}, e.user),
      e.isMe && el(doc, "span", { class: "sra-lb-you" }, "You")),
    el(doc, "div", { class: "sra-lb-td-score" }, e.score), el(doc, "div", { class: "sra-lb-td-date" }, e.dateText ?? ""));
  let standingSeq = 0;
  const showStanding = safe(async (doc, detail, b) => {
    const mine = ++standingSeq;
    detail.replaceChildren(
      el(doc, "div", { class: "sra-lb-detail-head" },
        el(doc, "div", { class: "sra-lb-head-main" }, el(doc, "div", { class: "sra-lb-row-title sra-lb-detail-title" }, b.title), el(doc, "div", { class: "sra-lb-row-sub" }, `${b.description} · ${winsText(b)}`)),
        b.mine && el(doc, "div", { class: "sra-lb-you-rank" }, el(doc, "div", { class: "sra-lb-rank sra-lb-big" }, rankText(b.mine.rank)),
          el(doc, "div", { class: "sra-lb-row-sub" }, [b.mine.score, b.total && `of ${num(b.total)}`, b.topPercent && `Top ${b.topPercent}%`].filter(Boolean).join(" · ")))),
      el(doc, "div", { class: "sra-muted sra-lb-loading" }, "Loading standings…"));
    const rank = b.mine?.rank;
    let top, around;
    try {
      [top, around] = await Promise.all([call("leaderboardEntries", { id: b.id, offset: 0, count: rank && rank <= 8 ? 8 : 3 }, 30000),
        rank > 8 ? call("leaderboardEntries", { id: b.id, offset: rank - 4, count: 7 }, 30000) : null]);
    } catch (e) {
      if (mine === standingSeq && detail.isConnected) detail.lastElementChild.replaceWith(el(doc, "div", { class: "sra-error sra-lb-loading" },
        /429/.test(e?.message) ? "RetroAchievements is busy right now. Press A to try again in a moment." : "Couldn't load the standings. Press A to try again."));
      throw e;
    }
    if (mine !== standingSeq || !detail.isConnected) return;
    // The nearest score above yours: what it takes to move up a place.
    const ahead = [...top.entries, ...(around?.entries ?? [])].filter((e) => rank && e.rank < rank && !e.isMe).sort((x, y) => y.rank - x.rank)[0];
    const gap = around?.entries?.length ? (around.entries[0].rank ?? 0) - top.entries.length - 1 : 0;
    detail.lastElementChild.replaceWith(el(doc, "div", { class: "sra-lb-standing" },
      ahead && el(doc, "div", { class: "sra-lb-next" }, el(doc, "span", { class: "sra-lb-you-label" }, "Next place up"), ` ${rankText(ahead.rank)} · ${ahead.score} by ${ahead.user}`),
      !rank && el(doc, "div", { class: "sra-lb-next" }, el(doc, "span", { class: "sra-lb-you-label" }, "No score yet"), " Your emulator submits it when you finish this challenge."),
      el(doc, "div", { class: "sra-lb-table" }, top.entries.map((e) => standingRow(doc, e)),
        gap > 0 && el(doc, "div", { class: "sra-lb-gap" }, `${num(gap)} more`),
        around?.entries?.length > 0 && around.entries.map((e) => standingRow(doc, e)))));
  });
  // Steam's achievements page column: the header, then the block with the toggles, the search box and the list.
  // The overlay and the in-game menu have a smaller header, over a column of its own that scrolls.
  const achAnchor = (doc) => {
    for (let n = steamUI.findClass(doc, "CompactHeader"); n; n = n.parentElement)
      if (n.nextElementSibling) return [...n.nextElementSibling.children].find((x) => !x.hasAttribute("data-sra") && x.firstElementChild) ?? null;
    let header = steamUI.findClass(doc, "SummaryHeading");
    for (; header; header = header.parentElement)
      for (let n = header.nextElementSibling; n; n = n.nextElementSibling)
        if (!n.hasAttribute("data-sra") && n.querySelector("input[type=text], [role=switch]")) return n;
    return null;
  };
  const ensureStrip = (doc, appid) => {
    if (strip.node?.isConnected && strip.appid === appid && strip.node.ownerDocument === doc) return;
    removeStrip();
    const sets = stripSets(appid);
    if (!sets?.length) return;
    const anchor = achAnchor(doc);
    if (!anchor) return;
    ensureStyle(doc);
    const boards = allBoards(sets).sort((a, b) => placing(a) - placing(b));
    const detail = el(doc, "div", { class: "sra-lb-detail" });
    const cards = boards.map((b) => {
      const card = lbCard(doc, b, () => showStanding(doc, detail, b));
      card.addEventListener("focus", safe(() => { if (detail.sraBoard !== b) { detail.sraBoard = b; showStanding(doc, detail, b); } }));
      return card;
    });
    strip.node = el(doc, "div", { class: "sra-lb-strip", "data-sra-lbstrip": "" },
      el(doc, "div", { class: "sra-lb-strip-head" }, el(doc, "span", { class: "sra-lb-strip-title" }, `Leaderboards (${num(boards.length)})`), lbSummary(doc, boards)),
      carousel(doc, cards), detail);
    strip.appid = appid;
    anchor.before(strip.node);
    detail.sraBoard = boards[0];
    showStanding(doc, detail, boards[0]);
    // X opens the board in Steam's browser, which shows over the game in Game Mode.
    cards.forEach((card) => card.addEventListener("vgp_onbuttondown", (e) => { if (e.detail?.button === BTN.SECONDARY) { handled(e); steamBrowser(card.sraURL); } }, true));
    registerNav(doc, strip.node, strip.cleanups, { [BTN.OK]: "Show Standings" });
  };

  // Set switcher row on Steam's achievements page (library, overlay window, Big Picture, Game Mode).
  // Selection lives per appid only while an achievements page for that game is open; leaving restores the default
  // so the play bar behind keeps the game's normal totals.
  const selectedView = new Map();  // appid → non-default view key ("base" or "set:...")
  const pendingViews = new Map();  // appid → deadline holding selection while a subset click navigates
  const setMounts = new Map();     // Document → { node, appid, pad, keys, items, cleanups, navBound }
  const activeView = (appid, p) => {
    const views = setViews(p, appid), key = selectedView.get(appid);
    if (!key || !views.length) { if (key) selectedView.delete(appid); return null; }
    const hit = views.find((v) => v.key === key);
    if (hit) return hit;
    selectedView.delete(appid);
    return null;
  };
  const reseedView = (appid) => {
    const cur = seeded.get(appid), p = cur?.payload, steamid = window.App?.m_CurrentUser?.strSteamID;
    if (!p || p.state !== "matched" || !steamid) return;
    const view = activeView(appid, p), viewKey = view?.key ?? "default";
    if (cur.viewKey === viewKey) return;
    seeded.set(appid, { payload: p, viewKey, entries: seedOf(appid, p, steamid, view?.set) });
    applySeed(appid);
  };
  const removeSetMount = (doc) => {
    const m = setMounts.get(doc);
    if (!m) return;
    setMounts.delete(doc);
    m.cleanups.reverse().forEach((fn) => { try { fn(); } catch (_) {} });
    m.node?.remove();
    m.title.remove();
  };
  const removeAllSetMounts = () => { for (const doc of [...setMounts.keys()]) removeSetMount(doc); };
  const clearSetsFor = (appid) => {
    selectedView.delete(appid);
    pendingViews.delete(appid);
    for (const [doc, m] of [...setMounts]) if (m.appid === appid) removeSetMount(doc);
  };
  const updateSetMount = (m, p) => {
    const views = setViews(p, m.appid);
    if (!views.length) { removeSetMount(m.node.ownerDocument); return true; }
    if (views.map((v) => v.key).join("\0") !== m.keys) return false;
    const active = activeView(m.appid, p), activeKey = active?.key ?? "default";
    m.title.textContent = active ? `${active.label} subset` : "";
    for (let i = 0; i < views.length; i++) {
      const v = views[i], item = m.items[i], on = v.key === activeKey;
      item.classList.toggle("sra-view-on", on);
      const label = `${v.label}, ${v.earned} of ${v.total}`;
      item.setAttribute("aria-label", label);
      if (m.pad) {
        item.setAttribute("aria-pressed", String(on));
        const action = `Show ${v.label}`;
        if (item.sraActions[BTN.OK] !== action) {
          item.sraActions[BTN.OK] = action;
          const props = item.sraNode?.m_Properties;
          if (props) item.sraNode.SetProperties({ ...props, actionDescriptionMap: { ...props.actionDescriptionMap, [BTN.OK]: action } });
        }
      } else {
        item.setAttribute("title", label);
        item.setAttribute("aria-selected", String(on));
        item.setAttribute("tabindex", on ? "0" : "-1");
      }
      const img = item.querySelector(".sra-view-icon");
      if (v.icon) {
        if (img) { if (img.getAttribute("src") !== v.icon) img.setAttribute("src", v.icon); }
        else item.prepend(el(item.ownerDocument, "img", { class: "sra-view-icon", src: v.icon, alt: "" }));
      } else img?.remove();
      item.sraBrowserURL = v.raURL || undefined;
    }
    return true;
  };
  const ensureSets = (doc, appid, pad) => {
    const p = seeded.get(appid)?.payload;
    const views = setViews(p, appid);
    if (!views.length) return removeSetMount(doc);
    const existing = setMounts.get(doc);
    if (existing && existing.node?.isConnected && existing.title.isConnected && existing.appid === appid && existing.pad === pad) {
      if (updateSetMount(existing, p)) {
        if (pad && !existing.navBound) existing.navBound = registerNav(doc, existing.node, existing.cleanups, { [BTN.OK]: "Show Achievements" }).length > 0;
        return;
      }
    }
    const focusedKey = existing?.node?.contains?.(doc.activeElement) ? doc.activeElement?.sraKey : null;
    removeSetMount(doc);
    const anchor = achAnchor(doc);
    if (!anchor) return;
    ensureStyle(doc);
    const active = activeView(appid, p), activeKey = active?.key ?? "default";
    const items = views.map((v) => {
      const on = v.key === activeKey;
      const label = `${v.label}, ${v.earned} of ${v.total}`;
      const icon = v.icon && el(doc, "img", { class: "sra-view-icon", src: v.icon, alt: "" });
      if (pad) {
        const item = Object.assign(el(doc, "div", { class: "Panel Focusable sra-item sra-view" + (on ? " sra-view-on" : ""), role: "button", tabindex: "0",
            "aria-pressed": String(on), "aria-label": label,
            onclick: () => selectView(appid, v.key),
            onfocus: (e) => e.currentTarget.scrollIntoView({ block: "nearest", inline: "nearest" }) }, icon),
          { sraKey: v.key, sraBrowserURL: v.raURL || undefined, sraActions: { [BTN.OK]: `Show ${v.label}`,
              ...(v.raURL && { [BTN.SECONDARY]: isRecomp(p) ? "View on RecompLauncher" : "View on RetroAchievements" }) } });
        item.addEventListener("vgp_onbuttondown", (e) => { if (e.detail?.button === BTN.SECONDARY && item.sraBrowserURL) { handled(e); steamBrowser(item.sraBrowserURL); } }, true);
        return item;
      }
      return Object.assign(el(doc, "button", { type: "button", class: "sra-view" + (on ? " sra-view-on" : ""), role: "tab",
          title: label, "aria-label": label, "aria-selected": String(on), tabindex: on ? "0" : "-1", onclick: () => selectView(appid, v.key) }, icon), { sraKey: v.key });
    });
    const node = pad
      ? el(doc, "div", { class: "sra-views sra-views-pad", "data-sra-views": "" }, carousel(doc, items))
      : el(doc, "div", { class: "sra-views", role: "tablist", "aria-label": "Achievement sets", "data-sra-views": "" }, items);
    if (!pad) node.addEventListener("keydown", safe((e) => {
      if (!["ArrowLeft", "ArrowRight", "Home", "End"].includes(e.key)) return;
      const i = items.indexOf(doc.activeElement);
      if (i < 0) return;
      e.preventDefault();
      const next = e.key === "Home" ? 0 : e.key === "End" ? items.length - 1 : (i + (e.key === "ArrowRight" ? 1 : -1) + items.length) % items.length;
      items[next].focus();
      selectView(appid, items[next].sraKey);
    }));
    const before = anchor.previousElementSibling?.hasAttribute?.("data-sra-lbstrip") ? anchor.previousElementSibling : anchor;
    before.before(node);
    // The open subset's name, over its achievements. A controller's page has the leaderboards in between: there it's over both.
    const title = el(doc, "div", { class: "sra-view-title" }, active ? `${active.label} subset` : "");
    (pad ? node : anchor.firstElementChild ?? anchor).after(title);
    const cleanups = [];
    const navBound = pad ? registerNav(doc, node, cleanups, { [BTN.OK]: "Show Achievements" }).length > 0 : false;
    setMounts.set(doc, { node, title, appid, pad, keys: views.map((v) => v.key).join("\0"), items, cleanups, navBound });
    if (focusedKey) {
      const match = items.find((it) => it.sraKey === focusedKey);
      if (match) pad ? takeFocus(match.sraNode) : match.focus();
    }
  };
  const selectView = (appid, key, pending = false) => {
    if (!key || key === "default") {
      selectedView.delete(appid);
      pendingViews.delete(appid);
    } else {
      selectedView.set(appid, key);
      if (pending) pendingViews.set(appid, Date.now() + 3000);
      else pendingViews.delete(appid);
    }
    reseedView(appid);
    for (const [doc, m] of [...setMounts]) if (m.appid === appid) ensureSets(doc, appid, m.pad);
  };
  const activeAchPages = () => {
    const out = [];
    const surface = steamUI.surface();
    if (surface && !surface.bpm) {
      const id = Number(/^\/library\/app\/(\d+)\/achievements\//.exec(surface.route)?.[1]);
      if (id && steamUI.isShortcut(id)) out.push({ doc: surface.doc, appid: id, pad: false });
    }
    for (const w of SteamUIStore.WindowStore?.OverlayWindows ?? []) {
      const id = w.params?.appid, doc = w.m_DesktopOverlay?.GetPopupForWindow?.("Achievements")?.document;
      if (id && doc && !doc.defaultView?.closed && steamUI.isShortcut(id)) out.push({ doc, appid: id, pad: false });
    }
    const gamepad = SteamUIStore.WindowStore?.GamepadUIMainWindowInstance;
    const padPath = gamepad?.m_history?.location?.pathname ?? "", padDoc = gamepad?.BrowserWindow?.document;
    const padId = Number((/^\/app\/(\d+)\/overlay\/achievements/.exec(padPath) ?? /^\/library\/app\/(\d+)\/achievements\//.exec(padPath))?.[1]);
    if (padId && padDoc && !padDoc.defaultView?.closed && steamUI.isShortcut(padId)) out.push({ doc: padDoc, appid: padId, pad: true });
    return out;
  };
  const syncSets = () => {
    const open = activeAchPages(), openDocs = new Set(), openApps = new Set(), now = Date.now();
    for (const { doc, appid, pad } of open) {
      openDocs.add(doc);
      openApps.add(appid);
      pendingViews.delete(appid);
      ensureSets(doc, appid, pad);
    }
    for (const doc of [...setMounts.keys()]) if (!openDocs.has(doc)) removeSetMount(doc);
    for (const [appid, until] of [...pendingViews]) if (now >= until) pendingViews.delete(appid);
    for (const appid of [...selectedView.keys()]) {
      if (openApps.has(appid) || pendingViews.has(appid)) continue;
      selectedView.delete(appid);
      reseedView(appid);
    }
  };

  // The full view: boards down the left, the chosen board's standings on the right.
  const LB_PAGE = 50;
  const openLeaderboards = safe(async (selectId) => {
    const doc = desktopDoc();
    const sets = current?.lb?.sets, p = current?.payload;
    if (!doc || !sets?.length || !p?.game || isLocal(p)) return;
    ensureStyle(doc);
    const boards = allBoards(sets), cache = new Map();  // board id → { total, rows: Map(offset → entries) }
    const st = { filter: "all", query: "", selected: boards.find((b) => b.id === selectId) ?? [...boards].sort((a, b) => placing(a) - placing(b))[0], seq: 0 };
    const search = el(doc, "input", { class: "sra-input", type: "search", placeholder: "Search leaderboards", "aria-label": "Search leaderboards", spellcheck: "false" });
    const tabs = el(doc, "div", { class: "sra-lb-tabs", role: "tablist" });
    const list = el(doc, "div", { class: "sra-lb-list", role: "listbox", tabindex: "0", "aria-label": "Leaderboards" });
    const main = el(doc, "div", { class: "sra-lb-main" });
    const visible = () => boards.filter((b) => (st.filter === "all" || b.mine) && (!st.query || `${b.title} ${b.description}`.toLowerCase().includes(st.query)));

    const drawTabs = () => tabs.replaceChildren(...[["all", "All", boards.length], ["ranked", "Ranked", boards.filter((b) => b.mine).length]].map(([id, label, n]) =>
      el(doc, "button", { class: "sra-lb-tab" + (st.filter === id ? " sra-lb-on" : ""), role: "tab", "aria-selected": String(st.filter === id), onclick: () => { st.filter = id; drawTabs(); drawList(); } },
        label, el(doc, "span", { class: "sra-lb-count" }, num(n)))));
    const drawList = () => {
      const shown = visible(), groups = sets.length > 1 ? sets.map((s) => [s.name, shown.filter((b) => b.gameId === s.gameId)]) : [[null, shown]];
      list.replaceChildren(...[...groups.flatMap(([name, bs]) => bs.length ? [name && el(doc, "div", { class: "sra-lb-group" }, name), ...bs.map((b) =>
        el(doc, "div", { class: "sra-lb-item" + (b === st.selected ? " sra-lb-on" : ""), role: "option", "aria-selected": String(b === st.selected), onclick: () => select(b) },
          lbIcon(doc, b.kind), el(doc, "div", { class: "sra-lb-row-main" }, el(doc, "div", { class: "sra-lb-row-title" }, b.title),
            el(doc, "div", { class: "sra-lb-row-sub" }, b.mine ? [rankText(b.mine.rank), b.topPercent && `Top ${b.topPercent}%`].filter(Boolean).join(" · ") : b.top ? `Record ${b.top.score}` : "No entries"))))] : []),
        !shown.length && el(doc, "div", { class: "sra-muted sra-lb-empty" }, st.filter === "ranked" && !st.query ? "You haven't set a score on any of these yet." : "No leaderboards match.")].filter(Boolean));
      list.querySelector(".sra-lb-on")?.scrollIntoView({ block: "nearest" });
    };
    const select = (b) => { if (!b) return; st.selected = b; drawList(); drawBoard(); };
    // Up, down, Home and End move through the list, as in Steam's own lists.
    list.addEventListener("keydown", safe((e) => {
      if (!["ArrowDown", "ArrowUp", "Home", "End"].includes(e.key)) return;
      e.preventDefault();
      const shown = visible();
      if (!shown.length) return;
      const i = shown.indexOf(st.selected);
      const next = e.key === "Home" ? 0 : e.key === "End" ? shown.length - 1
        : i < 0 ? 0 : Math.max(0, Math.min(shown.length - 1, i + (e.key === "ArrowDown" ? 1 : -1)));
      select(shown[next]);
    }));
    let timer = null;
    search.addEventListener("input", safe(() => { clearTimeout(timer); timer = setTimeout(safe(() => { st.query = search.value.trim().toLowerCase(); drawList(); }), 120); }));

    const page = async (b, offset) => {
      const c = cache.get(b.id) ?? cache.set(b.id, { total: b.total ?? null, rows: new Map() }).get(b.id);
      if (!c.rows.has(offset)) {
        const r = await call("leaderboardEntries", { id: b.id, offset, count: LB_PAGE }, 30000);
        c.total = r.total;
        c.rows.set(offset, r.entries);
      }
      return { total: c.total, entries: c.rows.get(offset) };
    };
    const avatar = (e, size) => el(doc, "img", { class: "sra-lb-avatar", src: e.avatarURL, alt: "", loading: "lazy", width: String(size), height: String(size),
      onerror: (ev) => { ev.currentTarget.style.visibility = "hidden"; } });
    const tableRow = (e) => el(doc, "div", { class: "sra-lb-tr" + (e.isMe ? " sra-lb-me" : "") + (e.rank <= 3 ? ` sra-lb-top${e.rank}` : ""), role: "row" },
      el(doc, "div", { class: "sra-lb-td-rank" }, rankText(e.rank)),
      el(doc, "div", { class: "sra-lb-td-user" }, avatar(e, 28), el(doc, "span", {}, e.user), e.isMe && el(doc, "span", { class: "sra-lb-you" }, "You")),
      el(doc, "div", { class: "sra-lb-td-score" }, e.score),
      el(doc, "div", { class: "sra-lb-td-date" }, e.dateText ?? ""));
    const podium = (entries) => {
      const top = entries.slice(0, 3);
      if (top.length < 3) return null;
      return el(doc, "div", { class: "sra-lb-podium" }, [top[1], top[0], top[2]].map((e) => el(doc, "div", { class: `sra-lb-step sra-lb-top${e.rank}` + (e.isMe ? " sra-lb-me" : "") },
        el(doc, "div", { class: "sra-lb-medal" }, String(e.rank)), avatar(e, e.rank === 1 ? 64 : 52),
        el(doc, "div", { class: "sra-lb-step-user" }, e.user), el(doc, "div", { class: "sra-lb-step-score" }, e.score))));
    };

    const drawBoard = safe(async () => {
      const b = st.selected, mine = ++st.seq;
      if (!b) { main.replaceChildren(el(doc, "div", { class: "sra-muted sra-lb-empty" }, "This game has no leaderboards.")); return; }
      const table = el(doc, "div", { class: "sra-lb-table", role: "table" });
      const meta = el(doc, "div", { class: "sra-lb-meta" }, el(doc, "span", {}, winsText(b)), b.total != null && el(doc, "span", {}, `${num(b.total)} entries`));
      const you = b.mine
        ? el(doc, "div", { class: "sra-lb-you-card" },
          avatar(b.mine, 56),
          el(doc, "div", { class: "sra-lb-you-main" },
            el(doc, "div", { class: "sra-lb-you-label" }, "Your best"),
            el(doc, "div", { class: "sra-lb-you-score" }, b.mine.score),
            el(doc, "div", { class: "sra-lb-row-sub" }, [b.mine.dateText && `Set ${b.mine.dateText}`].filter(Boolean).join(""))),
          el(doc, "div", { class: "sra-lb-you-rank" },
            el(doc, "div", { class: "sra-lb-rank sra-lb-big" }, rankText(b.mine.rank)),
            el(doc, "div", { class: "sra-lb-row-sub" }, b.total ? `of ${num(b.total)}${b.topPercent ? ` · Top ${b.topPercent}%` : ""}` : ""),
            // How far up the board you are: full at first place.
            b.topPercent && el(doc, "div", { class: "sra-lb-meter", role: "img", "aria-label": `Top ${b.topPercent}%` }, el(doc, "div", { style: `width: ${Math.max(2, 100 - b.topPercent + 1)}%` }))),
          el(doc, "button", { class: "sra-btn", onclick: () => jump() }, "Jump to My Rank"))
        : el(doc, "div", { class: "sra-lb-you-card sra-lb-none" }, lbIcon(doc, b.kind, "sra-lb-kind-big"),
          el(doc, "div", { class: "sra-lb-you-main" }, el(doc, "div", { class: "sra-lb-you-label" }, "No score yet"),
            el(doc, "div", { class: "sra-lb-row-sub" }, `${b.description} Your emulator submits it when you do.`)));
      main.replaceChildren(
        el(doc, "div", { class: "sra-lb-head" }, lbIcon(doc, b.kind, "sra-lb-kind-big"),
          el(doc, "div", { class: "sra-lb-head-main" }, el(doc, "div", { class: "sra-lb-title" }, b.title), el(doc, "div", { class: "sra-lb-desc" }, b.description), meta),
          el(doc, "button", { class: "sra-link", onclick: () => openRA(b.url) }, "View on RetroAchievements")),
        you, el(doc, "div", { class: "sra-lb-podium-slot" }),
        el(doc, "div", { class: "sra-lb-thead", role: "row" }, ["Rank", "Player", b.kind === "time" ? "Time" : "Score", "Date"].map((h) => el(doc, "div", { role: "columnheader" }, h))),
        table);
      table.replaceChildren(el(doc, "div", { class: "sra-muted sra-lb-loading" }, "Loading standings…"));
      let first;
      try { first = await page(b, 0); } catch (e) {
        if (mine === st.seq) table.replaceChildren(el(doc, "div", { class: "sra-error sra-lb-loading" },
          "Couldn't reach RetroAchievements. Try again in a moment.", el(doc, "button", { class: "sra-btn", onclick: () => drawBoard() }, "Try again")));
        throw e;
      }
      if (mine !== st.seq) return;
      if (b.total == null) meta.append(el(doc, "span", {}, `${num(first.total)} entries`));
      main.querySelector(".sra-lb-podium-slot").replaceWith(podium(first.entries) ?? el(doc, "div"));
      table.replaceChildren();
      if (!first.entries.length) {
        table.append(el(doc, "div", { class: "sra-muted sra-lb-empty" }, "No entries on this leaderboard yet."));
        main.onscroll = null;
        return;
      }
      // Pages load as the list scrolls; a jump to your rank skips ahead to the page around it, with a marker for the rows in between.
      let next = 0, loading = null, jumping = false;
      const more = safe(async () => {
        if (loading || jumping || next >= first.total || mine !== st.seq) return;
        const job = (async () => {
          const r = await page(b, next);
          if (mine !== st.seq) return;
          table.append(...r.entries.map(tableRow));
          next = r.entries.length < LB_PAGE ? first.total : next + r.entries.length;
        })();
        loading = job;
        try { await job; } finally { if (loading === job) loading = null; }
      });
      await more();
      main.onscroll = safe(() => { if (main.scrollTop + main.clientHeight > main.scrollHeight - 400) more(); });
      jump = safe(async () => {
        if (!b.mine?.rank || jumping) return;
        const offset = Math.floor((b.mine.rank - 1) / LB_PAGE) * LB_PAGE;
        jumping = true;
        try {
          if (loading) await loading.catch(() => {});
          if (mine !== st.seq) return;
          if (offset >= next) {
            const r = await page(b, offset);
            if (mine !== st.seq) return;
            if (offset > next) table.append(el(doc, "div", { class: "sra-lb-gap" }, `${num(offset - next)} more`));
            table.append(...r.entries.map(tableRow));
            next = r.entries.length < LB_PAGE ? first.total : offset + r.entries.length;
          }
        } finally { jumping = false; }
        const me = table.querySelector(".sra-lb-me");
        me?.scrollIntoView({ block: "center", behavior: "smooth" });
        me?.classList.remove("sra-lb-flash"); void me?.offsetWidth; me?.classList.add("sra-lb-flash");
      });
    });
    let jump = () => {};

    const title = Object.assign(el(doc, "div", { class: "sra-lb-dialog-title" }, el(doc, "img", { src: p.game.iconURL, alt: "" }),
      el(doc, "div", {}, el(doc, "div", {}, "Leaderboards"), el(doc, "div", { class: "sra-muted", title: p.game.title }, p.game.title))),
      { sraLabel: `Leaderboards — ${p.game.title}` });
    const node = overlay(doc, title,
      el(doc, "div", { class: "sra-lb-layout" }, el(doc, "div", { class: "sra-lb-side" }, el(doc, "div", { class: "sra-lb-side-top" }, search, tabs), list), main));
    node.firstElementChild.classList.add("sra-lb-dialog");
    node.sraClosed = () => { clearTimeout(timer); st.seq++; main.onscroll = null; };
    drawTabs();
    drawList();
    drawBoard();
    list.focus();
  });

  // ---------------------------------------------------------------- overlays
  let closeOverlay = null, dialogRequest = 0;
  const overlay = (doc, title, ...body) => {
    closeOverlay?.();
    dialogRequest++;
    const previousFocus = doc.activeElement;
    const onKey = safe((e) => {
      if (e.key !== "Escape" || e.isComposing) return;
      e.preventDefault();
      e.stopPropagation();
      if (node.sraBack) {
        if (e.target.matches?.(".sra-fields input")) e.target.blur();
        if (node.sraBack()) return;
      }
      close();
    });
    // A click outside closes it, but not a drag that starts inside, like selecting a field's text and letting go out here.
    let pressed = null;
    const node = el(doc, "div", { class: "sra-overlay", onmousedown: (e) => { pressed = e.target; }, onclick: (e) => { if (e.target === node && pressed === node) close(); } },
      el(doc, "div", { class: "sra-dialog" },
        el(doc, "div", { class: "sra-dialog-head" }, title, el(doc, "button", { class: "sra-btn", onclick: () => close() }, "Close")),
        ...body));
    const close = () => {
      if (closeOverlay !== close) return;
      dialogRequest++;
      node.remove();
      doc.removeEventListener("keydown", onKey, true);
      closeOverlay = null;
      node.sraClosed?.();
      if (previousFocus?.isConnected && doc.activeElement === doc.body) previousFocus.focus?.({ preventScroll: true });
    };
    doc.addEventListener("keydown", onKey, true);
    doc.body.append(node);
    closeOverlay = close;
    const dialog = node.firstElementChild;
    dialog.setAttribute("role", "dialog");
    dialog.setAttribute("aria-modal", "true");
    dialog.setAttribute("aria-label", typeof title === "string" ? title : title?.sraLabel ?? title?.textContent?.trim() ?? "Dialog");
    node.addEventListener("keydown", safe((e) => {
      if (e.key !== "Tab") return;
      const stops = [...dialog.querySelectorAll("button:enabled, input:enabled, select:enabled, textarea, [tabindex='0']")]
        .filter((n) => n.tabIndex >= 0 && n.getClientRects().length);
      const end = e.shiftKey ? stops.at(-1) : stops[0];
      if (e.target === (e.shiftKey ? stops[0] : stops.at(-1)) && end) { e.preventDefault(); end.focus(); }
    }));
    dialog.querySelector("button").focus();
    return node;
  };

  const openChooser = async (consoleId) => {
    const doc = steamUI.doc();
    if (!doc || !current) return;
    const page = current, appid = page.appid, shortcut = page.shortcut, mine = ++dialogRequest;
    let consoles;
    try { consoles = await call("consoles", {}, 5000); } catch (e) {
      if (disposed || mine !== dialogRequest || current !== page) return;
      overlay(doc, "Choose game", el(doc, "div", { class: "sra-dialog-body" }, notRunning(doc, () => openChooser(consoleId))));
      throw e;
    }
    if (disposed || mine !== dialogRequest || current !== page) return;
    const select = el(doc, "select", { "aria-label": "Console" }, el(doc, "option", { value: "" }, "Choose a console"),
      consoles.map((c) => el(doc, "option", { value: String(c.id) }, c.name)));
    if (consoleId) select.value = String(consoleId);
    const input = el(doc, "input", { type: "search", placeholder: "Search games", "aria-label": "Search games" });
    const results = el(doc, "div", { class: "sra-dialog-body", "aria-live": "polite" });
    let timer = null, seq = 0;
    const search = safe(async () => {
      const mine = ++seq, say = (text, className = "sra-muted") => results.replaceChildren(el(doc, "div", { class: className }, text));
      if (!select.value) return results.replaceChildren();
      say("Searching…");
      let hits;
      try { hits = await call("searchGames", { consoleId: Number(select.value), query: input.value }); } catch (e) {
        if (mine === seq) say("Couldn't get the list of games. Try again in a moment.", "sra-error");
        throw e;
      }
      if (mine !== seq || !results.isConnected) return;
      if (!hits.length) return say(input.value.trim() ? "No games found with this name." : "RetroAchievements has no games for this console yet.");
      results.replaceChildren(...hits.map((g) => el(doc, "button", { class: "sra-row sra-pick", onclick: async () => {
        if (input.disabled || current !== page || mine !== seq) return;
        input.disabled = select.disabled = true;
        say("Saving your choice…");
        let payload;
        try {
          payload = await call("chooseGame", { shortcut, gameId: g.gameId, consoleId: Number(select.value) }, 180000);
        } catch (e) {
          log("error", `chooseGame: ${e?.message ?? e}`);
          input.disabled = select.disabled = false;
          results.replaceChildren(el(doc, "div", { class: "sra-error" }, "Couldn't save your choice."), gameButton(doc, "Try again", search));
          input.focus();
          return;
        }
        if (disposed || pages.get(appid) !== page) return;
        if (results.isConnected) closeOverlay?.();
        const activeSession = sessions.get(appid);
        if (activeSession && activeSession.matched === null) { delete activeSession.backoff; activeSession.next = 0; }
        syncLibrary();
        syncPlaytimes(shortcut);
        // A new page: a reply still on its way is about the game this one replaces.
        pages.delete(appid);
        if (current?.appid === appid) { pages.set(appid, current = { ...current, community: null, lb: null }); render(payload); }
      } }, el(doc, "img", { src: g.iconURL, alt: "" }),
        el(doc, "div", { class: "sra-row-main" }, el(doc, "div", { class: "sra-row-title" }, g.title)),
        el(doc, "div", { class: "sra-row-side" }, `${g.numAchievements} achievements`))));
    });
    input.addEventListener("input", safe(() => {
      clearTimeout(timer);
      seq++;
      results.replaceChildren();
      timer = setTimeout(search, 300);
    }));
    select.addEventListener("change", () => { clearTimeout(timer); search(); });
    const node = overlay(doc, "Choose game", el(doc, "div", { class: "sra-search" }, select, input), results);
    node.firstElementChild.classList.add("sra-chooser");
    node.sraClosed = () => { seq++; clearTimeout(timer); };
    node.addEventListener("keydown", safe((e) => {
      if (e.isComposing || e.target === select) return;
      if (e.target === input && e.key === "Enter") { clearTimeout(timer); search(); return; }
      const down = e.key === "ArrowDown";
      if (!down && e.key !== "ArrowUp") return;
      if (e.target !== input && !results.contains(e.target)) return;
      e.preventDefault();
      const target = e.target === input ? results.querySelector("button") : down ? e.target.nextElementSibling : e.target.previousElementSibling ?? input;
      target?.focus();
    }));
    (select.value ? input : select).focus();
    search();
  };

  // ---------------------------------------------------------------- desktop games and artwork
  const desktopDialog = (doc, title, style, ...body) => {
    const node = overlay(doc, title, ...body);
    const dialog = node.firstElementChild;
    dialog.classList.add("sra-desktop", style);
    return node;
  };
  const gameIcon = (doc, id) => {
    const paths = {
      folder: "M3 5h7l2 3h9v12H3zM3 10h18", image: "M3 4h18v16H3ZM3 16l5-5 4 4 3-3 6 6M15.5 8h.1",
      edit: "M4 15L16 3l5 5L9 20l-6 1zM14 5l5 5", download: "M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4",
      clear: "M12 3a9 9 0 1 0 0 18 9 9 0 1 0 0-18M6 18 18 6", reset: "M4 11a8 8 0 1 1 2 7M4 5v6h6",
      heart: "M12 20 4 12C-2 4 8 0 12 7c4-7 14-3 8 5Z", plus: "M5 12h14M12 5v14",
      settings: "M10 2h4l.7 3 2 .9 2.7-1.4 2.1 3.6-2.3 2 .1 3.4 2.2 2-2 3.6-3-1.3-2 1.1L14 22h-4l-.8-3-2-1.1-2.8 1.3-2-3.6L4.6 14v-4L2.4 8.2l2-3.6 3 1.3 2-1ZM12 8.5a3.5 3.5 0 1 0 0 7 3.5 3.5 0 1 0 0-7",
    };
    const svg = doc.createElementNS("http://www.w3.org/2000/svg", "svg");
    const path = doc.createElementNS(svg.namespaceURI, "path");
    path.setAttribute("d", paths[id]);
    svg.append(path);
    for (const [k, v] of Object.entries({ width: 18, height: 18, viewBox: "0 0 24 24", fill: "none", stroke: "currentColor", "stroke-width": 1.8, "aria-hidden": true })) svg.setAttribute(k, v);
    return svg;
  };
  const gameButton = (doc, label, onclick, style = "sra-btn", icon) =>
    el(doc, "button", { class: style, onclick }, icon && gameIcon(doc, icon), label);
  const gameName = (it) => it.edit.name || it.title;
  const ps3Icon = (it, loaded) => it?.iconPath && (it.icon ??= call("ps3Icon", { path: it.iconPath }).then((src) => {
    it.localIcon = src ?? undefined;
    if (src) loaded?.(it);
  }, (e) => log("error", `ps3Icon: ${e?.message ?? e}`)));
  // Its covers, made when the game is looked at or added: the background picture alone is megabytes.
  const ps3Covers = (it, loaded) => it?.iconPath && !it.appid && (it.covers ??= (async () => {
    await ps3Icon(it, loaded);
    if (!it.localIcon) return;
    it.localArt = await ps3Art(it.localIcon, it.backgroundPath && await call("ps3Icon", { path: it.backgroundPath }, 60000));
    loaded?.(it);
  })().catch((e) => log("error", `ps3 covers: ${e?.message ?? e}`)));
  // Adds a found game with the name and artwork it was given, and returns `dressGame`'s answer. `added`: Steam can take a few
  // seconds to include the new shortcut in its own list.
  const addToSteam = async (it, added) => {
    const text = gameName(it), shortcut = { ...it.shortcut, name: text };
    const [r] = await addShortcuts([shortcut]);
    if (r.error || !r.appid) throw new Error(r.error || "Steam couldn't add this game.");
    added.push({ ...shortcut, appid: r.appid });
    it.appid = r.appid;
    it.status = "alreadyInSteam";
    if (it.manual || (!isPS3Game(it) && !isRecompGame(it))) it.statusText = "Already in Steam";
    artwork.edits.delete(it.id);
    if (it.manual) rememberManual(r.appid, true);
    const result = await dressGame(r.appid, text, { ...it.edit, artTitle: it.artTitle, ps3: isPS3Game(it) });
    if (isPS3Game(it) || isRecompGame(it)) syncLocal([{ ...shortcut, appid: r.appid }]);
    if (isPS3Game(it)) {
      for (const [kind, src] of Object.entries({ icon: it.localIcon, ...it.localArt })) {
        if (!src || it.edit.art?.[kind] !== undefined || (artwork.on && !result.missing.includes(kind))) continue;
        const m = /^data:image\/(\w+);base64,(.*)$/s.exec(src);
        if (!m) continue;
        const [, ext, data] = m;
        await setArt(r.appid, kind, { ext: ext.replace("jpeg", "jpg"), data, own: true });
        result.missing = result.missing.filter((k) => k !== kind);
      }
    }
    return result;
  };
  const isRunning = (appid) => (SteamUIStore.RunningApps ?? []).some((a) => a.appid === appid);
  // What Steam's own "Remove non-Steam game from your library" does, but the collections only once the game is gone. Returns whether it is.
  const removeFromSteam = async (appid, ps3, recomp) => {
    const overview = appStore.GetAppOverviewByAppID(appid), collections = (collectionStore.userCollections ?? []).filter((c) => c.bAllowsDragAndDrop && c.apps.has(appid));
    leaveGamePage([appid]);
    safe(() => SteamClient.Apps.RemoveShortcut(appid))();
    for (let i = 0; i < 50 && appStore.m_mapApps.has(appid); i++) await new Promise((done) => setTimeout(done, 100));
    const gone = !appStore.m_mapApps.has(appid);
    if (gone && overview) safe(() => collections.forEach((c) => c.AsDragDropCollection().RemoveApps([overview])))();
    if (gone && (ps3 || recomp)) {
      feedSteam(appid, null);
      forgetProgress(appid);
      if (ps3) {
        ps3Games.delete(appid);
        for (const [kind] of ART_KINDS) markOwn(appid, kind, false);
      } else {
        recompGames.delete(appid);
        removePlaytime(appid);
        savePlaytimes();
      }
    }
    if (gone) rememberManual(appid, false);
    syncLibrary();  // a game played on RetroAchievements gets its Install button back
    return gone;
  };
  const isPS3Game = (it) => it.emulator === "rpcs3";
  const isRecompGame = (it) => it.emulator === "recomp" || !!it.id?.startsWith("recomp:");
  // The shortcuts added with "Add game…". Add Games keeps listing them: the scan only knows an emulator's.
  const MANUAL_KEY = "sra-manual-games";
  const manualApps = new Set(storedRows(MANUAL_KEY).filter(Number.isInteger));
  let manualId = 0;
  const rememberManual = (appid, on) => {
    if (manualApps.has(appid) === on) return;
    on ? manualApps.add(appid) : manualApps.delete(appid);
    saveSetting(MANUAL_KEY, JSON.stringify([...manualApps]));
  };
  // Like Steam, quotes around a path. A target can also be a whole command, which stays as typed.
  const quotedPath = (text) => !text || text.includes('"') ? text : `"${text}"`;
  const LAUNCH_TIDY = { startDir: quotedPath, launchOptions: (text) => text.replace(/\s*\n\s*/g, " "),
    exe: (text) => /\s(--?\w|\/|run\s|[a-z]:[\\/])/i.test(text) && !/\.(app|exe|bat|cmd|sh|appimage)$/i.test(text) ? text : quotedPath(text) };
  const tidyLaunch = (shortcut) => Object.fromEntries(Object.entries(LAUNCH_TIDY).map(([key, tidy]) => [key, tidy(shortcut[key].trim())]));
  // The list's row for a file that was picked by hand. `info`: the app's answer about the file. `old`: the row that's being changed.
  const manualItem = (old, info, title, shortcut, tracked, draft) => {
    const it = old ?? { id: `manual:${++manualId}:${info.path}`, edit: {}, manual: true, status: "ready", statusText: "Ready" };
    const known = info.openers.find((c) => c.id === info.opener), openedBy = info.opener === "program" ? info.programName : known?.name;
    if (old && old.title !== title) { it.match = it.request = null; it.failed = false; delete it.edit.name; }
    return Object.assign(it, { title, file: info.path, folder: info.folder, shortcut: { name: title, ...shortcut }, tracked, consoleId: info.consoleId, consoleName: info.isProgram ? "Program" : info.consoleName,
      emulator: known && known.id, emulatorChoices: openedBy ? [{ id: known?.id ?? "program", name: openedBy }] : [], row: null, filterKey: null, draft: { ...draft } });
  };
  const gameFile = (it) => it.id.startsWith("rpcs3:") || it.id.startsWith("recomp:") ? it.statusText : it.id.startsWith("steam-") ? it.folder : it.id.split(/[\\/]/).pop();
  const fileURL = (pick) => pick?.data && `data:image/${pick.ext};base64,${pick.data}`;
  const gameImage = (it, kind) => {
    const pick = it.edit.art?.[kind];
    if (pick !== undefined) return fileURL(pick) || pick?.thumb || pick?.url;
    if (it.ra) {
      const url = libraryImage(it.ra, kind), image = it.match?.images[kind];
      return image?.url === url ? image?.thumb || url : url;  // the editor's list knows it by its thumbnail
    }
    if (it.appid) return (it.steam ??= artOf(it.appid))?.[kind] || undefined;
    const local = it.localArt?.[kind] ?? (["grid", "icon", "wide"].includes(kind) ? it.localIcon : undefined);
    const image = artwork.on && it.match?.images[kind];
    return image?.thumb || image?.url || local;
  };
  const gamePicture = (doc, src, style, fallback) => {
    const box = el(doc, "div", { class: style });
    const empty = () => box.replaceChildren(fallback ?? gameIcon(doc, "image"));
    if (src) box.append(el(doc, "img", { src, alt: "", onerror: empty })); else empty();
    return box;
  };

  // Selection, search and tab changes can all overtake a network reply. Only update the still-mounted view.
  const gameDetails = (doc, pane, it, actions) => {
    const { back, fields, report } = actions;
    // There is no Save button, so the editor says why.
    const saved = el(doc, "div", { class: "sra-muted sra-row-main", role: "status" });
    let savedTimer;
    const rest = () => { saved.textContent = "Changes are saved as you make them"; saved.classList.remove("sra-ok"); };
    const change = (rematch) => {
      it.filterKey = null;
      actions.change(rematch);
      saved.textContent = "Saved";
      saved.classList.add("sra-ok");
      clearTimeout(savedTimer);
      savedTimer = setTimeout(rest, 2000);
    };
    rest();
    const link = (label, fn, icon) => gameButton(doc, label, fn, "sra-link", icon);
    const remove = () => actions.remove && gameButton(doc, "Remove from Steam", actions.remove, "sra-btn sra-danger");
    const heading = el(doc, "div", { class: "sra-game-heading sra-cut" }, gameName(it));
    const matched = el(doc, "div", { class: "sra-row-main sra-cut" });
    const prefix = el(doc, "span", {}, "Matched to");
    const matchLine = el(doc, "div", { class: "sra-line sra-match" }, prefix, matched, link("Wrong game?", () => search()));
    let kind = "grid", mode, previous, refreshArt, goBack, saving = false;
    const update = () => {
      heading.textContent = heading.title = gameName(it);
      const g = it.edit.game ?? it.match?.game;
      prefix.hidden = !g;
      matched.textContent = matched.title = g ? g.name + (g.year ? ` (${g.year})` : "")
        : it.failed ? "Artwork unavailable" : it.match ? "No match found" : "Looking up…";
      refreshArt?.();
    };
    const display = (view, exit, ...children) => {
      mode = view;
      goBack = exit;
      pane.classList.toggle("sra-editor", view === "editor");
      pane.replaceChildren(...children.filter(Boolean));
      pane.scrollTop = 0;
      update();
    };
    const preview = (focus = true) => {
      const scene = el(doc, "div", { class: "sra-scene" }), about = el(doc, "div", { class: "sra-muted" });
      refreshArt = () => {
        if (it.ra) about.textContent = library.removed.has(it.ra.gameId) ? "Hidden from your Steam library. Check its box to show it."
          : "Click Install on its page in Steam to pick the ROM and add it.";
        const logo = gameImage(it, "logo");
        const hero = gamePicture(doc, gameImage(it, "hero"), "sra-banner", logo ? "" : gameName(it));
        if (logo) hero.append(el(doc, "img", { class: "sra-logo", src: logo, alt: "", onerror: (e) => e.target.remove() }));
        scene.replaceChildren(gamePicture(doc, gameImage(it, "grid"), "sra-poster"),
          el(doc, "div", { class: "sra-game-page", "aria-hidden": "true" }, hero,
            el(doc, "div", { class: "sra-line" }, el(doc, "span", { class: `sra-play${it.ra ? " sra-get" : ""}` }, it.ra ? "INSTALL" : "▶  PLAY"), gameIcon(doc, "settings"), gameIcon(doc, "heart"))));
      };
      const edit = gameButton(doc, "Edit details and artwork", () => editor(), "sra-btn", "edit");
      display("preview", back, el(doc, "div", { class: "sra-line" },
        el(doc, "div", { class: "sra-row-main" }, heading, it.folder && el(doc, "div", { class: "sra-muted sra-cut", title: it.file ?? it.id }, gameFile(it))),
        el(doc, "div", { class: "sra-muted" }, it.ra ? it.statusText : it.appid ? "Already in Steam" : "Steam library preview")), scene,
        fields?.(it), actions.hint?.(it), matchLine, it.ra && about,
        el(doc, "div", { class: "sra-line sra-edit-actions" }, edit, remove(), back && link("Back to list", back)));
      if (focus) edit.focus();
    };
    const search = () => {
      previous = mode === "editor" ? editor : preview;
      refreshArt = null;
      const results = el(doc, "div");
      let timer, seq = 0;
      const run = safe(async () => {
        const query = input.value.trim(), mine = ++seq;
        if (!results.isConnected || !query) return;
        results.textContent = "Searching…";
        try {
          const hits = await call("artworkSearch", { query }, 30000);
          if (!results.isConnected || mine !== seq) return;
          results.replaceChildren(...hits.map((g) => el(doc, "button", { class: "sra-btn sra-hit", onclick: () => {
            it.edit.game = g;
            change(true);
            previous();
          } }, el(doc, "span", { class: "sra-row-main sra-cut" }, g.name), String(g.year ?? ""))));
          if (!hits.length) results.textContent = "No games found.";
        } catch (e) {
          if (results.isConnected && mine === seq) { results.replaceChildren(); report(artError(e), run); }
        }
      });
      const input = el(doc, "input", { class: "sra-input", type: "search", value: it.edit.name || it.artTitle || it.title, "aria-label": "Search SteamGridDB",
        oninput: () => { clearTimeout(timer); seq++; results.replaceChildren(); timer = setTimeout(run, 300); },
        onkeydown: (e) => {
          if (e.key === "Enter") { clearTimeout(timer); run(); }
          if (e.key === "ArrowDown") results.firstElementChild?.focus();
        } });
      display("search", previous, el(doc, "div", { class: "sra-line" }, el(doc, "div", { class: "sra-game-heading" }, "Find a different game"), link("Back", () => previous())),
        el(doc, "label", { class: "sra-search-game" }, "Search SteamGridDB", input), results);
      input.focus(); input.select(); run();
    };

    const editor = () => {
      const field = (key, label, initial) => {
        const input = el(doc, "input", { class: "sra-input", value: initial, placeholder: key === "name" ? it.title : "Optional", spellcheck: "false",
          onkeydown: (e) => { if (e.key === "Enter") { input.blur(); input.focus(); } },
          onchange: () => {
            const value = input.value.trim();
            if (key === "name" && !value) { input.value = gameName(it); return; }
            if (it.appid) {
              if (key === "name") SteamClient.Apps.SetShortcutName(it.appid, value);
              else SteamClient.Apps.SetShortcutSortAs(it.appid, value);
            }
            it.edit[key] = value;
            input.value = value;
            change(key === "name" && !it.edit.game && !it.ra);
          } });
        return el(doc, "label", {}, label, input);
      };
      const grid = el(doc, "div");
      const note = el(doc, "div", { class: "sra-muted sra-cut", role: "status" });
      const tabs = el(doc, "div", { class: "sra-art-tabs" }, ART_KINDS.map(([k, label]) =>
        gameButton(doc, label, () => { kind = k; update(); }, "sra-art-tab")));
      let options, loaded, painted, seq = 0;
      const apply = async (pick, reset = false) => {
        if (saving) return;
        const k = kind;
        saving = true;
        update();
        try {
          if (it.appid) { await setArt(it.appid, k, pick); it.steam = null; }
          const art = it.edit.art ??= {};
          if (reset && !it.appid) delete art[k]; else art[k] = pick;
          change(false);
        } catch (e) {
          report(pick?.url ? artError(e) : "Steam couldn't change this image.", () => { if (kind === k && grid.isConnected) apply(pick, reset); });
        } finally { saving = false; if (grid.isConnected) update(); }
      };
      const file = gameButton(doc, "Use my own image…", async () => {
        if (saving || file.disabled) return;
        const k = kind;
        file.disabled = true;
        let pick;
        try { pick = await call("chooseArtworkFile", { kind }, 600000); }
        catch (_) { if (grid.isConnected) report("Couldn't open the file picker. Check that the app is running."); return; }
        finally { file.disabled = saving; }
        if (!grid.isConnected || kind !== k) return;
        if (pick.error) report(pick.error); else if (pick.data) await apply(pick);
      }, "sra-btn", "folder");
      const clear = gameButton(doc, "Leave empty", () => apply(null), "sra-btn", "clear");
      const reset = link("Reset to automatic", () => apply(it.match?.images[kind], true), "reset");
      const paint = () => {
        const current = gameImage(it, kind), pick = it.edit.art?.[kind];
        const empty = pick === null || (pick === undefined && it.appid && artwork.empty.has(`${it.appid}:${kind}`));
        note.textContent = saving ? "Applying image…" : empty ? "Left empty" : pick?.name || (pick ? "Selected image" : it.appid
          ? current ? "Current image in Steam" : "No image in Steam" : artwork.on || current ? `Using the automatic ${ART_KINDS.find(([k]) => k === kind)[1].toLowerCase()}` : "Choose an image to add it to Steam");
        resetAll.hidden = !Object.keys(it.edit).length;
        file.disabled = clear.disabled = saving;
        reset.hidden = !artwork.on && !it.appid && !it.ra;  // nothing's automatic then, and "Leave empty" takes a picked image away
        reset.disabled = saving || (it.appid ? !it.match?.images[kind] : pick === undefined);
        if (painted && painted.options === options && painted.current === current && painted.kind === kind) return;
        painted = { options, current, kind };
        const tiles = [...(options ?? [])];
        if (current && !tiles.some((o) => (o.thumb || o.url) === current)) tiles.unshift({ thumb: current });
        const focus = grid.contains(doc.activeElement) && [...grid.children].indexOf(doc.activeElement);
        grid.replaceChildren(...tiles.map((o, i) => {
          const src = o.thumb || o.url, active = src === current;
          const title = [active ? "Current image" : `Image ${i + 1}`, o.width && `${o.width} × ${o.height}`, o.author].filter(Boolean).join(" · ");
          return el(doc, "button", { class: "sra-art-thumb", title, "aria-label": title, "aria-pressed": String(active),
            onclick: () => { if (!active && o.url) return apply(o); } },
            el(doc, "img", { src, alt: "", loading: "lazy", onerror: (e) => { e.target.replaceWith(gameIcon(doc, "image")); } }));
        }));
        if (!options) for (let i = 0; i < 3; i++) grid.append(el(doc, "div", { class: "sra-art-thumb sra-loading" }));
        else if (!options.length) grid.append(el(doc, "div", { class: "sra-muted" }, "No alternatives found. Choose a file or try a different game."));
        if (focus !== false) grid.children[focus]?.focus({ preventScroll: true });
      };
      refreshArt = safe(async () => {
        const gameId = (it.edit.game ?? it.match?.game)?.id;
        const key = `${gameId ?? (it.failed || it.match ? "none" : "loading")}:${kind}`;
        if (loaded === key) { paint(); return; }
        loaded = key;
        const mine = ++seq;
        grid.className = `sra-art-grid sra-art-k-${kind}`;
        grid.scrollTop = 0;
        ART_KINDS.forEach(([k], i) => tabs.children[i].setAttribute("aria-pressed", String(k === kind)));
        options = !gameId && (it.failed || it.match) ? [] : null;
        paint();
        if (!gameId) return;
        try {
          const hits = await call("artworkOptions", { gameId, kind }, 30000);
          if (grid.isConnected && mine === seq) { options = hits; paint(); }
        } catch (e) {
          if (!grid.isConnected || mine !== seq) return;
          options = []; paint();
          report(artError(e), () => { loaded = null; update(); });
        }
      });
      const overview = it.appid && appStore.GetAppOverviewByAppID(it.appid);
      const exit = () => back ? back() : preview();
      const resetAll = link("Reset game", () => {
        it.edit = {};
        artwork.edits.delete(it.id);
        change(true);
        editor();
      });
      display("editor", exit, el(doc, "div", { class: "sra-line" }, saved, it.appid ? remove() : resetAll, gameButton(doc, "Done", exit)),
        el(doc, "div", { class: "sra-fields" }, field("name", "Name", gameName(it)),
          field("sortName", "Sort name", it.edit.sortName ?? (overview?.has_custom_sort_as ? overview.custom_sort_as_display : ""))),
        matchLine, tabs, note, grid, el(doc, "div", { class: "sra-line" }, file, clear, reset));
      pane.querySelector("input").focus();
    };
    if (actions.edit) editor(); else preview(false);
    return { update, back: () => { if (!goBack) return false; goBack(); return true; } };
  };
  const openArtwork = safe((appid, name) => {
    const doc = desktopDoc();
    if (doc && appid) gamesDialog(doc, { id: `steam-${appid}`, title: name ?? "", appid, edit: {} });
  });

  // ---------------------------------------------------------------- settings and add games (desktop library only)
  // Opened from outside (the Mac menu, first run) through pendingOpen, so tick() has settled the page and won't close them.
  let pendingOpen = null;
  const desktopDoc = () => { const s = steamUI.surface(); return s && !s.bpm ? s.doc : null; };
  const head = (doc, text) => el(doc, "div", { class: "sra-head" }, text);
  // Nothing of the last account's stays: not in Steam's own achievement stores, nor in a reply still on its way (`load` checks for the page it was for).
  // PS3 games have nothing to do with the account: theirs stays, and one that's running goes on being watched.
  const startOver = (blank) => {
    current = { ...current, payload: null, ...blank };
    pages.set(current.appid, current);
    load(current.appid, "getPanel");
  };
  const signedInChanged = () => {
    accountVersion++;
    clearTimeout(playtimeRetry);
    for (const id of [...steamAchievements.keys()]) if (!isLocal(seeded.get(id)?.payload)) feedSteam(id, null);
    for (const id of new Set([...selectedView.keys(), ...pendingViews.keys(), ...[...setMounts.values()].map((m) => m.appid)])) if (!isLocal(seeded.get(id)?.payload)) clearSetsFor(id);
    for (const id of playtimes.keys()) removePlaytime(id);
    for (const id of [...unlocks.keys()]) if (!progress.get(id)?.local) noteUnlocks(id, null);
    savePlaytimes();
    for (const [id, s] of sessions) if (!s.local) sessions.delete(id);
    [stripData, lbFresh].forEach((kept) => kept.clear());
    forgetLibrary();
    syncPlaytimes();
    syncLibrary();
    pages.clear();
    if (current && !isLocal(current.payload)) { removePanel(); startOver({ community: null, lb: null }); }
    else if (current) pages.set(current.appid, current);
  };
  // The PS3's own trophies, out of its firmware's file (a PlayStation resource file, RCO): a compressed table with each picture's name, place
  // and size, then the pictures, compressed one by one. They're 100 x 100 in GIM files, as DXT5: 4 x 4 blocks of an alpha part and a colour part.
  const inflate = async (bytes) => new DataView(await new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream("deflate"))).arrayBuffer());
  const firmwareIcons = async (base64) => {
    const file = Uint8Array.from(atob(base64), (x) => x.charCodeAt(0)), head = new DataView(file.buffer);
    const table = await inflate(file.subarray(0xb0, 0xb0 + head.getUint32(0xa4)));
    const text = new TextDecoder("latin1").decode(table), names = head.getUint32(0x40) - 0xa4, pictures = head.getUint32(0x80);
    const icon = async (grade) => {
      const idx = text.indexOf(`\0trophy128_tex_grade_${grade.toLowerCase()}\0`);
      if (idx < 0) throw new Error(`missing ${grade} trophy icon`);
      const name = idx + 1 - names;
      let at = 0;
      while (table.getUint32(at) !== 0x04010000 || table.getUint32(at + 4) !== name) at += 4;  // past the end throws
      const start = pictures + table.getUint32(at + 48), gim = await inflate(file.subarray(start, start + table.getUint32(at + 44)));
      const width = gim.getUint16(0x48), height = gim.getUint16(0x4a);
      if (gim.getUint16(0x44) !== 10 || !width || !height || width > 256 || height > 256 || 0x80 + Math.ceil(width / 4) * Math.ceil(height / 4) * 16 > gim.byteLength) throw new Error("not a trophy in DXT5");
      const [n, g] = drawing(width, height), image = g.createImageData(width, height);
      let block = 0x80;
      for (let y = 0; y < height; y += 4) for (let x = 0; x < width; x += 4, block += 16) {
        const a = [gim.getUint8(block), gim.getUint8(block + 1)], c = [8, 10].map((o) => { const v = gim.getUint16(block + o, true); return [(v >> 11) * 255 / 31, (v >> 5 & 63) * 255 / 63, (v & 31) * 255 / 31]; });
        const steps = a[0] > a[1] ? 7 : 5;
        for (let i = 1; i < steps; i++) a.push(((steps - i) * a[0] + i * a[1]) / steps);
        if (steps === 5) a.push(0, 255);
        for (const i of [1, 2]) c.push(c[0].map((v, k) => ((3 - i) * v + i * c[1][k]) / 3));
        const alphas = gim.getBigUint64(block, true) >> 16n, colours = gim.getUint32(block + 12, true);
        for (let i = 0; i < 16; i++) if (x + i % 4 < width && y + (i >> 2) < height)
          image.data.set([...c[colours >>> 2 * i & 3], a[Number(alphas >> BigInt(3 * i) & 7n)]], ((y + (i >> 2)) * width + x + i % 4) * 4);
      }
      g.putImageData(image, 0, 0);
      return [grade, n.toDataURL()];
    };
    return Object.fromEntries(await Promise.all(Object.keys(TROPHIES).map(icon)));
  };
  // Off, without firmware, or with one that can't be read: the drawn ones.
  const refreshCSS = () => {
    for (const doc of [steamUI.doc(), ...overlayDocs()]) { const s = doc?.querySelector("style[data-sra]"); if (s) s.textContent = cssText(); }
  };
  let iconsAsked = 0;  // reading them takes a moment: an answer from before the switch was flipped again is dropped
  const loadTrophyIcons = async () => {
    const asked = ++iconsAsked;
    while (!disposed && !appStore.m_bIsInitialized) await new Promise((r) => setTimeout(r, 500));
    if (disposed || asked !== iconsAsked) return;
    const file = await call("ps3TrophyIcons", { shortcuts: await listShortcuts() });
    const icons = file ? await firmwareIcons(file).catch((e) => { log("error", `trophy icons: ${e?.message ?? e}`); return TROPHIES; }) : TROPHIES;
    if (disposed || asked !== iconsAsked) return;
    trophyIcons = icons;
    refreshCSS();
  };
  // A local provider's folder, user, or trophy-style switch changed: drop its cached state and resync.
  const resetProvider = async (which = "rpcs3") => {
    const spec = PROVIDERS[which] ?? {};
    const match = (p) => p?.provider === which;
    bumpGen(which);
    for (const [id, v] of [...seeded]) if (match(v.payload)) feedSteam(id, null);
    for (const [id, session] of sessions) {
      const sameProvider = session.provider ? session.provider === which
        : (which === "rpcs3" ? !!session.ps3 : (!!session.local && !session.ps3 && !session.community));
      if (sameProvider) sessions.delete(id);
    }
    const games = providerGames(which);
    for (const id of games) {
      forgetProgress(id);
      if (spec.hasPlaytime) removePlaytime(id);
    }
    games.clear();
    if (spec.hasPlaytime) savePlaytimes();
    for (const [id, page] of [...pages]) if (!page.payload || match(page.payload)) pages.delete(id);
    if (current && (!current.payload || match(current.payload))) {
      removePanel();
      startOver(spec.pageKey ? { [spec.pageKey]: null } : {});  // one that's still loading could be theirs
    }
    refreshCSS();
    spec.refresh?.();
    await syncLocal(await listShortcuts());
  };
  const ps3Changed = resetProvider;

  // navigator.clipboard exists in Steam's desktop window (checked 2026-11-09) but needs that window focused; execCommand is the fallback.
  const copyText = async (doc, area) => {
    try { await doc.defaultView.navigator.clipboard.writeText(area.value); return true; } catch (_) {}
    try { area.focus(); area.select(); return doc.execCommand("copy"); } catch (_) { return false; }
  };

  // The buttons outlive the app. Without this, a click on one while it isn't running did nothing.
  const notRunning = (doc, retry) => [el(doc, "div", { class: "sra-error" }, "Steam RetroAchievements isn't answering. Open the app, then try again."),
    el(doc, "div", { class: "sra-actions" }, el(doc, "button", { class: "sra-btn", onclick: retry }, "Try Again"))];
  // The catalog is independent of ownership. Only a local installation can be active.
  const communityInstalled = (id) => appStore.GetAppOverviewByAppID(id)?.installed === true;
  const changing = new Set(), communityErrors = new Map();
  let communityInterval = null, gallery = null;
  const syncCommunity = () => {
    for (const game of communityGames.values()) {
      const id = game.appid, installed = communityInstalled(id);
      const active = installed && game.enabled;
      if (active && !activeCommunity.has(id)) {
        activeCommunity.add(id);
        loadForOverlay(id, "getPanel");  // also updates the library tile before its page opens
      } else if (!active && activeCommunity.delete(id)) {
        sessions.delete(id);
        pages.delete(id);
        feedSteam(id, null);
        if (current?.appid === id) { removePanel(); current = null; }
        if (!installed) call("localStop", { shortcut: { appid: id, name: game.title, exe: game.exe, launchOptions: "" } }).catch(() => {});
      }
      if (gallery?.isConnected) gallery.cards.get(id)?.(game, installed, active);
    }
    if (activeCommunity.size && communityInterval === null) communityInterval = setInterval(() => pollUnlocks(true), 200);
    if (!activeCommunity.size && communityInterval !== null) { clearInterval(communityInterval); communityInterval = null; }
  };
  const acceptCommunity = (games) => {
    if (disposed) return;
    for (const game of games) communityGames.set(game.appid, game);
    syncCommunity();
  };
  const toggleCommunity = async (appid) => {
    if (!communityInstalled(appid) || changing.has(appid)) return;
    const enabled = !activeCommunity.has(appid);
    changing.add(appid);
    communityErrors.delete(appid);
    syncCommunity();
    try {
      acceptCommunity(await call("configureCommunity", { appid, enabled }, 120000));
    } catch (e) {
      const msg = String(e?.message ?? "");
      const friendly = msg === "community:unavailable" ? "Couldn’t find this game’s Steam install or reach GitHub. Check your connection and try again."
        : msg === "community:invalidPackage" ? "Downloaded package failed verification. Try again later."
        : msg === "community:busy" ? "Already updating this game. Wait a moment."
        : msg === "community:reader" ? "Couldn’t start the achievement reader. Check the log for details."
        : enabled ? "Couldn’t enable. Try again." : "Couldn’t disable. Try again.";
      communityErrors.set(appid, friendly);
    } finally {
      changing.delete(appid);
      if (!disposed) syncCommunity();
    }
  };
  const communityGallery = (doc) => {
    const grid = el(doc, "div", { class: "sra-community-grid" });
    grid.cards = new Map();
    for (const { appid, title, count } of communityGames.values()) {
      const status = el(doc, "span", { class: "sra-cover-status", role: "status" });
      const cover = el(doc, "button", { type: "button", class: "sra-community-cover", "aria-label": title, onclick: () => toggleCommunity(appid) },
        el(doc, "span", { class: "sra-cover-art" },
          el(doc, "img", { alt: title, loading: "lazy", draggable: "false", src: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/" + appid + "/library_600x900.jpg" }),
          el(doc, "span", { class: "sra-cover-check", "aria-hidden": true }, "✓")),
        el(doc, "span", { class: "sra-cover-title" }, title),
        el(doc, "span", { class: "sra-muted" }, count + " achievements"), status);
      let last;
      grid.cards.set(appid, (game, installed, active) => {
        const busy = changing.has(appid), error = communityErrors.get(appid);
        const label = !installed ? "Not installed" : busy ? active ? "Disabling…" : game.cached ? "Enabling…" : "Downloading…"
          : error || (active ? "Enabled" : game.cached ? "Enable" : "Download & enable");
        const key = [label, active, busy].join();
        if (last === key) return;
        last = key;
        cover.disabled = !installed || busy;
        cover.setAttribute("aria-pressed", active);
        cover.setAttribute("aria-busy", busy);
        cover.setAttribute("aria-description", label);
        cover.title = !installed ? "Install this game in Steam to enable achievements" : active ? "Disable community achievements" : label;
        status.textContent = label;
        status.classList.toggle("sra-error", !!error && installed);
      });
      grid.append(cover);
    }
    return grid;
  };
  let lastSettingsSection = null;
  const openSettings = safe(async (back, start = lastSettingsSection) => {
    const doc = desktopDoc();
    if (!doc) { pendingOpen = () => openSettings(back, start); return; }
    ensureStyle(doc);
    const body = el(doc, "div", { class: "sra-dialog-body" }, el(doc, "div", { class: "sra-muted" }, "Loading…"));
    const node = desktopDialog(doc, "Steam RetroAchievements", "sra-settings", body);
    if (back) {
      node.querySelector("button").before(gameButton(doc, "Back to Add Games", back, "sra-link"));
      node.sraBack = () => { back(); return true; };
    }
    let sections = new Map(), active = start, drawSeq = 0;
    const select = (id) => {
      active = lastSettingsSection = id;
      for (const [key, { tab, panel }] of sections) {
        tab.setAttribute("aria-selected", key === id);
        tab.tabIndex = key === id ? 0 : -1;
        panel.hidden = key !== id;
      }
      sections.get(id).tab.focus();
    };
    const menu = el(doc, "div", { role: "tablist", "aria-label": "Settings", "aria-orientation": "vertical", onkeydown: (e) => {
      const ids = [...sections.keys()];
      const i = ids.indexOf(active);
      const next = { ArrowUp: i - 1, ArrowDown: i + 1, Home: 0, End: ids.length - 1 }[e.key];
      if (next === undefined) return;
      e.preventDefault();
      e.stopPropagation();
      select(ids[(next + ids.length) % ids.length]);
    } });
    const draw = safe(async () => {
      const mine = ++drawSeq;
      const s = await call("settings", { shortcuts: await listShortcuts() }).catch((e) => {
        if (mine === drawSeq && node.isConnected) body.replaceChildren(...notRunning(doc, draw));
        throw e;
      });
      await communityReady;
      await call("communityGames").then(acceptCommunity).catch(() => {});
      if (!node.isConnected || mine !== drawSeq) return;
      // Keep unchanged panels mounted, including a partly filled sign-in form or open diagnostics.
      const previous = sections;
      sections = new Map();
      const section = (id, label, data, kids) => {
        const key = "sra-settings-" + id;
        let item = previous.get(id);
        if (!item) {
          const tab = el(doc, "button", { id: key + "-tab", role: "tab", "aria-controls": key, onclick: () => select(id) }, label);
          const panel = el(doc, "div", { id: key, role: "tabpanel", "aria-labelledby": tab.id, class: "sra-form" });
          item = { tab, panel };
        }
        sections.set(id, item);
        const version = JSON.stringify(data);
        if (item.version !== version) {
          const { panel } = item;
          const focus = panel.contains(doc.activeElement) && doc.activeElement;
          const top = panel.scrollTop;
          panel.replaceChildren(...kids);
          panel.scrollTop = top;
          if (focus) {
            const name = focus.getAttribute("aria-label");
            const match = name && [...panel.querySelectorAll("[aria-label]")].find((n) => n.getAttribute("aria-label") === name);
            (match || item.tab).focus({ preventScroll: true });
          }
          item.version = version;
        }
        return item;
      };
      const account = [head(doc, "RetroAchievements")];
      if (s.username) {
        const error = el(doc, "div", { class: "sra-error", role: "alert" });
        const signOut = el(doc, "button", { class: "sra-btn", onclick: async () => {
          signOut.disabled = true;
          error.textContent = "";
          try { await call("signOut"); signedInChanged(); draw(); }
          catch (_) { error.textContent = "Couldn't sign out. Check that the app is running and try again."; signOut.disabled = false; }
        } }, "Sign Out");
        account.push(el(doc, "div", { class: "sra-actions sra-account" }, el(doc, "span", {}, `Signed in as ${s.username}`), signOut), error);
      } else {
        const user = el(doc, "input", { class: "sra-input", placeholder: "Your RetroAchievements username", autocomplete: "off", spellcheck: "false" });
        const key = el(doc, "input", { class: "sra-input", type: "password", placeholder: "Paste your Web API key", autocomplete: "off" });
        const error = el(doc, "div", { class: "sra-error", role: "alert" });
        const submit = el(doc, "button", { class: "sra-btn sra-primary", type: "submit" }, "Sign In");
        account.push(el(doc, "form", { onsubmit: async (e) => {
          e.preventDefault();
          if (submit.disabled) return;
          if (!user.value.trim() || !key.value.trim()) { error.textContent = "Enter your username and Web API key."; return; }
          submit.disabled = true;
          error.textContent = "";
          const r = await call("signIn", { username: user.value, apiKey: key.value }, 60000)
            .catch(() => ({ error: "Steam RetroAchievements isn't answering. Open the app, then try again." })).finally(() => { submit.disabled = false; });
          if (r.error) { error.textContent = r.error; return; }
          signedInChanged();
          draw();
        } },
        el(doc, "label", {}, "Username", user), el(doc, "label", {}, "Web API key", key),
        el(doc, "button", { class: "sra-link", type: "button", onclick: () => call("openURL", { url: "https://retroachievements.org/settings?tab=applications" }) }, "Find your Web API key"),
        error, el(doc, "div", { class: "sra-actions" }, submit)));
        account.push(el(doc, "div", { class: "sra-muted sra-account-note" }, s.recomp ? "RPCS3 trophies and Recomp achievements work without signing in." : "RPCS3 trophies work without signing in. Choose Add Games to get started."));
      }
      const boardsState = el(doc, "span", {}, showBoards ? "On" : "Off");
      const boards = el(doc, "input", { type: "checkbox", role: "switch", "aria-label": "Show leaderboards", onchange: () => {
        setLeaderboards(boards.checked);
        boardsState.textContent = showBoards ? "On" : "Off";
      } });
      boards.checked = showBoards;
      account.push(head(doc, "Leaderboards"), el(doc, "label", { class: "sra-line sra-toggle" }, el(doc, "div", { class: "sra-row-main" }, "Show leaderboards",
        el(doc, "div", { class: "sra-muted" }, "On game pages and the achievements page, with a pop-up for each new best. Applies to all games.")), boardsState, boards));
      const accountPanel = section("account", "Account", [s.username, !!s.recomp, showBoards], account).panel;
      if (!s.username) accountPanel.querySelector(".sra-account-note").hidden = !s.ps3?.path && !s.recomp;
      const library = [head(doc, "Activity"), el(doc, "div", { class: "sra-muted" }, "What shows in the Activity section. Applies to all games."), ...[...ACTIVITY_PARTS, FRIENDS_PART].map(([part, title, detail]) => {
        const state = el(doc, "span", {}, activity[part] ? "On" : "Off");
        const input = el(doc, "input", { type: "checkbox", role: "switch", "aria-label": title, onchange: () => { setActivity(part, input.checked); state.textContent = input.checked ? "On" : "Off"; } });
        input.checked = activity[part];
        return el(doc, "label", { class: "sra-line sra-toggle" }, el(doc, "div", { class: "sra-row-main" }, title, el(doc, "div", { class: "sra-muted" }, detail)), state, input);
      })];
      const state = el(doc, "span", {}, artwork.on ? "On" : "Off");
      const art = el(doc, "input", { type: "checkbox", role: "switch", "aria-label": "Download artwork for games", onchange: () => {
        setArtwork(art.checked);
        state.textContent = art.checked ? "On" : "Off";
      } });
      art.checked = artwork.on;
      library.push(head(doc, "Artwork"), el(doc, "label", { class: "sra-line sra-toggle" },
        el(doc, "div", { class: "sra-row-main" }, "Download artwork for games",
          el(doc, "div", { class: "sra-muted" }, "Preview artwork from SteamGridDB and download it when you add games. You can always choose your own images.")), state, art));
      section("library", "Library", [activity, artwork.on], library);
      if (communityGames.size) {
        gallery = previous.get("community")?.grid ?? communityGallery(doc);
        section("community", "Community Achievements", null, [head(doc, "Community Achievements"),
          el(doc, "div", { class: "sra-muted" }, "Select an installed game to download its achievements. Select it again to turn off tracking and keep your progress."),
          gallery]).grid = gallery;
        node.sraClosed = () => { gallery = null; };
      }
      const emulatorError = el(doc, "div", { class: "sra-error", role: "alert" });
      const locate = async (e) => {
        emulatorError.textContent = "";
        const r = await call("locateEmulator", { emulator: e.id }, 600000)
          .catch(() => ({ error: "Couldn't open the emulator picker. Check that the app is running." }));
        if (r.error) emulatorError.textContent = r.error;
        else if (r.path) { draw(); if (e.id === "rpcs3") safe(ps3Changed)(); }
      };
      section("emulators", "Emulators", s.emulators, [head(doc, "Emulators"), ...s.emulators.map((e) => el(doc, "div", { class: "sra-emulator", title: e.path ?? "" }, e.name,
        el(doc, "span", { class: e.installed ? "sra-ok" : "sra-muted" }, e.installed ? "Installed" : "Not found"),
        el(doc, "button", { class: "sra-link", "aria-label": `Locate ${e.name}`, onclick: () => locate(e) }, e.installed ? "Change…" : "Locate…"),
        e.chosen && el(doc, "button", { class: "sra-link", "aria-label": `Find ${e.name} automatically`, onclick: async () => {
          try { await call("forgetEmulator", { emulator: e.id }); draw(); if (e.id === "rpcs3") safe(ps3Changed)(); }
          catch (_) { emulatorError.textContent = "Couldn't reset the emulator location. Check that the app can save your settings."; }
        } }, "Find automatically"))), emulatorError]);
      if (s.ps3) {
        const ps3Error = el(doc, "div", { class: "sra-error", role: "alert" });
        const savePS3 = safe(async (change) => {
          ps3Error.textContent = "";
          profiles.disabled = true;
          const result = await call("configurePS3", change).catch(() => ({ error: "Couldn't save the RPCS3 settings. Check that the app is running." }));
          profiles.disabled = false;
          if (result.error) { profiles.value = ps.profile ?? ""; ps3Error.textContent = result.error; return; }
          ps3Changed().catch((e) => log("error", `ps3: ${e?.message ?? e}`));
          draw();
        });
        const ps = s.ps3;
        const profiles = el(doc, "select", { class: "sra-input", "aria-label": "RPCS3 trophy profile", onchange: () => savePS3({ profile: profiles.value }) },
          el(doc, "option", { value: "" }, "Follow RPCS3" + (ps.active ? " · " + ps.active : "")),
          ps.profiles.map((u) => el(doc, "option", { value: u.id }, [u.name, u.id].filter(Boolean).join(" · "))));
        profiles.value = ps.profile ?? "";
        const icons = el(doc, "input", { type: "checkbox", role: "switch", "aria-label": "Use the PS3's own trophy icons", onchange: safe(async () => {
          ps3Error.textContent = "";
          icons.disabled = true;
          const result = await call("configurePS3", { consoleIcons: icons.checked })
            .catch(() => ({ error: "Steam RetroAchievements isn't answering. Open the app, then try again." }));
          icons.disabled = false;
          if (result.error) { ps3Error.textContent = result.error; icons.checked = !icons.checked; return; }
          iconsState.textContent = icons.checked ? "On" : "Off";
          await loadTrophyIcons();
        }) }), iconsState = el(doc, "span", {}, ps.consoleIcons && ps.firmware ? "On" : "Off");
        icons.checked = ps.consoleIcons && ps.firmware;
        icons.disabled = !ps.firmware;
        if (icons.checked && trophyIcons === TROPHIES) safe(loadTrophyIcons)();  // the firmware was installed since
        const styleState = el(doc, "span", {}, steamStyle ? "On" : "Off");
        const style = el(doc, "input", { type: "checkbox", role: "switch", "aria-label": "Show trophies as Steam achievements", onchange: () => {
          steamStyle = style.checked;
          saveSetting(STEAM_STYLE_KEY, steamStyle ? "1" : null);
          ps3Changed().catch((e) => log("error", `ps3: ${e?.message ?? e}`));
          draw();
        } });
        style.checked = steamStyle;
        section("ps3", "PlayStation 3", [ps, steamStyle, recompTrophies], [head(doc, "PlayStation 3 trophies"),
          el(doc, "div", { class: "sra-muted" }, "Read locally from RPCS3. No RetroAchievements account required."),
          el(doc, "div", { class: "sra-line" },
            el(doc, "div", { class: "sra-row-main" }, "RPCS3 data folder",
              ps.path && el(doc, "div", { class: "sra-muted sra-cut", title: ps.path }, ps.path)),
            el(doc, "button", { class: "sra-link", onclick: safe(async () => {
              const picked = await call("chooseFolder", {}, 600000).catch(() => { ps3Error.textContent = "Couldn't open the folder picker."; });
              if (picked?.path && node.isConnected) savePS3({ directory: picked.path });
            }) }, "Choose folder…"),
            ps.custom && el(doc, "button", { class: "sra-link", onclick: () => savePS3({ directory: "" }) }, "Automatic")),
          el(doc, "label", { class: "sra-line" }, "Trophy profile", profiles),
          el(doc, "label", { class: "sra-line sra-toggle" }, el(doc, "div", { class: "sra-row-main" }, "Show trophies as Steam achievements",
            el(doc, "div", { class: "sra-muted" }, "PS3 games look like your Steam games, without bronze, silver, gold and platinum.")), styleState, style),
          ...(steamStyle && !recompTrophies ? [] : [el(doc, "label", { class: "sra-line sra-toggle" }, el(doc, "div", { class: "sra-row-main" }, "Use the PS3's own trophy icons ", ...(ps.firmware ? ["Bronze", "Silver", "Gold", "Platinum"] : []).map((grade) => trophy(doc, grade)),
            el(doc, "div", { class: "sra-muted" }, ps.firmware ? "Read from the PS3 firmware you installed in RPCS3. Off uses the app's own."
              : "Install the PS3 firmware in RPCS3 to use its trophy icons.")), iconsState, icons)]),
          ps3Error]);
      }
      if (s.recomp) {
        const recompError = el(doc, "div", { class: "sra-error", role: "alert" });
        const saveRecomp = safe(async (change) => {
          recompError.textContent = "";
          const result = await call("configureRecomp", change).catch(() => ({ error: "Couldn't save the RecompLauncher folder. Check that the app is running." }));
          if (result.error) { recompError.textContent = result.error; return; }
          ps3Changed("recomp").catch((e) => log("error", `recomp: ${e?.message ?? e}`));
          draw();
        });
        const popupsState = el(doc, "span", {}, recompPopups ? "On" : "Off");
        const popups = el(doc, "input", { type: "checkbox", role: "switch", "aria-label": "Show unlocks as Steam pop-ups", onchange: () => {
          recompPopups = popups.checked;
          saveSetting(RECOMP_POPUPS_KEY, recompPopups ? "1" : "0");
          popupsState.textContent = recompPopups ? "On" : "Off";
        } });
        popups.checked = recompPopups;
        const namesState = el(doc, "span", {}, recompOwnNames ? "On" : "Off");
        const names = el(doc, "input", { type: "checkbox", role: "switch", "aria-label": "Use the recomps’ own names", onchange: () => {
          recompOwnNames = names.checked;
          saveSetting(RECOMP_NAMES_KEY, recompOwnNames ? "1" : null);
          namesState.textContent = recompOwnNames ? "On" : "Off";
          recompRenaming = renameRecompGames(recompOwnNames).catch((e) => log("error", `recomp names: ${e?.message ?? e}`));
        } });
        names.checked = recompOwnNames;
        const trophiesState = el(doc, "span", {}, recompTrophies ? "On" : "Off");
        const trophies = el(doc, "input", { type: "checkbox", role: "switch", "aria-label": "Show PS3 games’ achievements as trophies", onchange: () => {
          recompTrophies = trophies.checked;
          saveSetting(RECOMP_TROPHIES_KEY, recompTrophies ? "1" : null);
          trophiesState.textContent = recompTrophies ? "On" : "Off";
          ps3Changed("recomp").catch((e) => log("error", `recomp trophies: ${e?.message ?? e}`));
          draw();
        } });
        trophies.checked = recompTrophies;
        section("recomp", "RecompLauncher", [s.recomp, recompPopups, recompOwnNames, recompTrophies], [head(doc, "RecompLauncher"),
          el(doc, "div", { class: "sra-muted" }, "Read locally from RecompLauncher. No RetroAchievements account required."),
          el(doc, "div", { class: "sra-line" },
            el(doc, "div", { class: "sra-row-main" }, "RecompLauncher data folder",
              ...(s.recomp.path ? [el(doc, "div", { class: "sra-muted sra-cut", title: s.recomp.path }, s.recomp.path)] : [])),
            el(doc, "button", { class: "sra-link", onclick: safe(async () => {
              const picked = await call("chooseFolder", {}, 600000).catch(() => { recompError.textContent = "Couldn't open the folder picker."; });
              if (picked?.path && node.isConnected) saveRecomp({ directory: picked.path });
            }) }, "Choose folder…"),
            s.recomp.custom && el(doc, "button", { class: "sra-link", onclick: () => saveRecomp({ directory: "" }) }, "Automatic")),
          el(doc, "label", { class: "sra-line sra-toggle" }, el(doc, "div", { class: "sra-row-main" }, "Show unlocks as Steam pop-ups",
            el(doc, "div", { class: "sra-muted" }, "RecompLauncher shows its own as well.")), popupsState, popups),
          el(doc, "label", { class: "sra-line sra-toggle" }, el(doc, "div", { class: "sra-row-main" }, "Use the recomps’ own names",
            el(doc, "div", { class: "sra-muted" }, "For example Super Odyssey PC Recomp instead of Super Mario Odyssey.")), namesState, names),
          el(doc, "label", { class: "sra-line sra-toggle" }, el(doc, "div", { class: "sra-row-main" }, "Show PS3 games’ achievements as trophies",
            el(doc, "div", { class: "sra-muted" }, "With bronze, silver, gold and platinum, like RPCS3 games. They’re called trophies too.")), trophiesState, trophies),
          recompError]);
      }
      const switchError = el(doc, "div", { class: "sra-error", role: "alert" });
      const appSwitch = (title, method, on, detail) => {
        const state = el(doc, "span", {}, on ? "On" : "Off");
        const input = el(doc, "input", { type: "checkbox", role: "switch", "aria-label": title, onchange: async () => {
          const wanted = input.checked;
          input.disabled = true;
          switchError.textContent = "";
          input.checked = await call(method, { on: wanted }).catch(() => !wanted);
          input.disabled = false;
          if (input.checked !== wanted) switchError.textContent = "Couldn't change this setting. Check that the app is running and try again.";
          state.textContent = input.checked ? "On" : "Off";
        } });
        input.checked = on;
        return el(doc, "label", { class: "sra-line sra-toggle" }, el(doc, "div", { class: "sra-row-main" }, title, detail && el(doc, "div", { class: "sra-muted" }, detail)), state, input);
      };
      const app = [head(doc, "General"), appSwitch("Open at login", "setOpenAtLogin", s.openAtLogin),
        appSwitch("Keep Steam's debug port on after quitting", "setKeepDebugPort", s.keepDebugPort,
          "The app needs Steam's developer switch, which opens port 8080 on this computer. Turn this off to remove the switch when the app quits; Steam closes the port the next time it starts.")];
      app.push(switchError);
      if (s.updateVersion) {
        const note = el(doc, "span", { class: "sra-muted" }, `Version ${s.updateVersion} is available.`);
        const update = el(doc, "button", { class: "sra-btn", onclick: async () => {
          update.disabled = true;
          note.textContent = "Downloading the update…";
          const r = await call("installUpdate", {}, 180000).catch(() => ({ error: "The update couldn't be installed." }));
          if (r.error) { note.textContent = r.error; update.disabled = false; return; }
          note.textContent = "Restarting with the new version…";
        } }, "Update Now");
        app.push(head(doc, "Update"), el(doc, "div", { class: "sra-actions" }, note, update));
      }
      const copied = el(doc, "span", { class: "sra-muted" });
      const manual = el(doc, "div");
      const copy = el(doc, "button", { class: "sra-btn", onclick: async () => {
        copy.disabled = true;
        copied.textContent = "";
        manual.replaceChildren();
        try {
          const info = await (async () => SteamClient.System.GetSystemInfo())().catch(() => null);
          const area = el(doc, "textarea", { class: "sra-input sra-diagnostics", readonly: "", rows: "10", style: "position: fixed; opacity: 0" },
            await call("diagnostics", { steamBuild: Number.isInteger(info?.nSteamVersion) ? info.nSteamVersion : undefined }));
          manual.replaceChildren(area);
          if (await copyText(doc, area)) { manual.replaceChildren(); copied.textContent = "Copied"; copy.disabled = false; copy.focus(); return; }
          area.removeAttribute("style");
          area.focus();
          area.select();
          copied.textContent = "Couldn't reach the clipboard. Copy the selected text below.";
        } catch (e) {
          copied.textContent = "Couldn't collect the diagnostics.";
          throw e;
        } finally {
          copy.disabled = false;
        }
      } }, "Copy Diagnostics");
      app.push(head(doc, "Troubleshooting"), el(doc, "div", { class: "sra-actions" },
        el(doc, "button", { class: "sra-btn", onclick: () => call("openLog") }, "Open Log"), copy, copied), manual);
      const uninstall = el(doc, "div", { class: "sra-actions" });
      const ask = () => {
        const error = el(doc, "div", { class: "sra-error", role: "alert" });
        const confirm = el(doc, "button", { class: "sra-btn sra-danger", onclick: async () => {
          confirm.disabled = true;
          error.textContent = "";
          try { await call("uninstall"); window.__sra.uninstall(); }
          catch (_) { error.textContent = "Couldn't uninstall. Check that the app is running and try again."; confirm.disabled = false; }
        } }, "Uninstall");
        uninstall.replaceChildren(
          el(doc, "span", { class: "sra-muted" }, "This turns off Steam's debug switch and deletes your saved sign-in and cached data. On a Mac it also moves the app to the Trash; elsewhere, delete the program's folder afterwards. Games it added stay in your library. Restart Steam when it's done."),
          confirm, el(doc, "button", { class: "sra-link", onclick: () => reset() }, "Cancel"), error);
      };
      const reset = () => uninstall.replaceChildren(el(doc, "button", { class: "sra-btn", onclick: ask }, "Uninstall…"));
      reset();
      app.push(head(doc, "Uninstall"), uninstall);
      const appTab = section("app", "App", [s.openAtLogin, s.keepDebugPort, s.updateVersion], app).tab;
      appTab.replaceChildren("App");
      if (s.updateVersion) appTab.append(el(doc, "span", { class: "sra-update-dot", role: "img", "aria-label": "Update available", title: "Update available" }));
      if (!body.contains(menu) || menu.childElementCount !== sections.size || [...sections.values()].some((item) => !menu.contains(item.tab))) {
        const items = [...sections.values()];
        menu.replaceChildren(...items.map((item) => item.tab));
        body.replaceChildren(menu, ...items.map((item) => item.panel));
        select(sections.has(active) ? active : s.username ? "library" : "account");
        syncCommunity();
      }
    });
    draw();
  });

  // The job owns its progress, even while its window is closed.
  let resumeGames = null;
  const openAddGames = safe(async (removed, text) => {
    const doc = desktopDoc();
    if (!doc) { pendingOpen = openAddGames; return; }
    ensureStyle(doc);
    if (resumeGames) return resumeGames();
    const mine = ++dialogRequest;
    let consoles;
    try { consoles = await call("consoles", {}, 5000); } catch (e) {
      if (disposed || mine !== dialogRequest) return;
      overlay(doc, "Add Games", el(doc, "div", { class: "sra-dialog-body" }, notRunning(doc, () => openAddGames())));
      throw e;
    }
    await editsLoaded;
    if (disposed || mine !== dialogRequest || doc !== desktopDoc()) return;
    gamesDialog(doc, null, consoles, removed, text);
  });

  const BULK_TITLE = "Get missing artwork for games in Steam";
  const gamesDialog = (doc, single, consoles, removed, text) => {
    const link = (label, fn, icon) => gameButton(doc, label, fn, "sra-link", icon);
    const button = (label, fn, icon) => gameButton(doc, label, fn, "sra-btn", icon);
    const primary = (label, fn) => gameButton(doc, label, fn, "sra-btn sra-primary");
    const line = (...children) => el(doc, "div", { class: "sra-line" }, ...children);
    const pane = el(doc, "div", { class: "sra-game-pane" });
    const notice = el(doc, "div", { class: "sra-art-message", role: "status" });
    const st = { items: [], manual: [], included: new Set(), consoleOverrides: {}, emulatorOverrides: {}, busy: false, added: [] };
    let node, selected, details, observer, batchObserver, visible = [], paused = false;
    const report = (text, retry) => notice.replaceChildren(el(doc, "span", {}, text),
      link(retry ? "Try again" : "Dismiss", () => { notice.replaceChildren(); retry?.(); }));
    const update = (it) => {
      it.draw?.();
      if (it === selected) details?.update();
    };
    const retryMatches = () => {
      paused = false;
      for (const it of [...st.items, ...played.values()]) if (it.failed) { it.failed = false; it.request = null; it.draw?.(); }
      if (selected && !pane.hidden) lookup(selected, true);
      for (const it of visible) if (it.inView && !it.appid) lookup(it);
    };
    const lookup = safe(async (it, first = false) => {
      if (it.match || it.failed || (!first && (it.ra || it.request || !artwork.on))) return;
      if (paused) { it.failed = true; update(it); return; }
      const request = artMatch(it.ra ? it.title : it.edit.name || it.artTitle || it.title, it.edit.game?.id, first, isPS3Game(it));
      if (it.request === request) return;
      it.request = request;
      try {
        const match = await request;
        if (it.request !== request) return;
        it.match = match;
      } catch (e) {
        if (it.request !== request) return;
        it.failed = true;
        if (/noKey|network|http\(/.test(e?.message)) {
          paused = true;
          for (const other of visible) if (other.inView) other.draw();
        }
        report(artError(e), /noKey/.test(e?.message) ? null : retryMatches);
      }
      update(it);
    });
    // A PS3 game's own icon, asked for when its row is seen.
    const redraw = (it) => { if (it.row) update(it); };
    const loadIcon = (it) => ps3Icon(it, redraw), loadLocalArt = (it) => ps3Covers(it, redraw);
    const select = (name, options, value, onchange) => {
      const s = el(doc, "select", { class: "sra-input", "aria-label": name, onchange: () => onchange(s.value) },
        options.map(([v, label]) => el(doc, "option", { value: v }, label)));
      s.value = value;
      return s;
    };
    const choices = (it) => {
      const value = (text) => el(doc, "div", { class: "sra-value sra-cut", title: text }, text || "—");
      if (it.ra) return [value(it.consoleName), value(it.ra.total ? `${num(it.ra.unlocked)} of ${num(it.ra.total)}` : "")];
      const consoleCell = !isRecompGame(it) && it.status === "chooseConsole"
        ? select("Console", [["", "Choose console…"], ...consoles.map((c) => [String(c.id), c.name])], "", (v) => {
          if (v) { st.consoleOverrides[it.folder] = Number(v); scan(); }
        }) : value(it.consoleName);
      const emulators = it.emulatorChoices ?? [];
      const emulatorCell = !it.appid && !isRecompGame(it) && emulators.length > 1
        ? select("Emulator", emulators.map((c) => [c.id, c.name]), it.emulator ?? st.emulatorOverrides[it.consoleId], (v) => {
          st.emulatorOverrides[it.consoleId] = v; scan();
        }) : value(emulators.find((c) => c.id === it.emulator)?.name ?? emulators[0]?.name);
      return [consoleCell, emulatorCell];
    };
    const hint = (it) => it.manual && !it.appid ? el(doc, "div", { class: "sra-line sra-hint sra-by-hand" },
      el(doc, "span", { class: "sra-cut", title: it.file }, it.tracked ? "Added by hand" : "Added by hand · no achievements"),
      link("Change how it starts", () => addGame(it)), link("Remove from list", () => dropManual(it))) : it.status === "noEmulator" && el(doc, "div", { class: "sra-line sra-hint" },
      el(doc, "span", {}, it.statusText), !isRecompGame(it) && link("Settings", settings));
    // One stop in the list, even with a thousand rows. The active row's controls follow it.
    const activeRow = (row, active) => {
      row.setAttribute("aria-current", String(active));
      row.tabIndex = active ? 0 : -1;
      for (const control of row.querySelectorAll("button, select")) control.tabIndex = row.tabIndex;
    };
    const choose = (it, edit = false) => {
      if (selected?.row) activeRow(selected.row, false);
      selected = it;
      loadIcon(it);
      loadLocalArt(it);
      details = null;
      if (!single) {
        layout.classList.toggle("sra-plain", !artwork.on && !edit);
        pane.hidden = !it || (!artwork.on && !edit);
        if (!it) { pane.replaceChildren(); return; }
        activeRow(it.row, true);
        if (pane.hidden) return;
      }
      const change = (rematch) => {
        if (it.ra) editLibraryGame(it.ra.gameId, it.edit, rematch).catch((e) => {
          log("error", `library edits: ${e?.message ?? e}`);
          report("This change couldn't be saved. It will be gone when Steam restarts.");
        });
        else if (!it.appid && Object.keys(it.edit).length) artwork.edits.set(it.id, it.edit);
        if (rematch) {
          it.request = it.match = null; it.failed = false;
          lookup(it, true);
        }
        update(it);
      };
      details = gameDetails(doc, pane, it, { change, edit, report, hint: !single ? hint : null, remove: !single && it.appid ? () => confirmRemove(it) : null,
        back: !single && !artwork.on ? () => { choose(it); it.row.focus(); } : null,
        fields: single ? null : ((item) => el(doc, "div", { class: "sra-fields" },
          choices(item).map((control, i) => el(doc, "label", {}, i ? item.ra ? "Achievements" : "Emulator" : "Console", control)))) });
      lookup(it, true);
    };
    if (single) {
      st.items = [single];
      node = desktopDialog(doc, "Choose artwork", "sra-single", pane, notice);
      node.sraBack = () => details?.back();
      choose(single, true);
      return;
    }

    const list = el(doc, "div", { class: "sra-game-list", role: "group", "aria-label": "Games" });
    const filter = el(doc, "input", { type: "search", class: "sra-input", placeholder: "Filter games", "aria-label": "Filter games",
      oninput: () => filterList(), onkeydown: (e) => { if (e.key === "ArrowDown" && selected) { e.preventDefault(); selected.row.focus(); } } });
    const all = el(doc, "input", { type: "checkbox", "aria-label": "Select all visible games", onchange: () => {
      for (const it of visible) if (it.status === "ready") {
        if (it.box) it.box.checked = all.checked;
        if (all.checked) st.included.add(it.id); else st.included.delete(it.id);
      }
      drawFooter();
    } });
    const layout = el(doc, "div", { class: "sra-game-layout" },
      el(doc, "div", { class: "sra-game-side" }, line(all, filter), list), pane);
    const add = primary("", () => run(st.items.filter((it) => st.included.has(it.id)), false));
    const message = el(doc, "div", { class: "sra-muted", role: "status" });
    const status = el(doc, "div", { class: "sra-muted sra-library-status" });
    const tally = el(doc, "div", { class: "sra-muted" });
    const footer = el(doc, "div", { class: "sra-footer" }, el(doc, "div", { class: "sra-row-main" }, tally, message, notice), add);
    const bulk = link("Get missing artwork", () => confirmDownload(), "download");
    bulk.title = BULK_TITLE;
    bulk.setAttribute("aria-label", BULK_TITLE);
    const drawFooter = (text) => {
      if (text !== undefined) message.textContent = text;
      const ready = visible.filter((it) => it.status === "ready");
      const count = ready.filter((it) => st.included.has(it.id)).length;
      all.disabled = !ready.length;
      all.checked = !!count && count === ready.length;
      all.indeterminate = !!count && count < ready.length;
      const n = st.included.size, fresh = st.items.filter((it) => !it.appid).length;
      tally.textContent = fresh ? `${n} of ${fresh} selected` : "";
      add.disabled = st.busy || !n;
      add.textContent = n ? `Add ${n} ${n === 1 ? "game" : "games"} to Steam` : "Add games to Steam";
      bulk.hidden = !artwork.on || !st.items.some((it) => it.appid);
      bulk.disabled = st.busy;
    };
    // The played games Steam has no shortcut for, listed with "All RetroAchievements games" on. Their box is whether Steam's library
    // shows them, and works at once; "Add games" is only for the ROMs found.
    const played = new Map();  // game id → item: the same one after each sync, so the picked game stays picked
    const playedItems = () => !library.on ? [] : library.rows.filter((r) => !appStore.m_mapApps.has(library.installed.get(r.gameId))).map((r) => {
      if (!played.has(r.gameId)) played.set(r.gameId, { id: `ra-${r.gameId}`, edit: library.edits.get(r.gameId) ?? {}, status: "played", statusText: "Not installed" });
      return Object.assign(played.get(r.gameId), { ra: r, title: r.title, consoleName: r.consoleName });
    });
    const shown = (it) => !library.removed.has(it.ra.gameId);
    const setShown = (games, on) => {
      showInLibrary(games.map((it) => it.ra), on);
      games.forEach(update);
      drawPlayed();
    };
    const playedTitle = el(doc, "span");
    const playedAll = link("", () => { const games = visible.filter((it) => it.ra); setShown(games, !games.every(shown)); });
    const drawPlayed = () => {
      const games = visible.filter((it) => it.ra), n = games.filter(shown).length;
      playedTitle.textContent = `RetroAchievements · ${n} of ${games.length} shown`;
      playedAll.textContent = n === games.length ? "Hide all" : "Show all";
    };
    const row = (it) => {
      const ready = it.status === "ready";
      const box = it.box = el(doc, "input", { type: "checkbox", tabindex: "-1", onchange: () => {
        if (it.ra) return setShown([it], box.checked);
        box.checked ? st.included.add(it.id) : st.included.delete(it.id);
        drawFooter();
      } });
      box.checked = st.included.has(it.id);
      box.disabled = !ready && !it.ra;
      const name = el(doc, "div", { class: "sra-row-main sra-cut" });
      const state = el(doc, "div", { class: "sra-game-state" });
      const mini = el(doc, "div", { class: "sra-mini sra-loading" });
      let last = null;
      it.draw = () => {
        name.textContent = name.title = gameName(it);
        if (!artwork.on && it.localIcon) name.prepend(el(doc, "img", { src: it.localIcon, alt: "", style: "float:left;width:35px;height:35px;object-fit:contain;margin-right:10px" }));
        if (it.id.startsWith("rpcs3:") || it.id.startsWith("recomp:")) name.append(el(doc, "div", { class: "sra-muted sra-cut", title: it.statusText }, it.statusText));
        box.setAttribute("aria-label", it.ra ? `Show ${gameName(it)} in Steam's library` : `Add ${gameName(it)}`);
        if (it.ra) box.checked = shown(it);
        const src = artwork.on && (it.inView || it === selected || it.match) ? gameImage(it, "grid") : undefined;
        const loading = it.ra ? artwork.on && library.art.get(it.ra.gameId) === null && it.edit.art?.grid === undefined : artwork.on && !it.appid && !it.match && !paused && !it.failed && it.edit.art?.grid === undefined;
        const missing = artwork.on && !loading && !src && it.edit.art?.grid !== null;
        if (src !== last) {
          last = src;
          mini.replaceChildren(src ? el(doc, "img", { src, alt: "", onerror: () => {
            if (src !== last) return;
            mini.replaceChildren(gameIcon(doc, "image"));
            if (ready) { state.textContent = "Image unavailable"; state.classList.add("sra-warn"); }
          } }) : gameIcon(doc, "image"));
        }
        mini.classList.toggle("sra-loading", loading && !src);
        state.textContent = it.ra ? shown(it) ? "In library" : "Hidden" : it.status === "noEmulator" ? isRecompGame(it) ? "Launcher missing" : /^In RetroArch/.test(it.statusText) ? "Core missing" : "No emulator" : (isPS3Game(it) || isRecompGame(it)) && (!artwork.on || src) ? it.appid ? "In Steam" : "Ready" : !artwork.on ? it.statusText : it.appid ? src ? "In Steam" : "No cover"
          : !ready ? "Choose console"
          : paused && !it.match ? "Ready" : loading ? "Loading art…" : it.failed ? "Unavailable" : missing ? "Art not found" : "Ready";
        state.classList.toggle("sra-warn", !it.appid && !it.ra && (!ready || (missing && !paused)));
      };
      const edit = !artwork.on && button("Edit", () => choose(it, true), "edit");
      const cells = artwork.on ? [] : choices(it);
      it.row = el(doc, "div", { class: "sra-game", tabindex: "-1", role: "group", title: it.statusText,
        onclick: (e) => {
          if (e.target.closest("button,select")) return;
          if (it !== selected || !artwork.on) choose(it);
          it.row.focus({ preventScroll: true });
        }, onkeydown: (e) => {
          if (e.target !== it.row) return;
          if (["ArrowDown", "ArrowUp", "Home", "End"].includes(e.key)) {
            e.preventDefault();
            const next = e.key === "Home" ? visible[0] : e.key === "End" ? visible.at(-1) : visible[visible.indexOf(it) + (e.key === "ArrowDown" ? 1 : -1)];
            if (next) { mountBatch(waiting.get(next)); choose(next); next.row.focus({ preventScroll: true }); next.row.scrollIntoView({ block: "nearest" }); }
          } else if (e.key === " ") { e.preventDefault(); box.click(); }
          else if (e.key === "Enter") { e.preventDefault(); choose(it, true); }
        } }, box, artwork.on && mini, name, cells, state, edit, !artwork.on && hint(it));
      if (!artwork.on) activeRow(it.row, false);
      it.row.game = it;
      it.draw();
      return it.row;
    };
    let listed = "";
    const libraryIds = () => library.on ? library.rows.map((r) => r.gameId).join() : "";
    // Keep one logical list for filtering and select-all. Only build controls for the groups near
    // the viewport, or the group targeted by a keyboard jump. Rows keep their edits across filters.
    const waiting = new Map();
    const mountBatch = (batch) => {
      if (!batch?.games || !batch.isConnected) return;
      batchObserver.unobserve(batch);
      batch.style.height = "";
      for (const it of batch.games) {
        waiting.delete(it);
        const node = it.row ?? row(it);
        if (it.status === "ready") it.box.checked = st.included.has(it.id);
        batch.append(node);
        observer.observe(node);
      }
      batch.games = null;
    };
    const normalized = (text) => text.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase();
    const filterList = (focusId, keep = false) => {
      const term = normalized(filter.value.trim()), items = [...st.items, ...playedItems()];
      listed = libraryIds();
      visible = items.filter((it) => !term || (it.filterKey ??= normalized(`${gameName(it)} ${it.consoleName ?? ""} ${it.id} ${isPS3Game(it) ? `ps3 rpcs3 ${it.statusText} ${it.folder}` : isRecompGame(it) ? `recomp recomplauncher ${it.gameName ?? ""} ${it.recompName ?? ""} ${it.statusText ?? ""} ${it.folder ?? ""}` : ""}`)).includes(term));
      const installed = visible.filter((it) => it.appid), fresh = visible.filter((it) => !it.appid && !it.ra), missing = visible.filter((it) => it.ra);
      visible = [...fresh, ...missing, ...installed];
      for (const it of items) it.inView = false;
      observer?.disconnect();
      batchObserver?.disconnect();
      waiting.clear();
      const children = [], batches = [];
      for (const [title, games] of [["Games to add", fresh], [null, missing], ["Already in Steam", installed]]) {
        if (!games.length) continue;
        children.push(el(doc, "div", { class: "sra-head sra-columns" }, title ? el(doc, "span", {}, `${title} · ${games.length}`) : playedTitle,
          !artwork.on && ["Console", title ? "Emulator" : "Achievements", "Status"].map((label) => el(doc, "span", {}, label)), !title && playedAll));
        for (let start = 0; start < games.length; start += 40) {
          const batch = el(doc, "div");
          batch.games = games.slice(start, start + 40);
          batch.style.height = batch.games.reduce((height, it) => height + (artwork.on ? 58 : it.status === "noEmulator" || (it.manual && !it.appid) ? 88 : 51), 0) + "px";
          for (const it of batch.games) waiting.set(it, batch);
          children.push(batch);
          batches.push(batch);
        }
      }
      if (!children.length) children.push(el(doc, "div", { class: "sra-empty", role: "status" },
        gameIcon(doc, "folder"), heading(term ? "No games match your filter" : "No ROMs found"),
        el(doc, "div", { class: "sra-muted" }, term ? "Try another title or console." : "Choose a folder with your games, or reconnect a missing drive."),
        term ? button("Clear filter", () => { filter.value = ""; filterList(); filter.focus(); }) : button("Choose a folder", showFolderEntry)));
      drawPlayed();
      list.replaceChildren(...children);
      const next = visible.find((it) => it.id === (focusId ?? selected?.id)) ?? visible[0];
      observer = new doc.defaultView.IntersectionObserver(safe((entries, source) => {
        if (source !== observer) return;
        for (const { target, isIntersecting } of entries) {
          const it = target.game;
          it.inView = isIntersecting;
          target.querySelector(".sra-mini")?.classList.toggle("sra-in-view", isIntersecting);
          if (!isIntersecting) continue;
          if (it.iconPath && !it.icon) setTimeout(() => { if (it.inView && target.isConnected) loadIcon(it); }, 90);
          if (!artwork.on) continue;
          if (it.appid || paused) it.draw();
          // A fling over hundreds of games should not queue them ahead of the ones at rest.
          else if (!it.match) setTimeout(() => { if (it.inView && target.isConnected) it.ra ? it.draw() : lookup(it); }, 90);
        }
      }), { root: list });
      batchObserver = new doc.defaultView.IntersectionObserver(safe((entries, source) => {
        if (source !== batchObserver) return;
        for (const entry of entries) if (entry.isIntersecting) mountBatch(entry.target);
      }), { root: list, rootMargin: "400px 0px" });
      for (const batch of batches) batchObserver.observe(batch);
      mountBatch(batches[0]);
      mountBatch(waiting.get(next));
      if (!keep || next !== selected) choose(next);
      if (!keep) {
        list.scrollTop = 0;
        next?.row.scrollIntoView({ block: "nearest" });
      }
      drawFooter();
    };

    const folder = el(doc, "input", { class: "sra-input", placeholder: "Type a folder path", "aria-label": "ROM folder path", spellcheck: "false",
      oninput: () => folder.removeAttribute("aria-invalid"),
      onkeydown: (e) => { if (e.key === "Enter" && !e.isComposing) addFolder(folder.value); } });
    const paths = el(doc, "div", { class: "sra-paths" });
    const showFolderEntry = () => { entry.hidden = false; folder.focus(); };
    const addFolder = safe(async (path) => {
      path = path?.trim();
      if (!path || folder.readOnly) return;
      folder.value = path;
      folder.readOnly = true;
      const r = await call("addRomFolder", { path }).catch(() => ({ error: "Couldn't add this folder. Check that the app is running and try again." }));
      folder.readOnly = false;
      if (!entry.isConnected) return;
      if (r.error) {
        folder.setAttribute("aria-invalid", "true");
        showFolderEntry();
        drawFooter(r.error);
        return;
      }
      folder.value = "";
      folder.removeAttribute("aria-invalid");
      entry.hidden = true;
      await scan();
    });
    const entry = line(folder, button("Add", () => addFolder(folder.value)),
      button("Browse…", async () => {
        const r = await call("chooseFolder", {}, 600000).catch(() => { drawFooter("Couldn't open the folder picker. Enter the path here."); });
        if (r?.path && entry.isConnected) await addFolder(r.path);
      }), link("Cancel", () => { entry.hidden = true; drawFooter(""); folderButton.focus(); }));
    entry.classList.add("sra-folder-entry");
    entry.hidden = true;
    const folderButton = button("Add folder…", showFolderEntry, "plus");
    const gameFileButton = button("Add game…", () => addGame(), "plus");
    const folders = el(doc, "div", { class: "sra-folders" });
    const settings = () => openSettings(() => {
      notice.replaceChildren();
      paused = false;
      show(); scan();
    });
    const drawFolders = (rows) => {
      paths.replaceChildren(...rows.map((f) => {
        const remove = link("Remove", async () => {
          remove.disabled = true;
          try { await call("removeRomFolder", { path: f.path }); await scan(); }
          catch (_) { drawFooter("Couldn't remove this folder. Check that the app can save your settings."); }
          finally { remove.disabled = false; }
        });
        remove.setAttribute("aria-label", "Remove " + f.path);
        return line(gameIcon(doc, "folder"), el(doc, "span", { class: "sra-cut", title: f.path }, f.path),
          f.missing && el(doc, "span", { class: "sra-warn" }, "Not found"), remove);
      }));
      entry.hidden = !!rows.length;
    };
    let scanId = 0;
    const scan = safe(async (text = "") => {
      const mine = ++scanId;
      st.busy = true;
      layout.setAttribute("aria-busy", "true");
      drawFooter("Scanning…");
      try {
        await recompRenaming;  // the switch in Settings may still be giving games their other names
        const r = await call("scanGames", { shortcuts: [...await listShortcuts(), ...st.added],
          consoleOverrides: st.consoleOverrides, emulatorOverrides: st.emulatorOverrides }, 180000);
        if (mine !== scanId || !layout.isConnected) return;
        drawFolders(r.folders);
        const old = new Map(st.items.map((it) => [it.id, it]));
        st.manual = st.manual.filter((it) => !it.appid);
        const byHand = new Set(st.manual.map((it) => it.file)), listedApps = new Set(r.items.map((it) => it.appid));
        st.items = [...st.manual, ...r.items.filter((it) => it.appid || !byHand.has(it.id)), ...manualGames(listedApps)];
        if (steamStyle) for (const it of st.items) if (isPS3Game(it)) it.statusText = asAchievements(it.statusText);
        for (const it of st.items) if (!it.appid && it.gameName && it.recompName) it.title = recompOwnNames ? it.recompName : it.gameName;
        const recompAt = st.items.flatMap((it, i) => it.id.startsWith("recomp:") ? [i] : []);
        const sortedRecomp = recompAt.map((i) => st.items[i]).sort((a, b) => a.title < b.title ? -1 : a.title > b.title ? 1 : a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
        recompAt.forEach((idx, j) => { st.items[idx] = sortedRecomp[j]; });
        for (const it of st.items) it.edit = it.appid ? old.get(it.id)?.appid === it.appid ? old.get(it.id).edit : {} : artwork.edits.get(it.id) ?? {};
        // New ones start checked; not one that was just removed from Steam.
        st.included = new Set(st.items.filter((it) => it.status === "ready" && (st.included.has(it.id) || (it.id !== removed && !["ready", "alreadyInSteam"].includes(old.get(it.id)?.status)))).map((it) => it.id));
        filterList();
        if (node.firstElementChild.firstElementChild.contains(doc.activeElement) || doc.activeElement === doc.body) (selected?.row ?? (entry.hidden ? folderButton : folder)).focus();
      } catch (e) {
        if (mine === scanId && layout.isConnected) report("The scan didn't finish. Check that the app is running.", () => scan());
        throw e;
      } finally {
        if (mine === scanId) { layout.removeAttribute("aria-busy"); st.busy = false; drawFooter(text); }
      }
    });
    const show = () => {
      const choice = select("Show in library", [["0", "Installed only"], ["1", "All RetroAchievements games"]], library.on ? "1" : "0", (v) => setLibrary(v === "1"));
      const shows = el(doc, "label", { class: "sra-lib sra-line" }, "Show in library", choice);
      const drawStatus = () => { status.textContent = library.status || (library.on ? LIBRARY_TEXT : ""); };
      drawStatus();
      for (const it of played.values()) it.row = null;  // artwork may have been switched on or off since
      folders.replaceChildren(paths, folderButton, gameFileButton, artwork.on ? bulk : line(el(doc, "span", { class: "sra-muted" }, "Artwork downloads off"), link("Turn on", () => {
        setArtwork(true);
        for (const it of st.items) it.row = null;  // the rows have covers now
        returnToList();
      })));
      node = desktopDialog(doc, "Add Games", "sra-games", status, folders, entry, layout, footer);
      const close = node.querySelector("button");
      close.before(shows, link("Settings", settings, "settings"));
      node.sraBack = () => {
        if (!entry.hidden && entry.contains(doc.activeElement)) { entry.hidden = true; return true; }
        return details?.back();
      };
      node.sraClosed = () => { observer?.disconnect(); batchObserver?.disconnect(); library.onstatus = library.onart = null; };
      // After the dialog: opening it closes the one before, which clears these.
      library.onstatus = () => {
        drawStatus();
        if (libraryIds() === listed) return;
        const focus = doc.activeElement;
        filterList(undefined, true);  // in the background: an open editor stays open
        if (list.contains(focus)) focus.focus({ preventScroll: true });
      };
      library.onart = (gameId) => { if (played.has(gameId)) update(played.get(gameId)); };
    };
    const small = (title, body, ...actions) => desktopDialog(doc, title, "sra-small",
      el(doc, "div", { class: "sra-dialog-body" }, body), el(doc, "div", { class: "sra-footer" }, actions));
    const heading = (text) => el(doc, "div", { class: "sra-game-heading" }, text);
    const returnToList = (edit) => {
      resumeGames = null;
      show();
      if (edit) filter.value = "";
      filterList(edit?.id);
      selected?.row.focus();
      if (edit) choose(edit, true);
    };
    // The games added by hand that the scan doesn't know: programs, and ones opened with a program of the user's.
    const manualGames = (listed) => [...manualApps].filter((id) => !listed.has(id)).flatMap((appid) => {
      const title = appStore.GetAppOverviewByAppID(appid)?.display_name ?? st.added.find((s) => s.appid === appid)?.name;
      return title ? [{ id: `steam-${appid}`, appid, title, manual: true, folder: "", status: "alreadyInSteam", statusText: "Already in Steam", emulatorChoices: [] }] : [];
    });
    const dropManual = (it) => {
      st.manual = st.manual.filter((m) => m !== it);
      st.items = st.items.filter((m) => m !== it);
      st.included.delete(it.id);
      artwork.edits.delete(it.id);
      filterList();
      return scan();  // a ROM from the user's folders gets its own row back
    };
    // One file, started however the user likes. `old`: the row whose launch is being changed.
    const addGame = (old) => {
      const unfinished = st.busy;  // opening this closes the list, and the scan with it
      const leave = (rescan = unfinished) => { returnToList(); if (rescan) scan(); };
      const draft = { path: "", ...old?.draft, ...(old && { name: gameName(old) }) };
      let info = null, seq = 0, launchSeq = 0, tracked = false;
      const input = (label, props) => el(doc, "input", { class: "sra-input", "aria-label": label, spellcheck: "false", ...props });
      const label = (text, control, style = "") => el(doc, "label", { class: style }, text, control);
      const path = input("Game file or program", { placeholder: "A ROM, a disc image, a program or an app",
        onkeydown: (e) => { if (e.key === "Enter" && !e.isComposing) { e.preventDefault(); path.blur(); } },
        onchange: () => pickFile(path.value) });
      path.value = draft.path;
      const pickFile = (value) => {
        for (const key of Object.keys(draft)) delete draft[key];
        draft.path = path.value = value.trim();
        return inspect();
      };
      // The picked path, null when cancelled, undefined when there's nothing left to do: it failed, or the form has moved on since.
      const browse = async () => {
        const mine = seq;
        try {
          const r = await call("chooseRomFile", {}, 600000);
          return mine === seq && view.isConnected ? r?.path ?? null : undefined;
        } catch (_) { problem.textContent = "Couldn't open the file picker. Check that the app is running."; }
      };
      const browseButton = button("Browse…", async () => {
        browseButton.disabled = true;
        const picked = await browse();
        browseButton.disabled = false;
        if (picked) await pickFile(picked);
      }, "folder");
      const name = input("Name", { oninput: () => { draft.name = name.value; drawState(); } });
      const target = input("Target", { oninput: () => drawState(), onchange: () => edited("exe", target) });
      const startDir = input("Start in", { onchange: () => edited("startDir", startDir) });
      const options = el(doc, "textarea", { class: "sra-input", "aria-label": "Launch options", rows: "3", spellcheck: "false", placeholder: "None", onchange: () => edited("launchOptions", options) });
      const launch = el(doc, "details", { class: "sra-launch" }, el(doc, "summary", {}, "Launch settings"),
        el(doc, "div", { class: "sra-fields" }, label("Target", target, "sra-wide"), label("Launch options", options, "sra-wide"), label("Start in", startDir, "sra-wide")));
      const openWith = el(doc, "div", { class: "sra-fields" });
      const problem = el(doc, "div", { class: "sra-warn", role: "status" }), state = el(doc, "div", { class: "sra-muted", role: "status" });
      const about = el(doc, "div", { class: "sra-custom-about" }, label("Name", name), openWith, launch);
      const save = primary(old ? "Save" : "Add to list", () => finish());
      const edited = safe(async (key, field) => {
        draft[key] = field.value = LAUNCH_TIDY[key](field.value.trim());
        drawState();
        const mine = ++launchSeq;
        const r = await call("checkLaunch", { exe: target.value, launchOptions: options.value }, 60000);
        if (mine === launchSeq && view.isConnected) { tracked = r.tracked; drawState(); }
      });
      const drawState = () => {
        save.disabled = !info || !target.value.trim() || !name.value.trim();
        state.textContent = !info || !target.value.trim() ? "" : tracked ? "Achievements show if RetroAchievements knows this game."
          : "It will be a regular non-Steam game, without achievements.";
        if (info?.existing && !old) state.textContent += ` It's already in Steam as ${info.existing}.`;
      };
      // Another choice means another command: what was typed for the last one doesn't fit it.
      const choose = (changes) => { Object.assign(draft, changes); for (const key of ["exe", "startDir", "launchOptions"]) delete draft[key]; return inspect(); };
      const inspect = async () => {
        const mine = ++seq;
        launchSeq++;
        problem.textContent = "";
        if (!draft.path) { info = null; about.hidden = true; return drawState(); }
        save.disabled = true;
        state.textContent = "Checking the file…";  // a disc image can take a while to fingerprint
        let r;
        try {
          r = await call("manualGame", { path: draft.path, consoleId: draft.consoleId, opener: draft.opener, program: draft.program, core: draft.core, shortcuts: await listShortcuts() }, 180000);
        } catch (e) {
          log("error", `manualGame: ${e?.message ?? e}`);
          r = { error: "Couldn't check this file. Check that the app is running and try again." };
        }
        if (mine !== seq || !view.isConnected) return;
        info = r.error ? null : r;
        problem.textContent = r.error ?? r.problem ?? "";
        if (r.error) path.setAttribute("aria-invalid", "true"); else path.removeAttribute("aria-invalid");
        about.hidden = !info;
        if (info) {
          tracked = r.tracked;
          const shortcut = r.shortcut ?? {};
          name.value = draft.name ?? r.title;
          target.value = draft.exe ?? shortcut.exe ?? "";
          startDir.value = draft.startDir ?? shortcut.startDir ?? "";
          options.value = draft.launchOptions ?? shortcut.launchOptions ?? "";
          if (["exe", "startDir", "launchOptions"].some((key) => draft[key] !== undefined)) { launch.open = true; edited("launchOptions", options); }
          const focus = doc.activeElement?.getAttribute?.("aria-label");
          const before = r.opener === "program" && !r.programName ? "other" : r.opener ?? "";
          const listed = consoles.map((c) => [String(c.id), c.name]);
          if (r.consoleId && !consoles.some((c) => c.id === r.consoleId)) listed.push([String(r.consoleId), r.consoleName]);
          openWith.replaceChildren(...[
            !r.isProgram && label("Console", select("Console", [["", "Choose console…"], ...listed], String(r.consoleId ?? ""), (v) => choose({ consoleId: v ? Number(v) : undefined, opener: undefined, core: undefined }))),
            label("Open with", select("Open with", [...(r.opener ? [] : [["", "Choose…"]]), ...(r.isProgram ? [["itself", "Nothing, it runs by itself"]] : []),
              ...r.openers.map((c) => [c.id, c.name]), ...(r.opener === "program" && r.programName ? [["program", r.programName]] : []),
              ["other", "Another program…"], ...(r.isProgram ? [] : [["itself", "Nothing, it runs by itself"]])], before, async (v) => {
              if (v !== "other") return choose({ opener: v || undefined, core: undefined });
              const control = openWith.querySelector("[aria-label='Open with']"), program = await browse();
              if (program) return choose({ opener: "program", program, core: undefined });
              if (control.isConnected) control.value = before;  // cancelled: back to what was chosen
            })),
            r.cores.length > 0 && label("RetroArch core", select("RetroArch core", [...(r.core ? [] : [["", "Choose core…"]]), ...r.cores.map((c) => [c.id, c.name]),
              ...(r.core && !r.cores.some((c) => c.id === r.core) ? [[r.core, r.core.split(/[\\/]/).pop()]] : [])], r.core ?? "", (v) => v && choose({ core: v })), "sra-wide"),
          ].filter(Boolean));
          if (focus) [...openWith.querySelectorAll("select")].find((s) => s.getAttribute("aria-label") === focus)?.focus();
        }
        drawState();
      };
      const finish = () => {
        if (save.disabled) return;
        const moved = !!old && old.file !== info.path;  // the scan's own row for the old file has to come back
        const it = manualItem(old, info, name.value.trim(), { ...tidyLaunch({ exe: target.value, startDir: startDir.value, launchOptions: options.value }), bundle: info.shortcut?.bundle ?? info.bundle }, tracked, draft);
        if (!old) {
          st.manual.unshift(it);
          st.included.add(it.id);
        }
        // The same ROM found in a folder gives way to this one.
        st.items = [...st.manual, ...st.items.filter((m) => !st.manual.includes(m) && (m.appid || m.id !== it.file))];
        st.included = new Set([...st.included].filter((id) => st.items.some((m) => m.id === id)));
        filter.value = "";
        if (selected?.row) activeRow(selected.row, false);
        selected = it;
        leave(unfinished || moved);
      };
      const view = small(old ? "Change how it starts" : "Add a game", [label("Game file or program", el(doc, "div", { class: "sra-line" }, path, browseButton), "sra-custom-file"), about, problem, state],
        button("Cancel", () => leave()), save);
      view.firstElementChild.classList.add("sra-custom");
      view.sraBack = () => { leave(); return true; };
      about.hidden = true;
      drawState();
      if (draft.path) inspect(); else browseButton.focus();
    };
    const confirmDownload = safe(async () => {
      // Without an answer (the app isn't running, say) the icons are left alone.
      artwork.noIcon = new Set(await call("missingIcons", { appids: st.items.filter((it) => it.appid).map((it) => it.appid) }).catch(() => []));
      if (!node.isConnected || resumeGames) return;
      const items = st.items.filter((it) => it.appid && missingArt(it.appid).some((k) => it.edit.art?.[k] === undefined));
      const confirm = primary("Download", () => run(items, true));
      confirm.disabled = !items.length;
      const view = small(BULK_TITLE, [heading(items.length ? `${items.length} ${items.length === 1 ? "game" : "games"} already in Steam` : "No artwork is missing"),
        "Your existing images and anything you left empty will stay as they are."], button("Cancel", () => returnToList()), confirm);
      view.sraBack = () => { returnToList(); return true; };
      confirm.focus();
    });
    const confirmRemove = (it) => {
      // Its achievements are followed through its Steam entry while it runs.
      const running = () => isRunning(it.appid);
      if (running()) {
        const back = button("Back", () => returnToList());
        node = small("Remove from Steam", [heading(`${gameName(it)} is running`), "Close the game, then remove it from Steam."], back);
        node.sraBack = () => { returnToList(); return true; };
        return back.focus();
      }
      const cancel = button("Cancel", () => returnToList());
      const confirm = gameButton(doc, "Remove from Steam", () => { if (running()) return confirmRemove(it); confirm.disabled = cancel.disabled = true; node.sraBack = () => true; removeGame(it); }, "sra-btn sra-danger");
      node = small("Remove from Steam", [heading(`Remove ${gameName(it)} from Steam?`),
        `Steam forgets the game, with the name and artwork you gave it. ${isPS3Game(it) ? "The game itself and your trophies stay in RPCS3." : isRecompGame(it) ? "The game itself and your achievements stay in RecompLauncher." : it.manual ? "The file itself stays on your computer." : "The ROM file and your RetroAchievements progress stay."}`], cancel, confirm);
      node.sraBack = () => { returnToList(); return true; };
      cancel.focus();
    };
    const removeGame = safe(async (it) => {
      const { appid } = it, open = steamUI.appid(steamUI.surface()) === appid, gone = await removeFromSteam(appid, isPS3Game(it), isRecompGame(it));
      st.added = st.added.filter((s) => s.appid !== appid);
      const text = gone ? `Removed ${gameName(it)} from Steam.` : "Steam couldn't remove this game.";
      if (open) { pendingOpen = () => openAddGames(it.id, text); return; }  // leaving its page closes this window
      if (!node.isConnected) return;
      returnToList();
      await scan(text);
    });
    const run = safe(async (items, download) => {
      if (resumeGames || st.busy || !items.length) return;
      const title = download ? BULK_TITLE : "Add Games";
      const progress = el(doc, "progress", { max: items.length, value: 0 });
      const count = heading(""), name = el(doc, "div", { class: "sra-cut" }), cover = el(doc, "div");
      const body = line(cover, el(doc, "div", { class: "sra-row-main", role: "status" }, count, progress, name));
      resumeGames = () => { node = small(title, body, "You can close this window while this finishes."); };
      resumeGames();
      const errors = [], missing = [], incomplete = [];
      let done = 0, error;
      for (const [i, it] of items.entries()) {
        const text = gameName(it);
        count.textContent = `${download ? "Downloading" : "Adding"} ${i + 1} of ${items.length}`;
        progress.value = i + 1;
        name.textContent = text;
        await (download ? loadIcon(it) : loadLocalArt(it));
        cover.replaceChildren(gamePicture(doc, gameImage(it, "grid"), "sra-poster"));
        try {
          let absent;
          if (download) {
            const kinds = missingArt(it.appid).filter((k) => it.edit.art?.[k] === undefined);
            absent = await autoArt(it.appid, it.edit.name || it.artTitle || it.title, it.edit.game?.id, kinds, true, isPS3Game(it));
            if (kinds.length > absent.length) done++;
          } else {
            const result = await addToSteam(it, st.added).finally(() => { if (it.appid) { done++; st.included.delete(it.id); } });
            absent = result.missing;
            for (const k of absent) if (it.edit.art) delete it.edit.art[k];
            error ??= result.error;
          }
          if (absent.includes("grid")) missing.push(it);
          else if (absent.length) incomplete.push(it);
        } catch (e) {
          if (it.appid) { error ??= artError(e); incomplete.push(it); }
          else errors.push(`${text}: ${e?.message ?? e}`);
        }
        it.steam = it.row = null;
      }
      const summary = download ? `Artwork downloaded for ${done} ${done === 1 ? "game" : "games"}` : `${done} ${done === 1 ? "game" : "games"} added to Steam`;
      const names = (games) => games.slice(0, 3).map(gameName).join(", ") + (games.length > 3 ? ` and ${games.length - 3} more` : "");
      const result = [heading(summary)];
      if (missing.length) result.push(el(doc, "div", { class: "sra-warn" }, `${missing.length} without a cover: ${names(missing)}`));
      if (incomplete.length) result.push(el(doc, "div", { class: "sra-warn" }, `Some artwork wasn't found for ${names(incomplete)}.`));
      if (error) result.push(el(doc, "div", {}, error));
      for (const text of errors) result.push(el(doc, "div", { class: "sra-error" }, text));
      const fix = missing[0] ?? incomplete[0];
      const finish = () => {
        resumeGames = null;
        const view = small(title, result, fix ? link(`Edit ${gameName(fix)}`, () => returnToList(fix)) : "", primary("Done", () => returnToList()));
        view.sraBack = () => { returnToList(); return true; };
        view.querySelector(".sra-primary").focus();
      };
      if (node.isConnected) finish(); else resumeGames = finish;
    });
    show();
    scan(text);
  };

  // ---------------------------------------------------------------- playtime (docs/steam-internals.md Q15)
  // RA's playtime and last-played time go where Steam keeps its own games': the overview (library sorts, Recent Games)
  // and the details (the play bar's Last Played and Play Time), so Steam draws and sorts them itself.
  // Kept across Steam restarts, so a game shows its playtime straight away rather than Steam's own until the first sync answers.
  const PLAYTIMES_KEY = "sra-playtimes";
  const playtimes = new Map(storedRows(PLAYTIMES_KEY).filter((pair) => Array.isArray(pair)
    && Number.isInteger(pair[0]) && pair[1]?.appid === pair[0] && ["minutes", "lastPlayed", "twoWeeks", "total", "unlocked"].every((k) => Number.isFinite(pair[1][k]))));
  const savePlaytimes = () => saveSetting(PLAYTIMES_KEY, playtimes.size ? JSON.stringify([...playtimes]) : null);
  // Keep Steam's own values so switching accounts, removing a match or disconnecting can restore them.
  // A native update since our last write takes precedence over an older snapshot.
  const originalTimes = new WeakMap();
  const overrideTimes = (owner, obj, fields) => {
    const known = originalTimes.get(owner) ?? {};
    for (const [key, value] of Object.entries(fields)) {
      const old = known[key];
      if (!old || obj[key] !== old.value) known[key] = { original: obj[key], value };
      else old.value = value;
    }
    originalTimes.set(owner, known);
  };
  const restoreTimes = (owner, obj) => {
    const saved = originalTimes.get(owner);
    if (!saved || !obj) return;
    for (const [k, old] of Object.entries(saved)) if (obj[k] === old.value) obj[k] = old.original;
    originalTimes.delete(owner);
  };
  const applyOverview = (ov) => {
    const t = playtimes.get(ov?.appid);
    if (!t) return;
    const last = Math.max(t.lastPlayed, ov.rt_last_time_played || 0);  // a launch through Steam can be newer than RA's last play
    const values = { minutes_playtime_forever: t.local ? Math.max(t.minutes, ov.minutes_playtime_forever || 0) : t.minutes,
      minutes_playtime_last_two_weeks: t.local ? ov.minutes_playtime_last_two_weeks || 0 : t.twoWeeks,  // RecompLauncher keeps no such count
      rt_last_time_played: last, rt_recent_activity_time: Math.max(ov.rt_recent_activity_time || 0, last) };
    overrideTimes(ov, ov, values);
    for (const [key, value] of Object.entries(values)) if (ov[key] !== value) ov[key] = value;
  };
  const removePlaytime = (id) => {
    playtimes.delete(id);
    const ov = appStore.GetAppOverviewByAppID(id), data = appDetailsStore.m_mapAppData.get(id);
    restoreTimes(ov, ov);
    if (data?.details && originalTimes.has(data)) {
      const details = { ...data.details };
      restoreTimes(data, details);
      data.details = details;
    }
    if (!progress.get(id)?.local) forgetProgress(id);
  };
  const applyDetails = (appid) => {
    const t = playtimes.get(appid), a = steamAchievements.get(appid), data = appDetailsStore.m_mapAppData.get(appid), d = data?.details;
    if (!d || (!t && !a)) return;
    const minutes = t?.local ? Math.max(t.minutes, d.nPlaytimeForever || 0) : t?.minutes ?? d.nPlaytimeForever, last = t ? Math.max(t.lastPlayed, d.rtLastTimePlayed || 0) : d.rtLastTimePlayed;
    // A new object: the play bar redraws when the details are replaced, not when a field changes.
    if (d.nPlaytimeForever !== minutes || d.rtLastTimePlayed !== last || (a && d.achievements !== a)) {
      if (t) overrideTimes(data, d, { nPlaytimeForever: minutes, rtLastTimePlayed: last });
      data.details = { ...d, nPlaytimeForever: minutes, rtLastTimePlayed: last, achievements: a ?? d.achievements };
    }
  };
  // RA's counts go into Steam's own per-game cache, which the library's Achievements sort and tiles read (docs/steam-internals.md Q18).
  const progress = new Map();  // appid → { unlocked, total, ps3 } (the main set)
  const progressCache = () => window.appAchievementProgressCache?.m_achievementProgress?.mapCache;  // absent until Steam's first reply: the next tick fills it
  const applyProgress = (appid) => {
    const r = progress.get(appid), cache = progressCache(), e = cache?.get(appid), last = appStore.GetAppOverviewByAppID(appid)?.rt_last_time_played ?? 0;
    // Steam asks its servers again (they answer 0 for a shortcut) once the last play is newer than cache_time: a tick puts this back.
    if (!r || !cache || (e?.unlocked === r.unlocked && e?.total === r.total && e.groups_total_base === 1 && e.cache_time >= last)) return;
    // groups_*: the game's own set is Steam's "base game" set; completing it puts Steam's trophy on the tile (Q20).
    const all = r.total > 0 && r.unlocked === r.total;
    cache.set(appid, { appid, unlocked: r.unlocked, total: r.total, percentage: r.total ? r.unlocked * 100 / r.total : 0,
      all_unlocked: all, cache_time: Math.max(last, Math.floor(Date.now() / 1000)), vetted: true,
      groups_completed_base: all ? 1 : 0, groups_total_base: 1, groups_completed_dlc: 0, groups_total_dlc: 0, base_game_total: r.total });
  };
  const setProgress = (appid, r) => { progress.set(appid, { unlocked: r.unlocked, total: r.total, ps3: r.ps3, local: r.local }); applyProgress(appid); };
  // Steam answers for the shortcut itself again.
  const forgetProgress = (appid) => { progress.delete(appid); progressCache()?.delete(appid); if (unlocks.delete(appid)) syncFriends(); };
  // A matched game's achievements go into Steam's own stores too, so Steam draws them like a Steam game's: its achievements
  // page, the overlay's Achievements button and window, the play bar's count (docs/steam-internals.md Q16, Q20).
  const steamAchievements = new Map();  // appid → details.achievements (the main set): what the overlay and Game Mode menus check
  const describe = (r) => r.localID?.startsWith("saga:") ? r.description + " (" + r.points + "G)" : r.hidden ? r.description : r.grade ? [r.group, (r.missable ? "Missable: " : "") + r.description].filter(Boolean).join(" · ") : `${r.missable ? "Missable: " : ""}${r.description} (${r.points} ${r.points === 1 ? "point" : "points"})`;
  const toRows = (sp) => sp?.state !== "matched" ? [] : sp.achievements.map((r) => ({ strID: String(rowKey(r)), strName: r.title, strDescription: describe(r),
    bAchieved: r.unlocked, rtUnlocked: r.unlockedAt ?? 0, strImage: r.badgeURL, bHidden: !!r.hidden,
    flMinProgress: 0, flCurrentProgress: progOf(r)?.value ?? 0, flMaxProgress: progOf(r)?.target ?? 0, flAchieved: r.rarity ?? (isLocal(sp) ? undefined : 0) }));
  const unlocks = new Map();  // appid → id → row: what the Friends tab shows, of the last year
  // `more`: a sync's rows, without the subsets a game's page knows or the pictures of a local game.
  const noteUnlocks = (appid, p, more) => {
    const before = unlocks.get(appid), rows = new Map(more ? before : []), since = Date.now() / 1000 - 365 * 86400;
    for (const r of p ? setsOf(p).flatMap(toRows) : []) if (r.bAchieved && r.rtUnlocked > since) rows.set(r.strID, { ...r, strImage: r.strImage || before?.get(r.strID)?.strImage || "" });
    if (same([...rows], [...(before ?? [])])) return;
    if (rows.size) unlocks.set(appid, rows); else unlocks.delete(appid);
    syncFriends();
  };
  // Steam's achievements views read three cached queries per game. A shortcut's hold Steam's empty answers: ours replace them,
  // with one set at a time: the game's own, or the subset picked in the row above the list.
  const seeded = new Map();  // appid → { payload, viewKey, entries: [[queryKey, data]] }
  const seedOf = (appid, p, steamid, set = p) => {
    const rows = set.achievements, key = ["achievements", appid], done = earnedIn(set), complete = done > 0 && done === rows.length;
    // A trophy's grade goes the same way, for the icon before its description.
    const baseIcon = (r, locked) => (isRecomp(p) || isCommunity(p)) ? (locked ? r.lockedURL : r.colour)
      : isPS3(p) ? ((!locked && r.colour) || r.badgeURL)
      : r.badgeURL.replace(/(_lock)?\.png$/, locked ? "_lock.png" : ".png");
    const icon = (r, locked) => showGrade(r) ? `${baseIcon(r, locked)}#${r.grade.toLowerCase()}` : baseIcon(r, locked);
    const schema = { appid, language: "english", schema_hash: 1, schema_version: 1, groups: [{
        id: 0, name: "", archived: false, ispublic: true, developeronly: false, dlcappid: 0, order: 0,
        achievements: rows.map((r) => [r.secret ?? r, !!r.hidden]).map(([r, hidden]) => ({ internal_key: rowKey(r), api_name: String(rowKey(r)), name: r.title, description: describe(r), hidden, archived: false,
          icon_achieved: icon(r, false), icon_unachieved: icon(r, true), groupid: 0, min_progress: 0, max_progress: progOf(r)?.target ?? 0 })) }] };
    return [
      [[...key, "schema"], schema], [[...key, "schema_v2"], schema],  // the name before and since client 1797451042
      [[...key, "globalpercentages"], { percentages: Object.fromEntries(rows.filter((r) => !isLocal(p) || r.rarity != null).map((r) => [rowKey(r), r.rarity ?? 0])) }],
      [[...key, "user_achievements", steamid], { appid, steamid, schema_hash: 1,
        achievements: Object.fromEntries(rows.map((r) => [rowKey(r), { internal_key: rowKey(r), unlocked: r.unlocked, unlock_time: r.unlockedAt ?? 0, progress: progOf(r)?.value ?? 0 }])),
        groups: { 0: { groupid: 0, is_achievable: true, completed_achievements: done, is_completed: complete,
          time_completed: complete ? Math.max(...rows.map((r) => r.unlockedAt ?? 0)) : 0 } } }],
    ];
  };
  // Each tick: Steam drops an unwatched entry after 5 minutes and restores its own answer at startup, so ours go back in.
  let lastSeedAt = 0;
  const applySeed = (appid) => {
    const qc = steamUI.queryClient();
    const at = (lastSeedAt = Math.max(Date.now() + 1e12, lastSeedAt + 1));
    for (const [queryKey, data] of qc ? seeded.get(appid)?.entries ?? [] : []) {
      const q = qc.getQueryCache().build(qc, qc.defaultQueryOptions({ queryKey, gcTime: Infinity }));
      if (q.state.data === data) continue;
      q.cancel({ silent: true });  // Steam's own request, which would land on top of ours
      // setState, not setQueryData: Steam saves "success" updates to its disk cache, and ours don't belong there.
      // Dated far ahead, so Steam never finds it stale and asks its servers again; a new date makes its summaries recompute.
      q.setState({ data, status: "success", fetchStatus: "idle", error: null, dataUpdatedAt: at });
    }
  };
  // Steam answers for the shortcut itself again.
  const unseed = (appid) => { clearSetsFor(appid); if (seeded.delete(appid)) steamUI.queryClient()?.removeQueries({ queryKey: ["achievements", appid] }); };
  // Since client 1797451042 Steam loads achievement icons from its own disk cache, by file name: ours are whole URLs and stay as they are.
  const iconURL = window.urlStore?.BuildCachedAchievementIconURL?.sraOriginal ?? window.urlStore?.BuildCachedAchievementIconURL;
  if (iconURL) {
    urlStore.BuildCachedAchievementIconURL = function (appid, icon) { return /^(https:|data:image\/(png|webp|svg\+xml)[;,])/.test(icon) ? icon : iconURL.call(this, appid, icon); };
    urlStore.BuildCachedAchievementIconURL.sraOriginal = iconURL;
  }
  // Steam hides the overlay toolbar's Achievements button for every shortcut; one with RA achievements gets it back.
  // The button's rule sits in a lookup table: in the Vite build the app finds it; webpack exported only a function over it, found by its source.
  let toolbarButton = null;  // { def, visible }: Steam's rule, put back on dispose
  const hookToolbarButton = () => {
    if (toolbarButton) return;
    toolbarButton = {};
    const lookup = /^function \w+\(\w+\)\{const \w+=\w+\[\w+\];return typeof \w+=="function"\?\w+\(\):\w+\}$/;
    let def = null;
    steamUI.findExport((v) => {
      if (typeof v?.Achievements?.buttonVisible === "function") return !!(def = v.Achievements);
      if (typeof v !== "function" || v.length !== 1 || !lookup.test(String(v))) return false;
      try { const d = v("Achievements"); if (d?.tooltipToken === "#AppOverlay_Toolbar_Achievements" && typeof d.buttonVisible === "function") def = d; } catch (_) {}
      return !!def;
    });
    if (!def) return log("error", "Steam's overlay Achievements button not found");
    const visible = def.buttonVisible.sraOriginal ?? def.buttonVisible;
    def.buttonVisible = (app, ...rest) => visible(app, ...rest) || steamAchievements.get(app?.appid)?.nTotal > 0;
    def.buttonVisible.sraOriginal = visible;
    toolbarButton = { def, visible };
  };
  // Missing art gets a neutral cup.
  const cup = "data:image/svg+xml," + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect width="64" height="64" fill="#243445"/><path fill="#8299ae" d="M16 12h32v4h8v6q0 12-14 13l-7 5v7h8v5H21v-5h8v-7l-7-5Q8 34 8 22v-6h8zm0 8h-4q0 9 7 10zm32 0-3 10q7-1 7-10z"/></svg>');
  const feedSteam = (appid, p) => {
    const store = steamUI.achievementStore();
    if (!store || p?.state === "error") return;  // a failed fetch keeps what Steam already shows
    noteUnlocks(appid, p);
    const page = pages.get(appid);
    if (page && page !== current) page.payload = p;  // its overlay, or a late answer: the page opens with it
    const steamid = window.App?.m_CurrentUser?.strSteamID, main = steamid ? toRows(p) : [];  // the queries are kept per Steam account
    const view = main.length ? activeView(appid, p) : null, viewKey = view?.key ?? "default";
    if ((!main.length && !steamAchievements.has(appid)) || (seeded.get(appid)?.payload === p && seeded.get(appid)?.viewKey === viewKey)) return;
    const achieved = main.filter((r) => r.bAchieved), unachieved = main.filter((r) => !r.bAchieved && !r.bHidden), hidden = main.filter((r) => r.bHidden);
    const byID = (list) => Object.fromEntries(list.map((r) => [r.strID, r]));
    if (main.length) {
      hookToolbarButton();
      seeded.set(appid, { payload: p, viewKey, entries: seedOf(appid, p, steamid, view?.set) });
      applySeed(appid);
      // The old store: the overlay's Game Overview still lists recent unlocks from it.
      store.m_mapMyAchievements.set(appid, { data: { achieved: byID(achieved), unachieved: byID(unachieved), hidden: byID(hidden) } });
      store.m_mapGlobalAchievements.set(appid, { data: Object.fromEntries(main.filter((r) => r.flAchieved != null).map((r) => [r.strID, r.flAchieved])) });
    } else {
      unseed(appid);
      store.m_mapMyAchievements.delete(appid);
      store.m_mapGlobalAchievements.delete(appid);
    }
    steamAchievements.set(appid, { nTotal: main.length, nAchieved: achieved.length, vecHighlight: achieved, vecUnachieved: unachieved, vecAchievedHidden: hidden });
    applyDetails(appid);
    if (main.length) {
      setProgress(appid, { unlocked: achieved.length, total: main.length, ps3: hasTrophies(p), local: isLocal(p) });
      for (const [doc, m] of [...setMounts]) if (m.appid === appid) ensureSets(doc, appid, m.pad);
      for (const { doc, appid: id, pad } of activeAchPages()) if (id === appid && !setMounts.has(doc)) ensureSets(doc, id, pad);
    } else { steamAchievements.delete(appid); forgetProgress(appid); }
  };
  // Hide Show Global Stats without rates. Otherwise label the source or the estimates.
  // Steam translates the label and reuses the page. Find the first of its two switches by layout.
  const markGlobalStats = (doc, appid) => {
    if (!doc) return;
    const p = seeded.get(appid)?.payload;
    if (!isLocal(p)) return doc.querySelectorAll("[data-sra-stats]").forEach((n) => { n.style.display = ""; n.removeAttribute("data-sra-stats"); });
    const known = p.achievements.some((r) => r.rarity != null);
    for (const s of doc.querySelectorAll("[role=switch]:not(input)")) {
      const row = s.parentElement, both = row?.parentElement;
      if (both?.children.length !== 2 || both.firstElementChild !== row || both.lastElementChild.querySelectorAll("[role=switch]").length !== 1) continue;
      row.style.display = known ? "" : "none";
      row.setAttribute("data-sra-stats", !known ? "none" : isSaga(p) ? "xbox" : "estimates");
    }
  };
  // A PS3 game's complete set on a library tile. Only React knows which game a tile is for.
  const markPlatinum = (doc) => {
    for (const award of doc.querySelectorAll('span[style*="--award-base"]')) {
      let fiber = award[Object.keys(award).find((k) => k.startsWith("__reactFiber"))];
      while (fiber && !fiber.memoizedProps?.app?.appid) fiber = fiber.return;
      award.parentElement.toggleAttribute("data-sra-platinum", !!progress.get(fiber?.memoizedProps.app.appid)?.ps3);
    }
  };
  const loadForOverlay = safe(async (appid, method) => {
    const account = accountVersion, gens = snapshotGens();
    const shortcut = await steamUI.shortcut(appid);
    if (!shortcut.exe || disposed) return;
    const panel = await askPanel(method, shortcut);
    if (!disposed && account === accountVersion && genUnchanged(panel?.provider, gens) && tracksAchievements(appid)) feedSteam(appid, panel);
  });
  const overlays = new WeakMap();  // Steam's overlay window → whether it was open at the last tick
  let lastInGame = null;  // the Game Mode in-game Achievements route at the last tick
  const overlayDocs = () => [...g_PopupManager.m_mapPopups.values()].map((p) => p.m_popup?.document)
    .concat((SteamUIStore.WindowStore?.OverlayWindows ?? []).map((w) => w.BrowserWindow?.document)).filter((d) => d?.head);
  // Steam rebuilds an overview from each update it gets: put the values back right after. The prototype is found through
  // an app Steam has loaded, and at login the script often arrives before Steam has any: each tick looks again until then.
  let overviewProto = null, initFromProto = null;
  const hookOverviews = () => {
    if (overviewProto) return;
    let o = Object.getPrototypeOf(appStore.m_mapApps.values().next().value ?? {});
    while (o && !Object.prototype.hasOwnProperty.call(o, "InitFromProto")) o = Object.getPrototypeOf(o);
    if (!o) return;
    overviewProto = o;
    initFromProto = o.InitFromProto.sraOriginal ?? o.InitFromProto;
    o.InitFromProto = function (...args) {
      originalTimes.delete(this);
      const r = initFromProto.apply(this, args);
      try { applyOverview(this); } catch (_) {}
      return r;
    };
    o.InitFromProto.sraOriginal = initFromProto;
  };
  safe(hookOverviews)();
  // All shortcuts, or one (after it was played). Shortcuts the app no longer has playtime for go back to none.
  // A failed sync (RA or the app not answering) changes nothing and tries again in a minute; so do the games RA failed to answer for.
  let playtimeRetry = null;
  const retryPlaytimes = () => { clearTimeout(playtimeRetry); playtimeRetry = setTimeout(() => syncPlaytimes(), 60000); };
  const syncLocal = safe(async (shortcuts) => {
    const gens = snapshotGens();
    for (const r of await call("localProgress", { shortcuts }, 180000)) {
      if (disposed || !genUnchanged(r.provider, gens)) continue;
      if (r.provider) providerGames(r.provider).add(r.appid);
      const ps3 = r.provider === "rpcs3";
      const isTrophy = (ps3 && !steamStyle) || (r.provider === "recomp" && recompTrophies && !!r.trophies);
      if (r.total) setProgress(r.appid, { ...r, ps3: isTrophy, local: true }); else forgetProgress(r.appid);
      if (r.recent) noteUnlocks(r.appid, { state: "matched", provider: r.provider, achievements: r.recent }, true);
      if (r.lastPlayed) {
        playtimes.set(r.appid, { appid: r.appid, minutes: r.minutes ?? 0, lastPlayed: r.lastPlayed, twoWeeks: 0, total: r.total, unlocked: r.unlocked, ps3: isTrophy, local: true });
        applyOverview(appStore.GetAppOverviewByAppID(r.appid));
        applyDetails(r.appid);
        savePlaytimes();
      }
    }
  });
  let syncSequence = 0, latestFullSync = 0;
  const latestGameSync = new Map();
  const syncPlaytimes = safe(async (only) => {
    const account = accountVersion, mine = ++syncSequence;
    if (only) latestGameSync.set(only.appid, mine);
    else { latestFullSync = mine; latestGameSync.clear(); }
    const stale = () => disposed || account !== accountVersion || mine < latestFullSync || (only && latestGameSync.get(only.appid) !== mine);
    let rows, unread, here;
    try {
      const shortcuts = only ? [only] : await listShortcuts();
      if (stale()) return;
      syncLocal(shortcuts);
      here = new Set(shortcuts.map((s) => s.appid));
      unread = new Set(shortcuts.filter((s) => !s.exe).map((s) => s.appid));
      rows = await call("playtimes", { shortcuts }, 600000);
    } catch (e) { if (!stale()) retryPlaytimes(); throw e; }
    if (stale() || !Array.isArray(rows)) return;
    const keep = new Set(rows.map((r) => r.appid));
    if (!only) {
      clearTimeout(playtimeRetry);
      for (const [id, t] of playtimes) if (!unread.has(id) && !keep.has(id) && !latestGameSync.has(id) && !(t.local && here.has(id))) removePlaytime(id);
    }
    if (rows.some((r) => r.failed) || unread.size) retryPlaytimes();
    for (const r of rows) if (!r.failed && !(latestGameSync.get(r.appid) > mine)) applyPlaytime(r);
    savePlaytimes();
  });
  const applyPlaytime = ({ recent, ...r }) => {
    if (recent) noteUnlocks(r.appid, { state: "matched", achievements: recent }, true);
    playtimes.set(r.appid, r);
    applyOverview(appStore.GetAppOverviewByAppID(r.appid));
    applyDetails(r.appid);
    setProgress(r.appid, r);
  };
  // shortcut: a game played on another device shows up at the next hourly sync
  const playtimeInterval = setInterval(() => { syncPlaytimes(); syncLibrary(); }, 3600000);
  let playtimesSynced = false;

  // ---------------------------------------------------------------- All Games and Installed in Big Picture (docs/steam-internals.md Q19)
  // Big Picture leaves every shortcut out of both tabs. X on its Non-Steam tab opens a menu that puts them back: the matched ones
  // in All Games, every installed one in Installed.
  const ALL_GAMES_KEY = "sra-show-in-all-games", INSTALLED_KEY = "sra-show-in-installed";
  let showInAllGames = readSetting(ALL_GAMES_KEY) === "1", showInInstalled = readSetting(INSTALLED_KEY) === "1";
  // The hook: what to put back on dispose, and `extra` and `installed`, observables so Steam redraws a tab when they change.
  let allGames = null;
  const syncAllGames = () => {
    if (!allGames && !hookAllGames()) return;
    const want = showInAllGames ? new Set([...progress].filter(([, r]) => r.total > 0).map(([id]) => id)) : new Set();
    const cur = allGames.extra.get();
    if (want.size !== cur.size || [...want].some((id) => !cur.has(id))) allGames.extra.set(want);
    if (allGames.installed.get() !== showInInstalled) allGames.installed.set(showInInstalled);
  };
  const hookAllGames = () => {
    const admin = Object.getOwnPropertySymbols(collectionStore).find((s) => s.description === "mobx administration");
    const values = collectionStore[admin]?.values_, all = values?.get("allGamesCollection"), local = values?.get("localGamesCollection"), observable = steamUI.observable();
    let proto = Object.getPrototypeOf(appStore.m_mapApps.values().next().value ?? {});
    while (proto && !Object.prototype.hasOwnProperty.call(proto, "BIsShortcut")) proto = Object.getPrototypeOf(proto);
    if (!all?.derivation || !observable || !proto) return false;
    const isShortcut = proto.BIsShortcut.sraOriginal ?? proto.BIsShortcut;
    const extra = observable.box(new Set(), { deep: false }), installed = observable.box(false);
    // Steam builds these lists by dropping whatever BIsShortcut() says; only during that build, the listed games aren't shortcuts.
    // Nothing may be written to Steam's stores in here: this runs inside a MobX computed.
    let letThrough = null;
    proto.BIsShortcut = function () { return letThrough?.(this.appid) ? false : isShortcut.call(this); };
    proto.BIsShortcut.sraOriginal = isShortcut;
    const hooked = [];
    const hook = (computed, rule) => {
      const derivation = computed.derivation.sraOriginal ?? computed.derivation;
      computed.derivation = function () {
        const before = letThrough;
        letThrough = rule();
        try { return derivation.call(this); } finally { letThrough = before; }
      };
      computed.derivation.sraOriginal = derivation;
      hooked.push({ computed, derivation });
      computed.trackAndCompute();  // Steam built the list before this hook: this run makes it depend on `extra` or `installed`
    };
    hook(all, () => { const ids = extra.get(); return (id) => ids.has(id); });
    // Steam has already left out what isn't installed, such as the RetroAchievements games without a ROM.
    if (local?.derivation) hook(local, () => { const on = installed.get(); return () => on; });
    allGames = { hooked, proto, isShortcut, extra, installed };
    return true;
  };
  // Steam's context menu with on/off rows, for a controller. `back` finds what gets focus when it closes.
  const openToggleMenu = (doc, host, rows, back, note) => {
    closeOverlay?.();
    ensureStyle(doc);
    const M = steamUI.classes("BasicContextMenuModal", "BasicContextMenuContainer", "contextMenuItem"), nav = [], focused = c(M, "Focused").split(" ").filter(Boolean);
    const items = rows.map((row) => {
      const item = el(doc, "div", { class: `${c(M, "contextMenuItem")} contextMenuItem Panel sra-item sra-menu-row`, role: "menuitemcheckbox", tabindex: "0",
        onfocus: () => item.classList.add(...focused), onblur: () => item.classList.remove(...focused), onclick: () => { if (row.run) { close(); return row.run(); } row.toggle(); draw(); } });
      const draw = () => { if (row.run) { item.setAttribute("role", "menuitem"); return item.replaceChildren(el(doc, "span", {}, row.label)); } item.replaceChildren(el(doc, "span", {}, row.label), el(doc, "span", {}, row.on() ? "On" : "Off")); item.setAttribute("aria-checked", String(row.on())); };
      draw();
      return item;
    });
    const node = el(doc, "div", { class: `BasicUIContextMenu ${c(M, "BasicContextMenuModal")} sra-menu`, onclick: (e) => { if (e.target === node) close(); } },
      el(doc, "div", { class: `${c(M, "BasicContextMenuContainer")} Panel` },
        el(doc, "div", { class: `${c(M, "contextMenuContents")} Panel sra-column`, role: "menu", "aria-label": "RetroAchievements" }, note && el(doc, "div", { class: "sra-menu-note" }, note), items)));
    const close = () => { nav.reverse().forEach((fn) => { try { fn(); } catch (_) {} }); node.remove(); closeOverlay = null; takeFocus(back?.() ?? navNodeFor(doc, host)); };
    // A and the D-pad reach the items; everything else stays in the menu, and B closes it.
    node.addEventListener("vgp_onbuttondown", safe((e) => {
      const button = e.detail?.button;
      if (button === BTN.OK || (button >= BTN.DIR_UP && button <= BTN.DIR_RIGHT)) return;
      handled(e);
      if (button === BTN.CANCEL) close();
    }));
    node.addEventListener("vgp_ondirection", handled);  // past the first or last row
    host.append(node);
    closeOverlay = close;
    takeFocus(registerNav(doc, node, nav, { [BTN.OK]: "Select", [BTN.CANCEL]: "Close", [BTN.SECONDARY]: null })[0]);
  };
  const openNonSteamMenu = (doc, host) => openToggleMenu(doc, host, [{ label: "Show in All Games", on: () => showInAllGames, toggle: () => {
    showInAllGames = !showInAllGames;
    saveSetting(ALL_GAMES_KEY, showInAllGames ? "1" : "0");
    syncAllGames();
  } }, allGames.hooked.length > 1 && { label: "Show in Installed", on: () => showInInstalled, toggle: () => {
    showInInstalled = !showInInstalled;
    saveSetting(INSTALLED_KEY, showInInstalled ? "1" : "0");
    syncAllGames();
  } }, pageHooks.length && { label: "Add Games…", run: () => go(ADD_PAGE) }, pageHooks.length && { label: "RetroAchievements settings", run: () => go(SETTINGS_PAGE) }].filter(Boolean));
  let optionsDoc = null;
  const onLibraryPad = safe((e) => {
    if (e.detail?.button !== BTN.SECONDARY) return;
    const doc = e.currentTarget, host = steamUI.findClass(doc, "DesktopApps");
    if (host?.contains(e.target) && !e.target.closest(".sra-menu")) { handled(e); openNonSteamMenu(doc, host); }
  });
  const ensureNonSteamOptions = (doc) => {
    if (!allGames) return;
    if (optionsDoc !== doc) {
      optionsDoc?.removeEventListener("vgp_onbuttondown", onLibraryPad, true);
      doc.addEventListener("vgp_onbuttondown", onLibraryPad, true);  // capture: Steam's grid stops the event before it reaches the document
      optionsDoc = doc;
    }
    const host = steamUI.findClass(doc, "DesktopApps"), hostNode = host && navNodeFor(doc, host), map = hostNode?.m_Properties?.actionDescriptionMap;
    // Steam's footer reads this up the focus tree; a redraw of the tab clears it, so each tick checks.
    if (hostNode && !map?.[BTN.SECONDARY]) hostNode.SetProperties({ ...hostNode.m_Properties, actionDescriptionMap: { ...map, [BTN.SECONDARY]: "RetroAchievements" } });
  };

  // ---------------------------------------------------------------- games that aren't installed (docs/steam-internals.md Q22)
  // With "All RetroAchievements games" on, every game the user has played is in Steam's library: one without a shortcut gets an entry
  // in Steam's app list, in memory only, marked "ready to install" so Steam draws its own Install button. Nothing is saved to Steam.
  const LIBRARY_EDITS_DB = "sra-library-edits";
  const LIBRARY_KEY = "sra-library", LIBRARY_ON_KEY = "sra-show-library", LIBRARY_REMOVED_KEY = "sra-library-removed";
  const LIBRARY_ID = 0xFA000000;  // + the RA game id: the same appid every time, so Steam's favorites and collections keep working
  const READY_TO_INSTALL = 9;     // Steam's display status
  const library = {
    on: readSetting(LIBRARY_ON_KEY) === "1", rows: storedRows(LIBRARY_KEY).filter((r) =>
      Number.isInteger(r?.gameId) && r.gameId > 0 && r.gameId <= 0xffffffff - LIBRARY_ID && typeof r.title === "string"),
    removed: new Set(storedRows(LIBRARY_REMOVED_KEY).filter(Number.isInteger)),
    games: new Map(),      // appid → row, for the entries now in Steam's app list
    installed: new Map(),  // game id → the shortcut it became, until the app's list leaves it out
    art: new Map(),        // game id → SteamGridDB's URLs per kind, null while asking
    edits: new Map(),      // game id → what the user changed in Add Games (see `dressGame`); the game gets it when it's installed
    alive: true, status: "", onstatus: null, onart: null, timer: null, seq: 0, shortcuts: null,
  };
  const LIBRARY_TEXT = "The games you've played on RetroAchievements but don't have in Steam are listed below. The checked ones show in your library, with an Install button.";
  const libraryHooks = [];
  const libraryStatus = (text) => { library.status = text; library.onstatus?.(); };
  // Replaces a Steam function until dispose; `make` gets the original.
  const hookLibrary = (owner, name, make, hooks = libraryHooks) => {
    const now = owner?.[name], own = Object.prototype.hasOwnProperty.call(owner ?? {}, name);
    if (typeof now !== "function") return log("error", `Steam's ${name} not found`);
    const real = now.sraOriginal ?? now;
    owner[name] = make(real);
    owner[name].sraOriginal = real;
    hooks.push(() => { if (own) owner[name] = real; else delete owner[name]; });
  };
  const hookSteamForLibrary = () => {
    if (libraryHooks.length) return;
    // Steam's client knows nothing of these games: answer for it, and never pass their ids on.
    hookLibrary(SteamClient.Apps, "RegisterForAppDetails", (real) => function (appid, callback) {
      if (!library.games.has(appid)) return real.apply(this, arguments);
      const timer = setTimeout(safe(() => { const row = library.games.get(appid); if (row) callback(libraryDetails(appid, row)); }), 0);
      return { unregister: () => clearTimeout(timer) };
    });
    hookLibrary(SteamClient.Installs, "OpenInstallWizard", (real) => function (appids, ...rest) {
      const ours = appids.filter((id) => library.games.has(id)), theirs = appids.filter((id) => !library.games.has(id));
      if (ours.length) openInstall(ours[0]);
      return theirs.length || !ours.length ? real.call(this, theirs, ...rest) : undefined;
    });
    // "Delete" in the game's menu: the same as clearing its box in Add Games.
    hookLibrary(SteamClient.Apps, "RemoveShortcut", (real) => function (appid) {
      const row = library.games.get(appid);
      if (!row) return real.apply(this, arguments);
      showInLibrary([row], false);
    });
    // Art comes straight from the web; asked for when Steam first draws the game, so a long list costs nothing.
    hookLibrary(appStore, "GetCustomImageURLs", (real) => function (app, assetType) {
      const row = library.games.get(app?.appid);
      if (!row) return real.apply(this, arguments);
      const url = libraryImage(row, ["grid", "hero", "logo", "wide"][assetType]);
      return url ? [url] : [];
    });
    hookLibrary(appStore, "GetIconURLForApp", (real) => function (app) {
      const row = library.games.get(app?.appid);
      return row ? libraryImage(row, "icon") ?? null : real.apply(this, arguments);
    });
  };
  const showInLibrary = (rows, on) => {
    for (const { gameId } of rows) on ? library.removed.delete(gameId) : library.removed.add(gameId);
    saveSetting(LIBRARY_REMOVED_KEY, JSON.stringify([...library.removed]));
    applyLibrary();
  };
  const libraryImage = (row, kind) => {
    const pick = library.edits.get(row.gameId)?.art?.[kind];
    if (pick !== undefined) return fileURL(pick) || pick?.url;
    if (kind === "icon") return row.iconURL;
    if (artwork.on && !library.art.has(row.gameId)) loadLibraryArt(LIBRARY_ID + row.gameId, row);
    const art = artwork.on ? library.art.get(row.gameId) : undefined;  // null: on its way
    return art?.[kind] ?? (kind === "grid" && art !== null ? row.boxArtURL : null);
  };
  // In IndexedDB: the user's own images are too big for localStorage. `act` gets the store and returns its requests.
  const editsStore = (mode, act) => new Promise((resolve, reject) => {
    const open = indexedDB.open(LIBRARY_EDITS_DB, 1);
    open.onblocked = () => reject(new Error("Steam is still using the artwork database"));
    open.onupgradeneeded = () => open.result.createObjectStore("edits");
    open.onerror = () => reject(open.error);
    open.onsuccess = () => {
      const db = open.result;
      db.onversionchange = () => db.close();
      try {
        const tx = db.transaction("edits", mode), requests = act(tx.objectStore("edits"));
        tx.oncomplete = () => { db.close(); resolve(requests); };
        tx.onabort = () => { db.close(); reject(tx.error); };
      } catch (e) { db.close(); reject(e); }
    };
  });
  const redrawLibraryGames = (gameIds) => {
    applyLibrary();  // the names and sort names
    const ids = gameIds.map((gameId) => LIBRARY_ID + gameId).filter((id) => library.games.has(id));
    if (ids.length) appStore.m_mapApps.merge(new Map(ids.map((id) => [id, libraryOverview(id, library.games.get(id))])));  // the images
  };
  const editLibraryGame = async (gameId, edit, rematch) => {
    const keep = edit.name || edit.sortName || edit.game || Object.keys(edit.art ?? {}).length;
    keep ? library.edits.set(gameId, edit) : library.edits.delete(gameId);
    if (rematch) library.art.delete(gameId);
    redrawLibraryGames([gameId]);
    await editsStore("readwrite", (store) => keep ? store.put(edit, gameId) : store.delete(gameId));
  };
  // Add Games waits for this: an edit made before it would replace the saved ones.
  const editsLoaded = editsStore("readonly", (store) => [store.getAllKeys(), store.getAll()]).then(([ids, edits]) => {
    ids.result.forEach((gameId, i) => {
      library.edits.set(gameId, edits.result[i]);
      library.art.delete(gameId);  // asked for before the picked match was known
    });
    if (library.games.size) redrawLibraryGames(ids.result);
  }).catch((e) => log("error", `library edits: ${e?.message ?? e}`));
  const artQueue = [];
  let artWorkers = 0, artPausedUntil = 0, artRetryTimer = null, libraryArtMtime = 1;
  const loadLibraryArt = (appid, row) => {
    if (Date.now() < artPausedUntil) return;
    library.art.set(row.gameId, null);
    artQueue.push([appid, row]);
    // Out of Steam's drawing: a reply changes its app list.
    if (artWorkers < 3) { artWorkers++; setTimeout(safe(async () => {
      try {
        for (let next; (next = artQueue.shift());) {
          const [id, r] = next;
          if (!library.on || (!library.games.has(id) && !library.removed.has(r.gameId))) { library.art.delete(r.gameId); continue; }  // switched off, or installed by now
          try {
            const match = () => library.edits.get(r.gameId)?.game?.id, picked = match();
            const urls = picked ? Object.fromEntries(Object.entries((await artMatch(r.title, picked)).images).map(([kind, i]) => [kind, i.url]))
              : await call("artworkURLs", { gameId: r.gameId, title: r.title }, 60000);
            if (match() === picked) library.art.set(r.gameId, urls);
          } catch (e) {
            // A rate limit or no network: every game would hit it, so all of them wait and ask again after the cooldown.
            artPausedUntil = Date.now() + 60000;
            const deferred = [next, ...artQueue.splice(0)];
            for (const [waiting, q] of deferred) {
              library.art.delete(q.gameId);
              if (q !== r) library.onart?.(q.gameId);
              if (waiting !== id && library.games.has(waiting)) appStore.m_mapApps.set(waiting, libraryOverview(waiting, library.games.get(waiting)));  // back to the box art
            }
            clearTimeout(artRetryTimer);
            artRetryTimer = setTimeout(safe(() => {
              if (!library.on || !artwork.on) return;
              for (const [waiting, q] of deferred) if (library.games.has(waiting) && !library.art.has(q.gameId)) loadLibraryArt(waiting, q);
            }), 60500);
            log("error", `library artwork: ${e?.message ?? e}`);
          }
          if (library.games.has(id)) appStore.m_mapApps.set(id, libraryOverview(id, library.games.get(id)));  // a new entry: Steam draws it again
          library.onart?.(r.gameId);
        }
      } finally { artWorkers--; }
    }), 0); }
  };
  // Filled in by Steam's own initializer, which reads each field through a method of the client's message.
  const libraryOverview = (appid, row) => {
    const fields = { appid, display_name: row.name, display_name_elanguage: -1, sort_as: row.sortName, has_custom_sort_as: !!row.sortName, app_type: SHORTCUT, visible_in_game_list: true, subscribed_to: true,
      gameid: String((BigInt(appid) << 32n) | 0x2000000n), minutes_playtime_forever: row.minutes, minutes_playtime_last_two_weeks: 0,
      rt_last_time_played: row.lastPlayed, rt_recent_activity_time: row.lastPlayed, rt_original_release_date: 0, rt_steam_release_date: 0,
      xbox_controller_support: -1, most_available_clientid: "0", selected_clientid: "0",
      rt_custom_image_mtime: ++libraryArtMtime,  // increments on redraw so Steam busts cached custom artwork after edits
      per_client_data: [{ toObject: () => ({ clientid: "0", client_name: "", display_status: READY_TO_INSTALL, status_percentage: 0, installed: false, is_available_on_current_platform: true }) }],
      store_tag: [], store_category: [], content_descriptors: [], remote_per_client_data: [] };
    const overview = new overviewProto.constructor();
    overview.InitFromProto(new Proxy({}, { get: (_, key) => () => fields[key] }));
    return overview;
  };
  // What Steam's client answers for a shortcut, with nothing on disk.
  const libraryDetails = (appid, row) => ({ unAppID: appid, strDisplayName: row.name, eDisplayStatus: READY_TO_INSTALL, rtLastTimePlayed: row.lastPlayed, nPlaytimeForever: row.minutes,
    strShortcutExe: "", strShortcutStartDir: "", strShortcutLaunchOptions: "", strLaunchOptions: "", bShortcutIsVR: false, strFlatpakAppID: "",
    strResolutionOverride: "Default", vecLanguages: [], selectedLanguage: { strShortName: "none" }, eAutoUpdateValue: 1, eCloudSync: 0, eCloudStatus: 1, bCloudEnabledForAccount: false,
    bCloudAvailable: false, bCloudEnabledForApp: false, strCloudBytesUsed: "", strCloudBytesAvailable: "", lDiskUsageBytes: 0, lDlcUsageBytes: 0, nBuildID: 0, rtLastUpdated: 0, rtPurchased: 0,
    iInstallFolder: -1, strInstallFolder: "", bHasAnyLocalContent: false, bIsSubscribedTo: true, eAppOwnershipFlags: 2049, eAppUpdateError: 0, strOwnerSteamID: App.m_CurrentUser.strSteamID,
    strLockedBySteamID: "76561197960265728", unTimedTrialSecondsAllowed: 0, unTimedTrialSecondsPlayed: 0, bOverlayEnabled: true, strHomepageURL: "", strDeveloperName: "", strManualURL: "", strSelectedBeta: "",
    vecLegacyCDKeys: [], vecChildConfigApps: [], vecBetas: [], vecDLC: [], vecMusicAlbums: [], vecScreenShots: [], nScreenshots: 0, vecPlatforms: ["windows", "osx", "linux"],
    strCompatToolName: "", strCompatToolDisplayName: "", nCompatToolPriority: 0, vecDeckCompatTestResults: [], vecSteamOSCompatTestResults: [], vecSteamMachineCompatTestResults: [], vecSteamFrameCompatTestResults: [],
    achievements: steamAchievements.get(appid) ?? { nTotal: 0, nAchieved: 0, vecHighlight: [], vecUnachieved: [], vecAchievedHidden: [] } });
  const sameLibRow = (a, b) => !!a && a.gameId === b.gameId && a.consoleId === b.consoleId && a.title === b.title && a.consoleName === b.consoleName
    && a.name === b.name && a.sortName === b.sortName && a.minutes === b.minutes && a.lastPlayed === b.lastPlayed
    && a.unlocked === b.unlocked && a.total === b.total && a.iconURL === b.iconURL && a.boxArtURL === b.boxArtURL;
  // Makes Steam's app list match the setting and the last list from the app.
  const applyLibrary = safe(() => {
    const want = new Map(), titles = new Map();
    for (const row of library.rows) titles.set(row.title, (titles.get(row.title) ?? 0) + 1);
    if (library.on && library.alive && overviewProto) for (const row of library.rows) {
      const appid = LIBRARY_ID + row.gameId;
      if (library.removed.has(row.gameId) || appStore.m_mapApps.has(library.installed.get(row.gameId))) continue;
      if (appStore.m_mapApps.has(appid) && !library.games.has(appid)) continue;  // a real shortcut happens to have this id
      const edit = library.edits.get(row.gameId);
      want.set(appid, { ...row, name: edit?.name || (titles.get(row.title) > 1 ? `${row.title} (${row.consoleName})` : row.title), sortName: edit?.sortName });
    }
    const gone = [...library.games.keys()].filter((id) => !want.has(id));
    const changed = [...want].filter(([id, row]) => !appStore.m_mapApps.has(id) || !sameLibRow(library.games.get(id), row));
    if (!gone.length && !changed.length) return;
    if (changed.length) hookSteamForLibrary();
    leaveGamePage(gone);
    for (const id of gone) {
      if (steamAchievements.has(id)) { feedSteam(id, null); steamAchievements.delete(id); }
      forgetProgress(id);
      library.games.delete(id);
      appDetailsStore.m_mapAppData.delete(id);
    }
    for (const [id, row] of changed) library.games.set(id, row);
    const added = new Map(changed.map(([id, row]) => [id, libraryOverview(id, row)])), drop = new Set(gone);
    // One change for the whole list (merge and replace are MobX transactions): Steam sorts and redraws its library after each.
    if (gone.length) appStore.m_mapApps.replace(new Map([...appStore.m_mapApps].filter(([id]) => !drop.has(id))));
    if (added.size) appStore.m_mapApps.merge(added);
    collectionStore.OnAppOverviewChange([...added.values()], gone);
    for (const [id, row] of changed) setProgress(id, row);
  });
  // Steam's page for a game that's going away would have nothing to draw.
  const leaveGamePage = (gone, to) => {
    const surface = steamUI.surface();
    if (!surface || !gone.includes(steamUI.appid(surface))) return;
    surface.bpm ? SteamUIStore.Navigate(to ?? "/library") : MainWindowBrowserManager.m_history.push(to ?? "/library/home");
  };
  const syncLibrary = safe(async () => {
    clearTimeout(library.timer);
    if (!library.on) return;
    const mine = ++library.seq;
    if (!library.games.size) libraryStatus("Loading your games…");
    let rows;
    try {
      rows = await call("library", { shortcuts: await listShortcuts() }, 600000);
    } catch (e) {
      if (mine === library.seq && library.on) { libraryStatus("Couldn't reach RetroAchievements. Trying again in a minute."); library.timer = setTimeout(() => syncLibrary(), 60000); }
      throw e;
    }
    if (mine !== library.seq || !library.on) return;
    library.rows = rows;
    saveSetting(LIBRARY_KEY, JSON.stringify(rows));
    applyLibrary();
    if (rows.length) return libraryStatus(LIBRARY_TEXT);
    const settings = await call("settings");
    if (mine === library.seq && library.on) libraryStatus(settings.username
      ? "You've already added every game you've played on RetroAchievements." : "Sign in to RetroAchievements first, with the RetroAchievements button.");
  });
  // Another account's games, and the ones it hid, aren't this one's.
  const forgetLibrary = () => {
    library.seq++;
    library.rows = [];
    library.removed.clear();
    library.installed.clear();
    [LIBRARY_KEY, LIBRARY_REMOVED_KEY].forEach((key) => saveSetting(key, null));
    applyLibrary();
  };
  const setLibrary = (on) => {
    if (library.on === on) return;
    library.seq++;
    library.on = on;
    saveSetting(LIBRARY_ON_KEY, on ? "1" : "0");
    libraryStatus("");
    applyLibrary();
    syncLibrary();
  };
  // A shortcut added or removed anywhere in Steam changes which games are missing and which need playtime/progress.
  let shortcutSyncTimer = null;
  const watchShortcuts = () => {
    const others = appStore.m_mapApps.size - library.games.size;
    if (library.shortcuts !== null && library.shortcuts !== others) {
      clearTimeout(shortcutSyncTimer);
      shortcutSyncTimer = setTimeout(() => { syncPlaytimes(); if (library.on) syncLibrary(); }, 5000);
    }
    library.shortcuts = others;
  };
  // Without the app these games' pages and Install buttons do nothing: they leave when it stops answering, and return with it.
  const libraryInterval = setInterval(safe(async () => {
    if (!library.on || !library.rows.length) return;
    let alive = true;
    try { await call("consoles", {}, 10000); } catch (e) { alive = !/timed out/.test(e?.message); }
    if (alive === library.alive) return;
    library.alive = alive;
    applyLibrary();
  }), 20000);

  // Steam's Install button on one of them: pick the ROM (from the ROM folders, or any file on the desktop), check it, add the shortcut.
  const openInstall = safe(async (appid) => {
    const surface = steamUI.surface(), row = library.games.get(appid);
    if (!surface || !row) return;
    const { doc, bpm } = surface;
    ensureStyle(doc);
    const body = el(doc, "div", { class: "sra-dialog-body sra-column" }), footer = el(doc, "div", { class: "sra-footer" });
    const nav = [];
    let seq = 0;
    const node = overlay(doc, "Install", el(doc, "div", { class: "sra-install-game" }, el(doc, "img", { src: row.iconURL, alt: "" }),
      el(doc, "div", {}, el(doc, "div", { class: "sra-row-title", title: row.title }, row.title), el(doc, "div", { class: "sra-muted" }, row.consoleName))), body, footer);
    // `items` can be chosen with the mouse, Enter or a controller's A.
    const show = (nodes, foot = []) => {
      nav.splice(0).reverse().forEach((fn) => { try { fn(); } catch (_) {} });
      body.replaceChildren(...nodes.filter(Boolean));
      footer.replaceChildren(...foot);
      footer.style.display = foot.length ? "" : "none";
      if (bpm) takeFocus(registerNav(doc, node, nav, { [BTN.OK]: "Select", [BTN.CANCEL]: "Close" })[0]);
      else (body.querySelector(".sra-pick") ?? footer.querySelector("button") ?? node.querySelector("button")).focus({ preventScroll: true });
    };
    const pick = (title, detail, side, onclick) => el(doc, "div", { class: "sra-row sra-pick sra-item", role: "button", tabindex: "0", onclick,
        onkeydown: (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); if (!e.repeat) return onclick(); } }, onfocus: (e) => e.currentTarget.scrollIntoView({ block: "nearest" }) },
      el(doc, "div", { class: "sra-row-main" }, el(doc, "div", { class: "sra-row-title" }, title), detail && el(doc, "div", { class: "sra-muted" }, detail)), side && el(doc, "div", { class: "sra-row-side" }, side));
    const muted = (text) => el(doc, "div", { class: "sra-muted" }, text);
    const back = () => el(doc, "button", { class: "sra-btn", onclick: () => chooseRom() }, "Back");
    if (bpm) {
      // The controller only reaches what's inside Steam's focus tree for the main window; the rest of the page sits in it too.
      const context = FocusNavController.m_rgAllContexts.find((x) => x.m_rootWindow === doc.defaultView);
      const tree = context?.m_rgGamepadNavigationTrees.find((t) => t.id === "GamepadUI_Full_Root") ?? context?.m_LastActiveNavTree;
      const behind = tree?.GetLastFocusedNode();
      node.classList.add("sra-couch");
      tree?.m_Root.m_element?.append(node);
      node.sraClosed = () => { nav.splice(0).reverse().forEach((fn) => { try { fn(); } catch (_) {} }); takeFocus(behind); };
      // B closes, and nothing gets to the page behind. Steam's root turns A and the D-pad into events of their own on the item, so those
      // pass here; a direction the list didn't use stops at the dialog.
      node.addEventListener("vgp_onbuttondown", safe((e) => {
        const button = e.detail?.button;
        if (button === BTN.OK || (button >= BTN.DIR_UP && button <= BTN.DIR_RIGHT)) return;
        handled(e);
        if (button === BTN.CANCEL) closeOverlay?.();
      }));
      node.addEventListener("vgp_ondirection", handled);
    }

    let found = null, limit = 100;
    const chooseRom = async () => {
      const mine = ++seq;
      if (!found) {
        show([muted("Looking in your ROM folders…")]);
        let r;
        try { r = await call("romCandidates", { gameId: row.gameId, consoleId: row.consoleId, title: row.title, shortcuts: await listShortcuts() }, 180000); }
        catch (e) { if (mine === seq) failed("Looking in your ROM folders", e, "Try again"); return; }
        if (mine !== seq || !node.isConnected) return;
        found = r;
      }
      if (!found.consoleName) return show([muted(`This app can't add ${row.consoleName || "this console's"} games to Steam yet. You can still follow the achievements here.`), bpm && pick("Close", null, null, () => closeOverlay?.())]);
      const list = (items) => items.map((i) => pick(i.name, i.folder, i.inSteam ? "Already in Steam" : null, () => check(i.path)));
      const items = found.items.slice(0, limit), likely = items.filter((i) => i.likely), rest = items.filter((i) => !i.likely);
      show([
        items.length > 0 && muted("Pick your ROM. It gets checked first, then the game is added to Steam."),
        likely.length > 0 && head(doc, "Best matches"), ...list(likely),
        rest.length > 0 && head(doc, likely.length ? `Other ${found.consoleName} ROMs` : `Your ${found.consoleName} ROMs`), ...list(rest),
        found.items.length > items.length && pick(`Show all ${num(found.items.length)} ROMs`, null, null, () => { limit = Infinity; chooseRom(); }),
        !items.length && muted(`No ${found.consoleName} ROMs in ${found.folders.map((f) => f.path).join(", ") || "your ROM folders"}.${bpm ? " Put the ROM there, or install this game from Steam's desktop library to pick any file." : ""}`),
        bpm && !items.length && pick("Close", null, null, () => closeOverlay?.()),
      ], bpm ? [] : [muted(items.length ? "Not in the list?" : "Pick the game's ROM file."), el(doc, "button", { class: "sra-btn", onclick: async (e) => {
        const btn = e.currentTarget;
        if (btn.disabled) return;
        btn.disabled = true;
        let r;
        try { r = await call("chooseRomFile", {}, 600000); }
        catch (err) { if (node.isConnected) failed("Opening the file picker", err); return; }
        finally { btn.disabled = false; }
        if (r?.path && node.isConnected) check(r.path);
      } }, "Browse…")]);
    };
    const failed = (what, e, again = "Back") => {
      log("error", `${what}: ${e?.message ?? e}`);
      show([el(doc, "div", { class: "sra-error" }, `${what} failed. Try again.`), bpm && pick(again, null, null, () => chooseRom())], bpm ? [] : [el(doc, "button", { class: "sra-btn", onclick: () => chooseRom() }, again)]);
    };
    const check = async (path, emulator) => {
      const mine = ++seq, file = path.split(/[\\/]/).pop();
      show([muted(`Checking ${file}…`)]);  // a disc image can take a while to fingerprint
      let r;
      try { r = await call("checkRom", { gameId: row.gameId, consoleId: row.consoleId, title: row.title, path, emulator, shortcuts: await listShortcuts() }, 180000); } catch (e) { if (mine === seq) failed("Checking this ROM", e); return; }
      if (mine !== seq || !node.isConnected) return;
      const right = r.status === "match", about = [el(doc, "div", { class: "sra-row-title" }, file), el(doc, "div", { class: right ? "sra-ok" : "sra-notice" }, r.message ?? "This is the right ROM.")];
      // A ROM stands for one game: a second shortcut would take the first one's achievements along.
      if (r.existing) return show([...about, muted(`It's already in Steam as ${r.existing.name}.`),
        pick(`Open ${r.existing.name}`, null, null, () => { closeOverlay?.(); leaveGamePage([appid], `/library/app/${r.existing.appid}`); }),
        r.status !== "wrongGame" && pick(`Use it for ${row.title}`, null, null, () => finish(r.existing, true)),
        bpm && pick("Choose another ROM", null, null, () => chooseRom())], bpm ? [] : [back()]);
      // Nothing left to ask: the right ROM and one emulator for it, or the emulator was just chosen.
      if (r.shortcut && (emulator || (right && r.emulatorChoices.length < 2))) return install(r);
      if (r.status === "missing" || r.status === "blocked") return show([...about,
        bpm && pick("Choose another ROM", null, null, () => chooseRom())], bpm ? [] : [back()]);
      const names = r.shortcut ? r.emulatorChoices : r.emulatorChoices.filter((c) => c.id !== emulator && c.id !== r.emulator);
      show([...about, r.problem && el(doc, "div", { class: "sra-notice" }, r.problem),
        bpm && !right && pick("Choose another ROM", null, null, () => chooseRom()),  // first, so a second press of A doesn't add the wrong game
        names.length > 0 && head(doc, right ? "Play with" : "Add it anyway with"),
        ...names.map((c) => pick(c.name, null, right && c.id === r.emulator ? "Recommended" : null, () => c.id === r.emulator ? install(r) : check(path, c.id))),
        bpm && right && pick("Back", null, null, () => chooseRom())], bpm ? [] : [back()]);
    };
    const install = async (r) => {
      const mine = ++seq;
      show([muted("Adding to Steam…")]);
      const edit = library.edits.get(row.gameId), name = edit?.name || r.shortcut.name;
      const [added] = await addShortcuts([{ ...r.shortcut, name }]);
      if (added.error || !added.appid) { if (mine === seq && node.isConnected) failed("Adding the game", added.error ?? "No shortcut ID"); return; }
      safe(dressGame)(added.appid, row.title, edit);  // not awaited: art never holds up the add
      finish({ appid: added.appid, name, exe: r.shortcut.exe, launchOptions: r.shortcut.launchOptions }, r.status !== "match");
    };
    // `tell`: the app has to be told which game this is, since the ROM can't say.
    const finish = async (shortcut, tell) => {
      if (tell) {
        try { await call("chooseGame", { shortcut, gameId: row.gameId, consoleId: row.consoleId }, 60000); }
        catch (e) { log("error", `chooseGame: ${e?.message ?? e}`); }
      }
      for (let i = 0; i < 50 && !appStore.m_mapApps.has(shortcut.appid); i++) await new Promise((done) => setTimeout(done, 100));
      if (node.isConnected) closeOverlay?.();
      library.installed.set(row.gameId, shortcut.appid);
      leaveGamePage([appid], `/library/app/${shortcut.appid}`);  // the page that was open becomes the installed game's
      applyLibrary();
      syncPlaytimes(await steamUI.shortcut(shortcut.appid));
    };
    chooseRom();
  });

  // ---------------------------------------------------------------- Big Picture: pages made of Steam's own controls (docs/steam-internals.md Q25)
  // Steam's Settings get a RetroAchievements page, with Add Games behind it, and its Storage page lists the games the app knows.
  // All of it is React elements from Steam's own components, so the controller, sounds and on-screen keyboard are Steam's.
  const SETTINGS_PAGE = "/settings/retroachievements", ADD_PAGE = `${SETTINGS_PAGE}/add-games`;
  // Found by what their code says: the names change with every build.
  const CONTROLS = {
    Toggle: [/\(.ToggleField.,/], Dropdown: [/\(.DropDownField.,/], Text: [/childrenContainerWidth:.fixed./, /element\?\.focus/],
    Button: [/accessibilityNameOrder:/, /childrenLayout:/], Field: [/transparentBackground:/, /verticalAlignment:/, /iconLocation:/, /accessibilityId:/, /explainerTitle:/],
    Section: [/DialogSettingsSection/], Confirm: [/strMiddleButtonText:/, /bAlertDialog:/, /onGamepadCancel:/], Frame: [/titleClassName:/, /aria-labelledby/],
    Focusable: [/"flow-children":/, /focusWithinClassName:/, /onActivate:/], showModal: [/^async function/, /bHideMainWindowForPopouts:!0/],
    Primary: [/_DialogLayout/, /Primary/], Secondary: [/_DialogLayout/, /Secondary/],
  };
  let controls;  // null when this Steam lacks one of them: then there are no pages, and the log says why
  const steamControls = () => {
    if (controls !== undefined) return controls;
    const React = steamUI.findExport((v) => typeof v?.createElement === "function" && typeof v.useState === "function");
    const factory = steamUI.findExport((v) => typeof v?.jsx === "function" && typeof v.jsxs === "function");
    const code = steamUI.modules().flatMap((m) => Object.values(m)).flatMap((v) => {
      try { const f = typeof v === "function" ? v : v?.render; return typeof f === "function" ? [[v, String(f)]] : []; } catch (_) { return []; }
    });
    const found = Object.fromEntries(Object.entries(CONTROLS).map(([name, tests]) => [name, code.find(([, text]) => tests.every((t) => t.test(text)))?.[0]]));
    const missing = Object.entries({ React, factory, ...found }).filter(([, v]) => !v).map(([name]) => name);
    if (missing.length) log("error", `No pages in Big Picture: Steam's ${missing.join(", ")} not found`);
    return controls = missing.length ? null : { React, factory, h: React.createElement, ...found };
  };
  const bytesText = (n) => {
    const units = ["B", "KB", "MB", "GB", "TB"];
    let i = 0;
    while (n >= 1024 && i < units.length - 1) { n /= 1024; i++; }
    return `${n.toLocaleString(undefined, { maximumFractionDigits: n < 10 && i > 1 ? 2 : n < 100 && i > 1 ? 1 : 0 })} ${units[i]}`;
  };
  // Steam Deck and Bazzite's Game Mode. Nothing there can empty the Trash.
  const inGameMode = () => { try { return !!steamUI.findExport((v) => typeof v === "function" && /^function \w*\(\w*\)\s*\{[^}]*SteamUIConfig expected/.test(String(v)))?.()?.IN_GAMESCOPE; } catch (_) { return false; } };
  const bpmWindow = () => steamUI.surface()?.doc.defaultView ?? window;
  const notAnswering = "Steam RetroAchievements isn't answering. Open the app, then try again.";

  // Steam's Storage page asks its client for each library's games. Ours are added to the answer, on the library of the same drive.
  const storage = { games: [], asking: false, asked: 0, changes: 0 };
  const withGames = (folders) => folders.map((f) => {
    const rows = storage.games.filter((g) => g.folder === f.nFolderIndex).flatMap((g) => {
      const app = appStore.GetAppOverviewByAppID(g.appid);
      return app ? [{ nAppID: g.appid, strAppName: app.display_name, strSortAs: app.sort_as || app.display_name.toLowerCase(), rtLastPlayed: app.rt_last_time_played || 0,
        nUsedSize: g.size, nAppSize: g.size, nDLCSize: 0, nWorkshopSize: 0, nStagedSize: 0, nShaderSize: 0 }] : [];
    });
    if (!rows.length) return f;
    const size = rows.reduce((n, r) => n + r.nUsedSize, 0);
    return { ...f, nUsedSize: f.nUsedSize + size, nAppSize: f.nAppSize + size, vecApps: [...f.vecApps, ...rows] };
  });
  const syncStorage = safe(async (folders) => {
    if (storage.asking || Date.now() - storage.asked < 10000) return;
    storage.asking = true;
    const changes = storage.changes;
    try {
      const games = await call("gameStorage", { shortcuts: await listShortcuts(), folders: folders.map((f) => ({ index: f.nFolderIndex, path: f.strFolderPath })) }, 120000);
      if (changes === storage.changes) storage.asked = Date.now();  // otherwise this is already old: ask again
      if (disposed || (same(games, storage.games) && changes === storage.changes)) return;
      storage.games = games;
      installFolderStore.OnInstallFolderChanges(0);  // Steam asks again, and gets these
    } finally { storage.asking = false; }
  });
  const storageChanged = () => { storage.changes++; storage.asked = 0; window.installFolderStore?.OnInstallFolderChanges(0); };

  const fileName = (path) => path.split(/[\\/]/).filter(Boolean).pop() ?? path;
  const isOurs = (appid) => steamUI.isShortcut(appid) && !library.games.has(appid);
  // Takes the place of Steam's own uninstall question, whose answer only works for Steam's games.
  const RemoveDialog = ({ appids, then, closeModal }) => {
    const { React, h, Confirm, Focusable } = steamControls();
    const [found, setFound] = React.useState(null), [problem, setProblem] = React.useState("");
    React.useEffect(() => {
      let here = true;
      (async () => {
        const shortcuts = await listShortcuts(), all = [];
        for (const appid of appids) all.push({ appid, ...await call("gameFiles", { appid, shortcuts }, 120000) });
        if (here) setFound(all);
      })().catch((e) => { log("error", `gameFiles: ${e?.message ?? e}`); if (here) { setFound([]); setProblem(notAnswering); } });
      return () => { here = false; };
    }, []);
    const name = (appid) => appStore.GetAppOverviewByAppID(appid)?.display_name ?? "this game", one = appids.length === 1;
    const running = appids.find(isRunning), gameMode = React.useMemo(inGameMode, []);
    if (running) return h(Confirm, { bAlertDialog: true, strTitle: `${name(running)} is running`, strDescription: "Close the game, then try again.", strOKButtonText: "OK", onOK: then, closeModal });
    const deletable = (found ?? []).filter((g) => !g.kept && g.files.length), files = deletable.flatMap((g) => g.files), size = files.reduce((n, f) => n + f.size, 0);
    return h(Confirm, {
      className: "sra-couch-wide", strTitle: one ? `Remove ${name(appids[0])}?` : `Remove ${appids.length} games?`,
      strOKButtonText: "Remove from Steam", onOK: () => { removeGames(appids, null).then(then); },
      strMiddleButtonText: "Delete the files too", bMiddleDisabled: !files.length, onMiddleButton: async () => {
        const forever = gameMode ? await trashOrGone(size) : false;
        if (forever !== null) await removeGames(appids, deletable, forever);
        then?.();
      },
      onCancel: then, closeModal,
    }, h("div", { className: "sra-couch-text" },
      h("div", null, `Removing ${one ? "it" : "them"} from Steam keeps the files. You can add ${one ? "it" : "them"} again with Add Games.`),
      !found && h("div", null, "Looking up the files…"),
      problem && h("div", null, problem),
      files.length > 0 && h("div", null, `The files take up ${bytesText(size)}. ${gameMode ? "If you delete them, you choose next whether they go to the Trash." : `Deleting them moves them to the ${found.find((g) => g.trash)?.trash}, and the space is free once you empty it.`} Your saves and achievements stay.`),
      // A long list scrolls as the controller goes through it.
      files.length > 0 && h("div", { className: "sra-couch-files" }, ...files.map((f) => h(Focusable, { key: f.path, focusable: files.length > 6 }, h("span", null, f.path, f.isFolder ? " (the whole folder)" : ""), h("span", null, bytesText(f.size))))),
      ...(problem ? [] : found ?? []).filter((g) => g.kept || !g.files.length).map((g) => h("div", { key: g.appid }, one ? "" : `${name(g.appid)}: `, g.kept ?? "The game's files weren't found."))));
  };
  const tell = (title, text) => { const { h, Confirm, showModal } = steamControls(); showModal(h(Confirm, { bAlertDialog: true, strTitle: title, strDescription: text, strOKButtonText: "OK" }), bpmWindow()); };
  // Resolves true for OK.
  const question = (title, text, ok) => new Promise((done) => {
    const { h, Confirm, showModal } = steamControls();
    showModal(h(Confirm, { strTitle: title, strDescription: text, strOKButtonText: ok, onOK: () => done(true), onCancel: () => done(false), closeModal: () => done(false) }), bpmWindow());
  });
  // Resolves true for deleting for good, false for the Trash, null when cancelled.
  const trashOrGone = (size) => new Promise((done) => {
    const { h, Confirm, showModal } = steamControls();
    showModal(h(Confirm, { strTitle: "Free the space now?", strDescription: `The Trash can only be emptied in Desktop Mode, so the ${bytesText(size)} stays in use until you do that. Deleting for good frees it now and can't be undone.`,
      strOKButtonText: "Move to the Trash", onOK: () => done(false), strMiddleButtonText: "Delete for good", onMiddleButton: () => done(true), onCancel: () => done(null), closeModal: () => done(null) }), bpmWindow());
  });
  // The files first: once the shortcut is gone, nothing says which they were.
  const removeGames = safe(async (appids, files, forever = false) => {
    const errors = [];
    for (const appid of appids) {
      const name = appStore.GetAppOverviewByAppID(appid)?.display_name ?? "", g = files?.find((f) => f.appid === appid);
      if (g) {
        const ask = async (forever) => call("deleteGameFiles", { appid, paths: g.files.map((f) => f.path), forever, shortcuts: await listShortcuts() }, 600000).catch(() => ({ error: notAnswering }));
        let r = await ask(forever);
        if (r.noTrash && await question(`${r.error.replace(/\.$/, "")}`, "This drive may not have one. Delete the game's files for good instead? This can't be undone.", "Delete for good")) {
          // What did reach the Trash is no longer part of the game. Nothing may have joined it.
          const agreed = new Set(g.files.map((f) => f.path)), left = await call("gameFiles", { appid, shortcuts: await listShortcuts() }, 120000).catch(() => null);
          if (!left || left.kept || !left.files.every((f) => agreed.has(f.path))) { errors.push(`${name}: ${left?.kept ?? "The game's files have changed. Check them and try again."}`); continue; }
          g.files = left.files;
          r = await ask(true);
        }
        if (r.error) { errors.push(`${name}: ${r.error}`); continue; }
      } else if (files) continue;  // its files can't be deleted from here: it stays, and the dialog said why
      if (!await removeFromSteam(appid, ps3Games.has(appid), recompGames.has(appid))) errors.push(`${name}: Steam couldn't remove it.`);
    }
    storageChanged();
    if (errors.length) tell("Not everything was removed", errors.join(" "));
  });

  // A shared bit of state for a page: `change` redraws whoever uses it.
  const shared = (state) => Object.assign(state, { watchers: new Set(), change: (more) => { Object.assign(state, more); state.watchers.forEach((draw) => draw()); } });
  const useShared = (state) => {
    const { React } = steamControls(), [, draw] = React.useReducer((n) => n + 1, 0);
    React.useEffect(() => { state.watchers.add(draw); return () => state.watchers.delete(draw); }, []);
    return state;
  };
  const go = (path) => SteamUIStore.Navigate(path);
  const option = (data, label) => ({ data, label });

  // Picks a file or folder with the controller. Resolves the path, or null when cancelled.
  const pickPath = (title, folder) => new Promise((done) => {
    const { h, showModal } = steamControls();
    showModal(h(FileBrowser, { title, folder, done, closeModal: () => done(null) }), bpmWindow());
  });
  const FileBrowser = ({ title, folder, done, closeModal }) => {
    const { React, h, Frame, Field, Section } = steamControls();
    const [path, setPath] = React.useState(null), [r, setR] = React.useState(null), [limit, setLimit] = React.useState(200);
    React.useEffect(() => {
      let here = true;
      call("browse", { path: path ?? undefined }, 30000).catch(() => ({ path, entries: [], error: notAnswering })).then((next) => { if (here) { setLimit(200); setR(next); } });
      return () => { here = false; };
    }, [path]);
    const pick = (value) => { done(value); closeModal(); };
    const row = (key, label, onActivate, more) => h(Field, { key, label, focusable: true, highlightOnFocus: true, bottomSeparator: "none", padding: "compact", onActivate, onClick: onActivate, ...more });
    const entries = (r?.entries ?? []).filter((e) => !folder || e.isFolder);
    return h(Frame, { title, onCancel: closeModal, closeModal, className: "sra-couch-wide" },
      h("div", { className: "sra-couch-path" }, r?.path ?? "Choose where to look"),
      h("div", { className: "sra-couch-scroll", key: r?.path ?? "" }, !r ? h("div", null, "Loading…") : h(Section, null,
        folder && r.path && row("here", "Use this folder", () => pick(r.path), { autoFocus: true }),
        r.path && row("up", "Up one folder", () => setPath(r.parent ?? null), { icon: couchIcon("up"), autoFocus: !folder }),
        r.error && h("div", { className: "sra-couch-text" }, r.error),
        ...entries.slice(0, limit).map((e, i) => row(e.path, e.name, () => e.isFolder ? setPath(e.path) : pick(e.path), { icon: couchIcon(e.isFolder ? "folder" : "file"), autoFocus: !r.path && !i })),
        entries.length > limit && row("more", `Show ${entries.length - limit} more`, () => setLimit(Infinity)),
        !entries.length && !r.error && h("div", { className: "sra-couch-text" }, folder ? "No folders in here." : "This folder is empty."))));
  };
  const couchIcon = (id) => {
    const { h } = steamControls();
    return h("svg", { viewBox: "0 0 24 24", fill: "none", stroke: "currentColor", strokeWidth: 2, strokeLinejoin: "round", strokeLinecap: "round" }, h("path", { d: {
      folder: "M3 5h7l2 3h9v12H3z", file: "M6 3h8l4 4v14H6zM14 3v5h4", up: "M19 12H5m7-7-7 7 7 7", plus: "M5 12h14M12 5v14",
      cup: "M8 4h8v6a4 4 0 0 1-8 0zM8 5H4q0 5 4 6M16 5h4q0 5-4 6M12 14v4M8 20h8",
    }[id] }));
  };

  // ---- the settings page
  const SettingsPage = () => {
    const { React, h, Toggle, Dropdown, Text, Button, Field, Section } = steamControls();
    const [s, setS] = React.useState(null), [, draw] = React.useReducer((n) => n + 1, 0);
    const [errors, setErrors] = React.useState({}), [login, setLogin] = React.useState({ username: "", apiKey: "" }), [busy, setBusy] = React.useState("");
    const fail = (where, text) => setErrors((all) => ({ ...all, [where]: text }));
    const load = async () => {
      try { const next = await call("settings", { shortcuts: await listShortcuts() }, 60000); setS(next); fail("page", ""); } catch (_) { fail("page", notAnswering); }
    };
    React.useEffect(() => { load(); }, []);
    // `run` names what's busy, so a second press does nothing until the first is done.
    const run = async (where, what) => {
      if (busy) return;
      setBusy(where);
      fail(where, "");
      try { const r = await what(); if (r?.error) fail(where, r.error); else await load(); } catch (e) { log("error", `${where}: ${e?.message ?? e}`); fail(where, notAnswering); } finally { setBusy(""); }
    };
    const error = (where) => errors[where] && h("div", { className: "sra-couch-error", role: "alert" }, errors[where]);
    const toggle = (label, description, checked, set, more) => h(Toggle, { key: label, label, description, checked, controlled: true, onChange: (on) => { set(on); draw(); }, ...more });
    if (errors.page) return h("div", { className: "DialogBody" }, error("page"), h(Button, { label: "Connection", onClick: load }, "Try again"));
    if (!s) return h("div", { className: "DialogBody" }, h("div", { className: "sra-couch-text" }, "Loading…"));
    const ps = s.ps3, recompChanged = () => ps3Changed("recomp").catch((e) => log("error", `recomp: ${e?.message ?? e}`));
    const ps3Redraw = () => ps3Changed().catch((e) => log("error", `ps3: ${e?.message ?? e}`));
    const appSwitch = (label, method, key, description) => toggle(label, description, s[key], (on) => run("app", async () => await call(method, { on }) === on ? null : { error: "This setting couldn't be changed." }));
    const games = [...communityGames.values()].filter((g) => communityInstalled(g.appid));
    const account = h(Section, { key: "account", label: "Account" }, ...(s.username ? [
        h(Button, { key: "out", label: `Signed in as ${s.username}`, disabled: !!busy, onClick: () => run("account", async () => { await call("signOut"); signedInChanged(); }) }, "Sign out"),
      ] : [
        h(Text, { key: "user", label: "Username", value: login.username, onChange: (e) => { const username = e.target.value; setLogin((l) => ({ ...l, username })); } }),
        h(Text, { key: "key", label: "Web API key", description: "From your RetroAchievements settings page.", type: "password", value: login.apiKey, onChange: (e) => { const apiKey = e.target.value; setLogin((l) => ({ ...l, apiKey })); } }),
        h(Button, { key: "in", label: "Sign in to RetroAchievements", disabled: !!busy || !login.username.trim() || !login.apiKey.trim(), onClick: () => run("account", async () => {
          const r = await call("signIn", login, 60000);
          if (!r.error) { setLogin({ username: "", apiKey: "" }); signedInChanged(); }
          return r;
        }) }, busy === "account" ? "Signing in…" : "Sign in"),
        h(Button, { key: "find", label: "Where's my key?", onClick: () => steamBrowser("https://retroachievements.org/settings?tab=applications") }, "Open website"),
      ]), error("account"));
    return h("div", { className: "DialogBody" },
      s.updateVersion && h(Section, null, h(Button, { label: `Version ${s.updateVersion} is available`, description: busy === "update" ? "Downloading. The app restarts by itself." : undefined, disabled: !!busy,
        onClick: () => run("update", () => call("installUpdate", {}, 180000)) }, "Update now"), error("update")),
      !s.username && account,
      h(Section, { label: "Games" },
        h(Button, { label: "Add Games", description: "Find your ROMs, or pick any game or program, and add them to Steam.", icon: couchIcon("plus"), onClick: () => go(ADD_PAGE) }, "Open"),
        toggle("Download artwork for games", "Covers, heroes, logos and icons from SteamGridDB for games you add.", artwork.on, setArtwork)),
      s.username && account,
      h(Section, { label: "Emulators" }, ...s.emulators.map((e) => h(Button, { key: e.id, label: e.name, description: e.path ?? "Not found", disabled: !!busy, onClick: async () => {
        if (e.chosen && await question(e.name, `Now using ${e.path}. Let the app find it again by itself?`, "Find automatically")) return run("emulators", async () => { await call("forgetEmulator", { emulator: e.id }); if (e.id === "rpcs3") ps3Redraw(); });
        const path = await pickPath(`Where is ${e.name}?`);
        if (path) run("emulators", async () => { const r = await call("locateEmulator", { emulator: e.id, path }); if (!r.error && e.id === "rpcs3") ps3Redraw(); return r; });
      } }, e.installed ? "Change" : "Locate")), error("emulators")),
      h(Section, { label: "On game pages" },
        toggle("Leaderboards", "With a pop-up for each new best.", showBoards, setLeaderboards),
        ...ACTIVITY_PARTS.map(([part, label, description]) => toggle(label, description, activity[part], (on) => setActivity(part, on)))),
      h(Section, { label: "On the home page" }, toggle(FRIENDS_PART[1], FRIENDS_PART[2], activity.friends, (on) => setActivity("friends", on))),
      games.length > 0 && h(Section, { label: "Community achievements" }, ...games.map((g) => toggle(g.title, communityErrors.get(g.appid) ?? (changing.has(g.appid) ? "One moment…" : `${g.count} achievements, made by the community`), activeCommunity.has(g.appid),
        () => toggleCommunity(g.appid).then(draw)))),
      ps && h(Section, { label: "PlayStation 3" },
        folderRow("RPCS3 data folder", ps, "ps3", (directory) => call("configurePS3", { directory }), ps3Redraw),
        h(Dropdown, { label: "Trophy profile", rgOptions: [option("", "Follow RPCS3" + (ps.active ? ` · ${ps.active}` : "")), ...ps.profiles.map((u) => option(u.id, [u.name, u.id].filter(Boolean).join(" · ")))], selectedOption: ps.profile ?? "",
          onChange: (o) => run("ps3", async () => { const r = await call("configurePS3", { profile: o.data }); if (!r.error) ps3Redraw(); return r; }) }),
        toggle("Show trophies as Steam achievements", "PS3 games look like your Steam games, without bronze, silver, gold and platinum.", steamStyle, (on) => { steamStyle = on; saveSetting(STEAM_STYLE_KEY, on ? "1" : null); ps3Redraw(); }),
        toggle("Use the PS3's own trophy icons", ps.firmware ? "From the PS3 firmware you installed in RPCS3." : "Install the PS3 firmware in RPCS3 to use its icons.", ps.consoleIcons && ps.firmware,
          (on) => run("ps3", async () => { const r = await call("configurePS3", { consoleIcons: on }); if (!r.error) await loadTrophyIcons(); return r; }), { disabled: !ps.firmware }),
        error("ps3")),
      s.recomp && h(Section, { label: "RecompLauncher" },
        folderRow("RecompLauncher data folder", s.recomp, "recomp", (directory) => call("configureRecomp", { directory }), recompChanged),
        toggle("Show unlocks as Steam pop-ups", "RecompLauncher shows its own as well.", recompPopups, (on) => { recompPopups = on; saveSetting(RECOMP_POPUPS_KEY, on ? "1" : "0"); }),
        toggle("Use the recomps’ own names", "For example Super Odyssey PC Recomp instead of Super Mario Odyssey.", recompOwnNames, (on) => {
          recompOwnNames = on;
          saveSetting(RECOMP_NAMES_KEY, on ? "1" : null);
          recompRenaming = renameRecompGames(on).catch((e) => log("error", `recomp names: ${e?.message ?? e}`));
        }),
        toggle("Show PS3 games’ achievements as trophies", "With bronze, silver, gold and platinum, like RPCS3 games.", recompTrophies, (on) => { recompTrophies = on; saveSetting(RECOMP_TROPHIES_KEY, on ? "1" : null); recompChanged(); }),
        error("recomp")),
      h(Section, { label: "App" },
        appSwitch("Open at login", "setOpenAtLogin", "openAtLogin"),
        appSwitch("Keep Steam's debug port on after quitting", "setKeepDebugPort", "keepDebugPort", "The app needs it to reach Steam. Off removes it when the app quits."),
        error("app"),
        h(Field, { focusable: true, highlightOnFocus: true, label: "Log, diagnostics and uninstall", description: "These are in the app's settings in Steam's desktop library." })));
    function folderRow(label, current, where, save, changed) {
      const set = (directory) => run(where, async () => { const r = await save(directory); if (!r.error) changed(); return r; });
      return h(Button, { label, description: current.path ?? "Not found", disabled: !!busy, onClick: async () => {
        if (current.custom && await question(label, `Now using ${current.path}. Let the app find it again by itself?`, "Find automatically")) return set("");
        const path = await pickPath(label, true);
        if (path) set(path);
      } }, "Change");
    }
  };

  // ---- Add Games
  // Kept apart from the page: leaving it doesn't stop games being added, or forget what was chosen.
  const couch = shared({ items: null, manual: [], added: [], included: new Set(), consoles: [], folders: [], consoleOverrides: {}, emulatorOverrides: {}, busy: false, error: "", job: null, result: null, form: null });
  let couchScan = 0;
  const scanForCouch = safe(async () => {
    const mine = ++couchScan;
    couch.change({ busy: true, error: "" });
    try {
      await editsLoaded;
      if (!couch.consoles.length) couch.consoles = await call("consoles", {}, 10000);
      await recompRenaming;
      const shortcuts = await listShortcuts();
      // Only until Steam lists them itself: one that's removed later can be added again.
      couch.added = couch.added.filter((a) => !shortcuts.some((s) => s.appid === a.appid && s.exe));
      const r = await call("scanGames", { shortcuts: [...shortcuts, ...couch.added], consoleOverrides: couch.consoleOverrides, emulatorOverrides: couch.emulatorOverrides }, 180000);
      if (mine !== couchScan) return;
      const old = new Map((couch.items ?? []).map((it) => [it.id, it]));
      couch.manual = couch.manual.filter((it) => !it.appid);
      const byHand = new Set(couch.manual.map((it) => it.file)), found = r.items.filter((it) => !it.appid && it.status !== "alreadyInSteam" && !byHand.has(it.id));
      for (const it of found) {
        it.edit = artwork.edits.get(it.id) ?? {};
        if (it.gameName && it.recompName) it.title = recompOwnNames ? it.recompName : it.gameName;
      }
      couch.items = [...couch.manual, ...found];
      couch.inSteam = r.items.length - found.length;
      // New ones start checked, like in the desktop window.
      couch.included = new Set(couch.items.filter((it) => it.status === "ready" && (couch.included.has(it.id) || old.get(it.id)?.status !== "ready")).map((it) => it.id));
      couch.folders = r.folders;
    } catch (e) {
      if (mine === couchScan) couch.error = "The scan didn't finish. Check that the app is running.";
      throw e;
    } finally { if (mine === couchScan) couch.change({ busy: false }); }
  });
  const addFromCouch = safe(async () => {
    const items = couch.items.filter((it) => couch.included.has(it.id)), errors = [];
    if (couch.job || !items.length) return;
    let done = 0;
    for (const [i, it] of items.entries()) {
      couch.change({ job: { at: i + 1, of: items.length, name: gameName(it) }, result: null });
      try {
        await ps3Covers(it);
        const r = await addToSteam(it, couch.added);
        if (r.error) errors.push(r.error);
      } catch (e) { errors.push(it.appid ? artError(e) : `${gameName(it)}: ${e?.message ?? e}`); }
      if (it.appid) { done++; couch.included.delete(it.id); }
    }
    couch.change({ job: null, result: { text: `${done} ${done === 1 ? "game" : "games"} added to Steam.`, errors: [...new Set(errors)] } });
    if (done) storageChanged();
    await scanForCouch();
  });

  const GameRow = ({ it, edit }) => {
    const { React, h, Toggle, Dropdown, Button, Focusable } = steamControls(), [, draw] = React.useReducer((n) => n + 1, 0);
    React.useEffect(() => {
      let here = true;
      const shown = () => here && draw();
      if (it.iconPath) ps3Icon(it, shown);
      else if (artwork.on && !it.match && !it.failed) artMatch(it.edit.name || it.artTitle || it.title, it.edit.game?.id, false, isPS3Game(it)).then((m) => { it.match = m; shown(); }, () => { it.failed = true; });
      return () => { here = false; };
    }, [it]);
    const src = artwork.on ? gameImage(it, "grid") : it.localIcon;
    const emulator = it.emulatorChoices?.find((c) => c.id === it.emulator)?.name ?? it.emulatorChoices?.[0]?.name;
    const named = (text) => ({ verticalAlignment: "center", label: h("div", { className: "sra-couch-label" }, (artwork.on || it.localIcon) && h("div", { className: "sra-couch-cover" }, src && h("img", { src, alt: "" })),
      h("div", null, gameName(it), h("div", { className: "sra-couch-sub" }, text))) });
    const row = it.status === "ready" ? h(Toggle, { ...named([it.consoleName, emulator, it.manual && !it.tracked && "no achievements"].filter(Boolean).join(" · ")), checked: couch.included.has(it.id), controlled: true,
        onChange: (on) => { on ? couch.included.add(it.id) : couch.included.delete(it.id); couch.change(); } })
      : it.status === "chooseConsole" && !isRecompGame(it) ? h(Dropdown, { ...named(`Choose the console for every game in “${fileName(it.folder)}”.`), strDefaultLabel: "Choose console…", rgOptions: couch.consoles.map((c) => option(c.id, c.name)), selectedOption: null,
        onChange: (o) => { couch.consoleOverrides[it.folder] = o.data; scanForCouch(); } })
      : h(Button, { ...named(it.statusText), onClick: () => go(SETTINGS_PAGE) }, "Settings");
    return h(Focusable, { className: "sra-couch-game", onButtonDown: (e) => { if (e.detail?.button === BTN.SECONDARY && it.status === "ready") { e.stopPropagation(); edit(it); } },
      actionDescriptionMap: it.status === "ready" ? { [BTN.SECONDARY]: "Edit game" } : undefined }, row);
  };
  const EditGame = ({ it, closeModal }) => {
    const { React, h, Confirm, Text, Dropdown, Button } = steamControls();
    const [name, setName] = React.useState(gameName(it)), [emulator, setEmulator] = React.useState(it.emulator);
    const choices = it.emulatorChoices ?? [];
    return h(Confirm, { strTitle: gameName(it), strOKButtonText: "Save", closeModal, onOK: () => {
      const typed = name.trim();
      if (typed && typed !== gameName(it)) {
        it.edit.name = typed;
        if (!it.manual) artwork.edits.set(it.id, it.edit);
        it.match = null; it.failed = false;
      }
      if (emulator !== it.emulator) { couch.emulatorOverrides[it.consoleId] = emulator; scanForCouch(); }
      couch.change();
    } },
      h(Text, { label: "Name in Steam", layout: "below", value: name, onChange: (e) => setName(e.target.value) }),
      !it.manual && !isRecompGame(it) && choices.length > 1 && h(Dropdown, { label: `Emulator for all ${it.consoleName} games`, rgOptions: choices.map((c) => option(c.id, c.name)), selectedOption: emulator, onChange: (o) => setEmulator(o.data) }),
      it.manual && h(Button, { label: "How it starts", onClick: () => { closeModal(); couch.change({ form: { old: it } }); } }, "Change"),
      it.manual && h(Button, { label: "Take it off the list", onClick: () => { closeModal(); couch.manual = couch.manual.filter((m) => m !== it); couch.included.delete(it.id); couch.change({ items: couch.items.filter((m) => m !== it) }); scanForCouch(); } }, "Remove"));
  };
  const AddGamesPage = () => {
    const { React, h, Section, Button, Toggle, Focusable, Primary, Secondary, showModal } = steamControls();
    const page = useShared(couch), root = React.useRef(null), [limit, setLimit] = React.useState(40);
    React.useEffect(() => { ensureStyle(root.current.ownerDocument); if (!page.job) scanForCouch(); }, []);
    const items = page.items ?? [], ready = items.filter((it) => it.status === "ready"), rest = items.filter((it) => it.status !== "ready"), n = page.included.size;
    const empty = !!page.items && !items.length && !page.folders.length;
    const edit = (it) => showModal(h(EditGame, { it }), bpmWindow());
    const addFolder = async () => {
      const path = await pickPath("Add a ROM folder", true);
      if (!path) return;
      const r = await call("addRomFolder", { path }).catch(() => ({ error: notAnswering }));
      r.error ? tell("This folder can't be added", r.error) : scanForCouch();
    };
    const dropFolder = async (f) => {
      if (!await question("Stop looking in this folder?", f.path, "Remove")) return;
      try { await call("removeRomFolder", { path: f.path }); scanForCouch(); } catch (_) { tell("This folder couldn't be removed", notAnswering); }
    };
    return h("div", { ref: root, className: "sra-couch-page DialogBody" }, page.form ? h(AddGameForm, { key: "form", old: page.form.old }) : h(React.Fragment, { key: "list" },
      h("h1", null, "Add Games"),
      h("div", { className: "sra-couch-text", role: "status" }, page.job ? `Adding ${page.job.at} of ${page.job.of}: ${page.job.name}` : page.error || (page.busy || !page.items ? "Looking for games…"
        : page.result?.text ?? (items.length ? [`${n} selected`, rest.length && `${rest.length} ${rest.length === 1 ? "needs" : "need"} attention`].filter(Boolean).join(" · ") : page.folders.length ? "Every game in your folders is in Steam." : "Add the folder your ROMs are in, or add one game by hand."))),
      !page.job && page.result?.errors.length > 0 && h("div", { className: "sra-couch-error", role: "alert" }, ...page.result.errors.map((e) => h("div", { key: e }, e))),
      h(Focusable, { "flow-children": "row", className: "sra-couch-actions" }, ...(empty ? [
        h(Primary, { key: "main", autoFocus: true, onClick: addFolder }, "Add ROM folder…"),
        h(Secondary, { key: "one", onClick: () => couch.change({ form: {} }) }, "Add one game…"),
      ] : [
        h(Primary, { key: "main", autoFocus: true, disabled: !n || !!page.job || page.busy, onClick: () => addFromCouch() }, n ? `Add ${n} ${n === 1 ? "game" : "games"} to Steam` : "Add games to Steam"),
        h(Secondary, { key: "one", disabled: !!page.job, onClick: () => couch.change({ form: {} }) }, "Add one game…"),
        h(Secondary, { key: "all", disabled: !ready.length || !!page.job, onClick: () => { couch.change({ included: n === ready.length ? new Set() : new Set(ready.map((it) => it.id)) }); } }, n && n === ready.length ? "Select none" : "Select all"),
        h(Secondary, { key: "scan", disabled: page.busy || !!page.job, onClick: () => scanForCouch() }, "Scan again"),
      ])),
      ready.length > 0 && h(Section, { key: "ready", label: `Ready to add (${ready.length})` }, ...ready.slice(0, limit).map((it) => h(GameRow, { key: it.id, it, edit })),
        ready.length > limit && h(Button, { key: "more", label: `${ready.length - limit} more`, onClick: () => setLimit(limit + 200) }, "Show")),
      rest.length > 0 && h(Section, { key: "rest", label: `Needs attention (${rest.length})` }, ...rest.slice(0, limit).map((it) => h(GameRow, { key: it.id, it, edit })),
        rest.length > limit && h(Button, { key: "more", label: `${rest.length - limit} more`, onClick: () => setLimit(limit + 200) }, "Show")),
      !empty && h(Section, { key: "folders", label: "Folders" }, ...page.folders.map((f) => h(Button, { key: f.path, label: fileName(f.path), description: f.missing ? `${f.path} · not found` : f.path, icon: couchIcon("folder"), onClick: () => dropFolder(f) }, "Remove")),
        h(Button, { key: "add", label: "Look in another folder", icon: couchIcon("plus"), onClick: addFolder }, "Add folder")),
      h(Section, { label: "Library" }, h(Toggle, { label: "Show all RetroAchievements games", description: "The games you've played on RetroAchievements but don't have in Steam get an Install button.", checked: library.on, controlled: true,
        onChange: (on) => { setLibrary(on); couch.change(); } }))));
  };
  // "Add game…" from the desktop window: one file, started however the user likes.
  const AddGameForm = ({ old }) => {
    const { React, h, Section, Button, Text, Dropdown, Toggle, Focusable, Primary, Secondary } = steamControls();
    const [draft, setDraft] = React.useState({ path: "", ...old?.draft, ...(old && { name: gameName(old) }) }), [info, setInfo] = React.useState(null);
    const [error, setError] = React.useState(""), [checking, setChecking] = React.useState(false), [tracked, setTracked] = React.useState(false), [command, setCommand] = React.useState(false);
    const typed = ["exe", "startDir", "launchOptions"].some((key) => draft[key] !== undefined);
    React.useEffect(() => {
      if (!draft.path) return;
      let here = true;
      setChecking(true);
      (async () => {
        const r = await call("manualGame", { path: draft.path, consoleId: draft.consoleId, opener: draft.opener, program: draft.program, core: draft.core, shortcuts: await listShortcuts() }, 180000)
          .catch((e) => { log("error", `manualGame: ${e?.message ?? e}`); return { error: notAnswering }; });
        if (!here) return;
        setInfo(r.error ? null : r); setError(r.error ?? r.problem ?? ""); setTracked(!!r.tracked); setChecking(false);
      })();
      return () => { here = false; };
    }, [draft.path, draft.consoleId, draft.opener, draft.program, draft.core]);
    const shortcut = Object.fromEntries(["exe", "startDir", "launchOptions"].map((key) => [key, draft[key] ?? info?.shortcut?.[key] ?? ""])), name = draft.name ?? info?.title ?? "";
    React.useEffect(() => {
      if (!typed || !info) return;
      let here = true;
      const timer = setTimeout(() => call("checkLaunch", { exe: shortcut.exe, launchOptions: shortcut.launchOptions }, 60000).then((r) => { if (here) setTracked(r.tracked); }, () => {}), 500);
      return () => { here = false; clearTimeout(timer); };
    }, [draft.exe, draft.launchOptions, info]);
    // Another choice means another command: what was typed for the last one doesn't fit it.
    const choose = (changes) => setDraft((d) => { const next = { ...d, ...changes }; for (const key of ["exe", "startDir", "launchOptions"]) delete next[key]; return next; });
    const close = () => couch.change({ form: null });
    const pickFile = async () => { const path = await pickPath("Choose a game or program"); if (path) { setInfo(null); setDraft({ path }); } };
    const pickProgram = async () => { const program = await pickPath("Choose the program that opens it"); if (program) choose({ opener: "program", program, core: undefined }); };
    const text = (key, label) => h(Text, { key, label, layout: "below", value: shortcut[key], onChange: (e) => { const value = e.target.value; setDraft((d) => ({ ...d, [key]: value })); } });
    const save = () => {
      const it = manualItem(old, info, name.trim(), { ...tidyLaunch(shortcut), bundle: info.shortcut?.bundle ?? info.bundle }, tracked, draft);
      if (!old) { couch.manual.unshift(it); couch.included.add(it.id); }
      couch.change({ form: null, result: null, items: [...couch.manual, ...(couch.items ?? []).filter((m) => !couch.manual.includes(m) && m.id !== it.file)] });
      scanForCouch();
    };
    const openers = info && [...(info.isProgram ? [option("itself", "Nothing, it runs by itself")] : []), ...info.openers.map((c) => option(c.id, c.name)),
      ...(info.opener === "program" && info.programName ? [option("program", info.programName)] : []), option("other", "Another program…"), ...(info.isProgram ? [] : [option("itself", "Nothing, it runs by itself")])];
    const consoles = couch.consoles.map((c) => option(c.id, c.name));
    if (info?.consoleId && !consoles.some((c) => c.data === info.consoleId)) consoles.push(option(info.consoleId, info.consoleName));
    return h(Focusable, { onCancelButton: close },
      h("h1", null, old ? "Change how it starts" : "Add one game"),
      h(Section, null,
        h(Button, { key: "file", label: draft.path ? fileName(draft.path) : "Game file or program", description: draft.path || "A ROM, a disc image, a program or an app", icon: couchIcon("file"), autoFocus: true, onClick: pickFile }, "Choose…"),
        info && h(Text, { key: "name", label: "Name in Steam", layout: "below", value: name, onChange: (e) => { const value = e.target.value; setDraft((d) => ({ ...d, name: value })); } }),
        info && !info.isProgram && h(Dropdown, { key: "console", label: "Console", strDefaultLabel: "Choose console…", rgOptions: consoles, selectedOption: info.consoleId ?? null, onChange: (o) => choose({ consoleId: o.data, opener: undefined, core: undefined }) }),
        info && h(Dropdown, { key: "opener", label: "Open with", strDefaultLabel: "Choose…", rgOptions: openers, selectedOption: info.opener ?? null, controlled: true, onChange: (o) => o.data === "other" ? pickProgram() : choose({ opener: o.data, core: undefined }) }),
        info?.cores.length > 0 && h(Dropdown, { key: "core", label: "RetroArch core", strDefaultLabel: "Choose core…", rgOptions: info.cores.map((c) => option(c.id, c.name)), selectedOption: info.core ?? null, onChange: (o) => choose({ core: o.data }) }),
        info && h(Toggle, { key: "command", label: "Edit the launch command", checked: command || typed, controlled: true, disabled: typed, onChange: setCommand }),
        info && (command || typed) && [text("exe", "Target"), text("launchOptions", "Launch options"), text("startDir", "Start in")]),
      h("div", { className: "sra-couch-text", role: "status" }, [checking ? "Checking the file…" : error, !checking && info && shortcut.exe && (tracked ? "Achievements show if RetroAchievements knows this game." : "It will be a regular non-Steam game, without achievements."),
        !checking && info?.existing && !old && `It's already in Steam as ${info.existing}.`].filter(Boolean).join(" ")),
      h(Focusable, { "flow-children": "row", className: "sra-couch-actions" },
        h(Primary, { disabled: checking || !info || !shortcut.exe.trim() || !name.trim(), onClick: save }, old ? "Save" : "Add to list"), h(Secondary, { onClick: close }, "Cancel")));
  };

  // ---- getting in
  const SettingsRouter = ({ type, props }) => {
    const { React, h } = steamControls(), history = steamUI.surface()?.history;
    const [path, setPath] = React.useState(history?.location?.pathname ?? "");
    React.useEffect(() => { ensureStyle(steamUI.doc()); return history?.listen((l) => setPath((l.location ?? l).pathname)); }, [history]);
    return path.startsWith(ADD_PAGE) ? h(AddGamesPage) : h(type, props);
  };
  const withOurPage = (pages) => {
    const { h } = steamControls(), at = pages.findIndex((p) => p?.route === "/settings/library") + 1 || pages.length;
    return [...pages.slice(0, at), { visible: true, title: "RetroAchievements", icon: couchIcon("cup"), route: SETTINGS_PAGE, content: h(SettingsPage) }, ...pages.slice(at)];
  };
  // What a Steam component is drawn as instead, or null. Called for every element Steam makes: only the ones with these props get past the first look.
  const swapElement = (type, props) => {
    if (props.event?.sra) return "rollup" in props && !("bInAppDetails" in props) && innerOf(type) ? [FriendRow, { type, props }] : null;
    if (Array.isArray(props.pages)) return props.pages.some((p) => p?.route === "/settings/storage") && !props.pages.some((p) => p?.route === SETTINGS_PAGE) && steamUI.surface()?.bpm ? [SettingsRouter, { type, props: { ...props, pages: withOurPage(props.pages) } }] : null;
    const key = Array.isArray(props.rgApps) && "bConfirmPassword" in props ? "rgApps" : Array.isArray(props.apps) && "toFolder" in props ? "apps" : null;
    if (!key) return null;
    const ours = props[key].filter(isOurs), theirs = props[key].filter((id) => !ours.includes(id));
    if (!ours.length) return null;
    const { h, Confirm, showModal } = steamControls();
    if (key === "rgApps") return [RemoveDialog, { ...props, appids: ours, then: theirs.length ? () => showModal(h(type, { ...props, rgApps: theirs, closeModal: undefined }), bpmWindow()) : undefined }];
    return theirs.length ? [type, { ...props, apps: theirs }] : [Confirm, { bAlertDialog: true, strTitle: "Steam can't move these games", strDescription: "Move the files yourself, then add the games again with Add Games.", strOKButtonText: "OK", closeModal: props.closeModal }];
  };
  // The Friends tab on Big Picture's home draws Steam's feed of what the user and their friends did, a list of events for each day
  // (docs/steam-internals.md Q26). Ours are added to what the feed reads, never to the feed: Steam saves that, and asks its servers about it.
  const friends = { days: null, feed: null, asking: new Set(), loading: Promise.resolve(), timer: null };
  const dayOf = (t) => { const zone = new Date().getTimezoneOffset() * 60; return Math.floor((t - zone) / 86400) * 86400 + zone; };  // as Steam counts them
  const friendDays = () => {
    const days = new Map(), me = window.friendStore?.currentUserSteamID;
    if (!activity.friends || !me) return days;
    for (const [appid, rows] of unlocks) {
      const events = new Map();
      for (const r of [...rows.values()].sort((a, b) => b.rtUnlocked - a.rtUnlocked)) {
        const day = dayOf(r.rtUnlocked), event = events.get(day);
        if (event) { event.achievements.push(r); continue; }
        // Steam's row draws nothing for a game its store doesn't know, but takes an event without one: FriendRow puts the game back in.
        events.set(day, { sra: appid, appid: 0, gameid: "0", unUniqueID: `sra-${appid}-${day}`, rtEventTime: r.rtUnlocked, steamIDActor: me, eEventType: 2, bIsGameActivity: false,
          achievements: [r], commentThreads: [], BCanRender: () => true, BUserCanDelete: () => false, BSupportsCommentThreads: () => false, GetActiveCommentThread: () => null,
          GetCommentThreadType: () => 0, GetParentalFeature: () => 3, GetAppIds: () => [], GetFilteredAppIds: () => [], GetCacheEntries: () => [] });
      }
      for (const [day, event] of events) days.set(day, [...(days.get(day) ?? []), event]);
    }
    return days;
  };
  const syncFriends = () => {
    clearTimeout(friends.timer);
    friends.timer = setTimeout(safe(() => { if (!disposed) friends.days?.set(friendDays()); }), 200);
  };
  const addDays = (feed, theirs) => {
    const ours = friends.days.get(), days = new Map(theirs.map((d) => [dayOf(d.GetLatestEventTime()), d]));
    // Steam loads its feed bit by bit. Ours from before that wait, or the days in between would look empty.
    const from = feed.m_bNoMoreHistoryAvailable || !days.size ? 0 : Math.min(...days.keys());
    for (const [day, events] of ours) if (day >= from) {
      // Asked here, where MobX sees it: a game that's hidden or removed in Steam goes at once.
      const shown = events.filter((e) => appStore.GetAppOverviewByAppID(e.sra) && !collectionStore.BIsHidden?.(e.sra));
      if (!shown.length) continue;
      const all = [...(days.get(day)?.events ?? []), ...shown].sort((a, b) => b.rtEventTime - a.rtEventTime);
      days.set(day, { isValid: true, events: all, allEvents: all, BHasEvents: () => true, GetLatestEventTime: () => all[0].rtEventTime });
    }
    return [...days].sort(([a], [b]) => b - a).map(([, d]) => d);
  };
  const unhookFeed = () => { if (friends.feed?.computed) friends.feed.computed.derivation = friends.feed.derivation; friends.feed = null; };
  const hookFeed = (feed) => {
    if (friends.feed?.feed === feed) return;
    unhookFeed();
    const admin = Object.getOwnPropertySymbols(feed).find((s) => s.description === "mobx administration"), computed = feed[admin]?.values_?.get("appActivityByDay");
    friends.feed = { feed };
    if (!computed?.derivation) return log("error", "Steam's friends activity not found");
    const derivation = computed.derivation.sraOriginal ?? computed.derivation;
    // Runs inside a MobX computed: nothing may be written to Steam's stores in here.
    computed.derivation = function () {
      const days = derivation.call(this);
      try { return addDays(feed, days); } catch (e) { log("error", `friends activity: ${e?.message ?? e}`); return days; }
    };
    computed.derivation.sraOriginal = derivation;
    Object.assign(friends.feed, { computed, derivation });
    computed.trackAndCompute();  // it may have been built before this hook
    syncFriends();  // and drawn: a tab that's open only hears of a change in what it read
  };
  // Changes the elements a Steam component made. `edit` returns what takes an element's place, or undefined to look inside it.
  const editTree = (node, edit) => {
    if (Array.isArray(node)) return node.map((n) => editTree(n, edit));
    if (!node?.props) return node;
    const changed = edit(node);
    if (changed !== undefined) return changed;
    return node.props.children === undefined ? node : steamControls().React.cloneElement(node, { children: editTree(node.props.children, edit) });
  };
  const innerOf = (type) => typeof type === "function" ? type : typeof type?.type === "function" ? type.type : null;
  // Steam's own row for an event, run here so its parts can be given the game. The type never changes for a mounted row, so neither do its hooks.
  const FriendRow = ({ type, props }) => {
    const { React, h } = steamControls(), { event } = props, { sra: appid } = event, app = appStore.GetAppOverviewByAppID(appid), icon = app && appStore.GetIconURLForApp?.(app);
    React.useEffect(() => {
      if (friends.asking.has(appid) || steamAchievements.has(appid)) return;
      friends.asking.add(appid);  // a PS3 or Recomp game's pictures, and what the achievements page behind each tile shows. One game at a time.
      friends.loading = friends.loading.then(() => loadForOverlay(appid, "getPanel")).finally(() => friends.asking.delete(appid));
    }, [event]);
    return editTree(innerOf(type)(props), (node) => {
      if (node.props.maxshown && node.props.event === event) return h(FriendTiles, { type: node.type, props: { ...node.props, event: { ...event, appid } } });
      // As Steam writes a game's name there: its icon, then the name.
      if (node.props.appid === 0) return h("span", null, icon && h("img", { src: icon, alt: "", style: { width: 20, height: 20, marginRight: 5, borderRadius: 2, verticalAlign: "middle" } }), app?.display_name ?? "");
    });
  };
  const FriendTiles = ({ type, props }) => editTree(innerOf(type)(props), (node) => node.props.nRemaining === undefined ? undefined
    : steamControls().React.cloneElement(node, { onActivate: () => SteamUIStore.Navigate(`/library/app/${props.event.appid}/achievements/my/individual`) }));
  const hookFriends = () => {
    const observable = steamUI.observable();
    if (!steamControls() || !observable || !window.appActivityStore) return log("error", "Steam's friends activity not found");
    friends.days = observable.box(new Map(), { deep: false });
    hookLibrary(appActivityStore, "GetAppActivity", (real) => function (appid) {
      const feed = real.apply(this, arguments);
      try { if (appid === 0 && feed) hookFeed(feed); } catch (e) { log("error", `friends activity: ${e?.message ?? e}`); }
      return feed;
    }, pageHooks);
    const open = appActivityStore.m_mapAppActivity?.get(0);
    if (open) hookFeed(open);
    syncFriends();
  };
  const pageHooks = [];
  const hookPages = () => {
    const c = steamControls();
    if (!c) return;
    for (const name of ["jsx", "jsxs"]) hookLibrary(c.factory, name, (real) => function (type, props, key) {
      let swap = null;
      try { if (props && (props.pages || props.rgApps || props.apps || props.event)) swap = swapElement(type, props); } catch (e) { log("error", `page: ${e?.message ?? e}`); }
      return swap ? real.call(this, swap[0], swap[1], key) : real.apply(this, arguments);
    }, pageHooks);
    if (!window.installFolderStore) return log("error", "Steam's storage list not found");
    hookLibrary(SteamClient.InstallFolder, "GetInstallFolders", (real) => async function () {
      const folders = await real.apply(this, arguments);
      try { syncStorage(folders); return withGames(folders); } catch (e) { log("error", `storage: ${e?.message ?? e}`); return folders; }
    }, pageHooks);
  };

  // ---------------------------------------------------------------- navigation
  const load = safe(async (appid, method) => {
    const page = current;
    if (page?.appid !== appid) return;
    const request = page.loading = {};
    const shortcut = await steamUI.shortcut(appid);
    if (current !== page || page.loading !== request) return;
    // Steam's details didn't arrive in time: try the page again on the next tick rather than calling it "not an emulator".
    if (!shortcut.exe) { lastAppid = null; return; }
    current.shortcut = shortcut;
    // The first match of a disc image can take a while (hashing, game lists): say so after 20 s, but keep waiting for the reply.
    const slow = setTimeout(safe(() => {
      if (current !== page || page.loading !== request || page.payload) return;
      const cmd = `${shortcut.exe} ${shortcut.launchOptions}`;
      const ps3 = /rpcs3/i.test(cmd);
      const recomp = !ps3 && ((/recomplauncher/i.test(cmd) && /(?:^|\s)--play(?:\s|$)/.test(cmd)) || /[/\\]steam-launch[/\\]/i.test(shortcut.exe));
      render({ state: "error", provider: ps3 ? "rpcs3" : recomp ? "recomp" : undefined,
        message: ps3 || recomp ? "Still reading this game’s files…" : "Couldn't reach RetroAchievements.", achievements: [] });
    }), 20000);
    let payload;
    try {
      payload = await askPanel(method, shortcut, { artwork: false, first: !page.payload });
      if (page.loading !== request) return;
      // A PS3 game's trophies are read in no time, its pictures aren't: a page with nothing to show yet
      // gets the first few right away, the rest follow, and only when there's something new to show.
      if (isPS3(payload) && payload.game) {
        if (current !== page || same(page.payload, payload)) return;
        if (!page.payload) render(Object.assign(payload, { bare: true }));
        payload = await askPanel(method, shortcut);
      }
    } catch (e) {
      if (page.loading === request && current === page && !page.payload?.game) render({ state: "error",
        message: "Couldn't load achievements. Check that Steam RetroAchievements is running.", achievements: [] });
      log("error", e?.message ?? e);
      return;
    } finally {
      clearTimeout(slow);
    }
    if (page.loading !== request || disposed) return;
    // The app's saved copy, with a fresh one on its way (`update`): skip only if the page already shows the same copy.
    if (method === "getPanel" && payload.updatedText && page.payload?.game && page.payload.game.id === payload.game?.id && same(page.payload, payload)) return;
    // Drop replies for an account that signed out. One for a page we've left is kept for the next visit.
    if (current === page) { if (!same(page.payload, payload)) render(payload); }
    else if (pages.get(appid) === page && payload.state !== "error") {
      page.payload = payload;
      if (isPS3(payload)) feedSteam(appid, payload);  // it has the quick answer, without the pictures
    }
  });

  let lastDoc = null, lastAppid = null, wasInFront = true;
  // `moved`: Steam's history just changed, and the page on screen is still the one being left.
  const followPage = (surface, moved) => {
    const doc = surface.doc, appid = steamUI.appid(surface);
    // A shortcut's overview can load after its page opens (Steam just started, or the game was just added).
    if (appid !== lastAppid || doc !== lastDoc || (!current && appid && tracksAchievements(appid))) {
      const leaving = moved && lastAppid && doc === lastDoc ? steamUI.panelHost(doc, surface.bpm) : null;
      lastDoc?.querySelectorAll?.("[data-sra-panel]").forEach((n) => n.remove());
      lastDoc = doc;
      lastAppid = appid;
      removePanel();
      closeOverlay?.();
      current = null;
      if (!appid || !tracksAchievements(appid)) return;
      const seen = pages.get(appid), page = current = { appid, bpm: surface.bpm, shortcut: seen?.shortcut ?? null, payload: seen?.payload ?? null, leaving,
        lb: seen?.lb?.sets ? { seen: seen.lb.key ?? seen.lb.seen, sets: seen.lb.sets } : null,
        community: seen?.community ? { gameId: seen.community.gameId, data: seen.community.data } : null,
        ps3: seen?.ps3 ? Object.assign(seen.ps3, { asked: false }) : null,
        recomp: seen?.recomp ? Object.assign(seen.recomp, { asked: false }) : null };
      pages.set(appid, page);
      if (leaving) setTimeout(() => { page.leaving = null; }, 400);  // in case a Steam update hides whose it is
      if (page.payload) render(page.payload);
      load(appid, "getPanel");
    } else if (current?.payload && current.payload.state !== "hidden" && !/\/achievements\//.test(surface.route)) {
      // Steam re-rendered the page and dropped our node, Big Picture switched tabs, or the reply came before the page had drawn.
      // Not on Steam's achievements page, which takes the game page's place in Big Picture.
      const host = steamUI.panelHost(doc, current.bpm);
      if (host && !isLeaving(host) && (current.nodes?.some((n) => !n.isConnected)
        || (current.bpm ? current.tab !== bpmTab(doc) : !current.nodes?.length || (current.partial && pageDrawn(doc))))) render(current.payload);
    }
  };
  // Steam's history says when the page changes, up to half a second before the tick would see it. Steam draws the new page a moment
  // later: for a second, each frame looks whether it's there.
  let watched = null, unwatch = null, settling = 0;
  const settle = () => {
    const mine = ++settling, until = Date.now() + 1000;
    const look = safe(() => {
      if (mine !== settling) return;
      if (Date.now() < until) setTimeout(look, 16);
      const surface = steamUI.surface();
      if (surface) followPage(surface);
      syncSets();
    });
    setTimeout(look, 16);
  };
  const watchHistory = (history) => {
    if (history === watched) return;
    unwatch?.();
    watched = history;
    unwatch = history?.listen?.(safe(() => {
      const surface = steamUI.surface();
      if (surface?.history !== history) return;
      settle();
      followPage(surface, true);
      syncSets();
    }));
  };
  // Every 500 ms, each on its own: a Steam update that breaks one part must not take the others, or the buttons, with it.
  const parts = [hookOverviews, syncCommunity, () => {
    // The library waits for the playtimes: both identify every ROM, and the second time comes from the app's cache.
    if (!playtimesSynced && appStore.m_bIsInitialized) { playtimesSynced = true; playtimes.forEach(applyPlaytime); applyLibrary(); Promise.resolve(syncPlaytimes()).then(() => syncLibrary()); fitSavedLogos(); }
    if (playtimesSynced) watchShortcuts();
  }, () => {
    if (current) applyDetails(current.appid);  // Steam replaces a page's details when it hears about the app again
    steamAchievements.forEach((_, id) => applyDetails(id));
    progress.forEach((_, id) => applyProgress(id));  // Steam's own reply can land after ours
    seeded.forEach((_, id) => applySeed(id));
  }, () => syncAllGames(), () => {
    // A shortcut's in-game overlay: its game's achievements when the game starts, fresh ones each time the overlay opens.
    const overlayWindows = SteamUIStore.WindowStore?.OverlayWindows ?? [];
    if (overlayWindows.length) overlayDocs().forEach(ensureStyle);  // the trophy icons, in the overlay and the windows it opens
    for (const w of overlayWindows) {
      const appid = w.params?.appid, open = !!w.m_DesktopOverlay?.overlay_active, seen = overlays.has(w);
      if (open) markGlobalStats(w.m_DesktopOverlay.GetPopupForWindow?.("Achievements")?.document, appid);
      if (!appid || (seen && overlays.get(w) === open) || !tracksAchievements(appid)) continue;
      overlays.set(w, open);
      if (!seen || open) loadForOverlay(appid, seen ? "refreshPanel" : "getPanel");
    }
  }, () => {
    // Game Mode (and Big Picture): the running game's Achievements page is in the main window, driven by the controller.
    // Fresh achievements each time it opens, like the desktop overlay.
    const gamepad = SteamUIStore.WindowStore?.GamepadUIMainWindowInstance;
    const inGame = /^\/app\/(\d+)\/overlay\/achievements/.exec(gamepad?.m_history?.location?.pathname ?? ""), inGameApp = Number(inGame?.[1]);
    if (inGame?.[0] !== lastInGame) {
      lastInGame = inGame?.[0];
      if (inGame && tracksAchievements(inGameApp)) loadForOverlay(inGameApp, "refreshPanel");
    }
    const gamepadDoc = gamepad?.BrowserWindow?.document;
    if (inGame && gamepadDoc) ensureStyle(gamepadDoc);
    if (inGame) markGlobalStats(gamepadDoc, inGameApp);
    // The achievements page in Game Mode's in-game menu, or Big Picture's library: the leaderboards strip.
    const libraryAch = /^\/library\/app\/(\d+)\/achievements\//.exec(gamepad?.m_history?.location?.pathname ?? "");
    const stripApp = inGame ? inGameApp : Number(libraryAch?.[1]);
    if (stripApp && gamepadDoc && steamUI.isShortcut(stripApp)) ensureStrip(gamepadDoc, stripApp);
    else if (strip.node) removeStrip();
  }, syncSets, () => {
    const surface = steamUI.surface();
    if (surface) surface.bpm ? ensureNonSteamOptions(surface.doc) : ensureLibraryButtons(surface.doc);
  }, () => {
    const surface = steamUI.surface();
    if (!surface) return;
    const doc = surface.doc, appid = steamUI.appid(surface);
    if (appid && /\/achievements\//.test(surface.route)) markGlobalStats(doc, appid);  // not Game Mode's in-game page, marked above
    markPlatinum(doc);
    // A local game can also be played without Steam: coming back to its page reads its files again.
    const inFront = !!doc.hasFocus?.();
    if (inFront && !wasInFront && appid === lastAppid && isLocal(current?.payload)) load(appid, "getPanel");
    wasInFront = inFront;
    watchHistory(surface.history);
    followPage(surface);
  }, () => {
    if (pendingOpen && desktopDoc()) { const open = pendingOpen; pendingOpen = null; open(); }
  }].map(safe);
  const tick = () => parts.forEach((part) => part());

  let buttonMisses = 0;
  const ensureLibraryButtons = (doc) => {
    if (doc.querySelector("[data-sra-addgames]")) return;
    const steamButton = steamUI.addGameButton(doc);
    if (!steamButton) {
      // Half a minute of library on screen without it: say so in the log, or "the buttons are gone" can't be told from "not connected".
      if (/^\/library/.test(steamUI.surface()?.route ?? "") && ++buttonMisses === 60) log("error", "Steam's Add a Game button not found: no place for the app's buttons");
      return;
    }
    buttonMisses = 0;
    ensureStyle(doc);
    steamButton.after(
      el(doc, "button", { class: "sra-btn sra-addgames", "data-sra-addgames": "", onclick: () => openAddGames() }, "Add Games"),
      el(doc, "button", { class: "sra-btn sra-addgames", onclick: () => openSettings() }, "RetroAchievements"));
  };

  let lifetime = null;
  try {
    lifetime = SteamClient.GameSessions.RegisterForAppLifetimeNotifications(safe((e) => {
      if (e && e.bRunning === false && tracksAchievements(e.unAppID)) {
        const appid = e.unAppID;
        setTimeout(safe(async () => {
          if (steamUI.isShortcut(appid)) syncPlaytimes(await steamUI.shortcut(appid));
          lbFresh.add(appid);  // new scores too
          stripData.delete(appid);
          if (current?.appid === appid) { current.lb = null; load(appid, "refreshPanel"); }
        }), 10000);
      }
    }));
  } catch (e) { log("error", `lifetime notifications unavailable: ${e?.message ?? e}`); }

  // ---------------------------------------------------------------- unlock toasts
  // While a shortcut matched to an RA game runs, RA is asked for new unlocks every 3 s; each one gets Steam's own achievement toast.
  const sessions = new Map();  // running shortcut → { since, matched, rarity, busy, next }
  const toasted = new Set();   // "achievement:date", so each unlock pops once
  const toast = (appid, u) => {
    const [eType, target] = Object.entries(NotificationStore.GetNotificationTargets()).find(([, t]) => t.strTest === "Achievement") ?? [];
    if (!target) return log("error", "Steam's achievement toast not found");
    const data = target.proto.fromObject({ achievement_id: String(u.id), appid, name: u.title, description: u.description, image_url: u.image, achieved: true, rtime_unlocked: u.date,
      // Under 10 gets Steam's gold glow, 0 included: left out when unknown, and for leaderboards.
      ...(u.rarity != null && { global_achieved_pct: u.rarity }) });
    // Where Steam's client sends a native unlock (Q17): it shows in Game Mode, the game's overlay, or the desktop corner.
    NotificationStore.OnNotification(NotificationStore.m_nNextTestNotificationID++, Number(eType), data.serializeBinary());
  };
  // A popup is a window of Steam's own, too short-lived to style: its picture carries the grade.
  const toastPicture = async (r) => {
    const [n, g] = drawing(128, 128);
    g.drawImage(await loadImage(r.badgeURL), 0, 0, 128, 128);
    g.shadowColor = "rgba(0, 0, 0, .9)"; g.shadowBlur = 10;
    g.drawImage(await loadImage(trophyIcons[r.grade]), 60, 60, 68, 68);
    return n.toDataURL("image/webp", 0.9);
  };
  const RECOMP_POPUPS_KEY = "sra-recomp-popups";
  let recompPopups = readSetting(RECOMP_POPUPS_KEY) !== "0";
  // The unlocks a running local game earned since the last look, or since it started.
  const pollLocal = async (appid, s) => {
    const provider = s.provider ?? (s.ps3 ? "rpcs3" : null), gens = snapshotGens();
    const update = await call("localPoll", { shortcut: s.local, start: !!s.start, since: s.since }, 120000);
    if (disposed || !genUnchanged(provider, gens) || (s.community && !activeCommunity.has(appid))) return;
    // Not found yet, or the settings changed: look the game up again, which can take a walk through the disk.
    s.start = update.restart;
    if (update.restart) s.next = Date.now() + 15000;
    if (!update.panel) return;
    await dressIcons(update.panel);
    if (disposed || !genUnchanged(provider ?? update.panel?.provider, gens) || (s.community && !activeCommunity.has(appid))) return;
    // Steam's own windows first: the page may be closed, with Steam in the tray.
    feedSteam(appid, update.panel);
    if (current?.appid === appid) {
      current.loading = null;  // an answer still on its way to the page is older
      render(update.panel);
    }
    if (isRecomp(update.panel) && !recompPopups) return;
    for (const r of setsOf(update.panel).flatMap((sp) => sp.achievements)) {
      if (!update.unlocks.includes(r.localID)) continue;
      const key = r.localID + ":" + r.unlockedAt;
      if (toasted.has(key)) continue;
      toasted.add(key);
      toast(appid, { id: r.localID, title: r.title, description: describe(r), image: showGrade(r) ? await toastPicture(r).catch(() => r.badgeURL) : r.colour || r.badgeURL, date: r.unlockedAt, rarity: r.rarity });
    }
  };
  // Once a game was closed, and its files were saved: an unlock earned right before quitting counts too.
  const lastLocalLook = async (appid, s) => {
    if (disposed || sessions.has(appid) || (s.community && !activeCommunity.has(appid))) return;  // started again: that session goes on from here
    await pollLocal(appid, s);
    if (!sessions.has(appid)) await call("localStop", { shortcut: s.local });
  };
  let lastLook = Date.now();  // a game first seen now started after this
  const pollUnlocks = safe(async (communityOnly = false) => {
    const seen = lastLook;
    if (!communityOnly) lastLook = Date.now();
    const included = (id) => communityOnly ? activeCommunity.has(id) : steamUI.isShortcut(id);
    const running = new Set((SteamUIStore.RunningApps ?? []).map((a) => a.appid).filter(included));
    for (const [id, s] of sessions) if (!!s.community === communityOnly && !running.has(id)) {
      sessions.delete(id);
      if (s.local) setTimeout(safe(() => lastLocalLook(id, s)), 2000);
    }
    for (const appid of running) {
      let s = sessions.get(appid);
      if (!s) sessions.set(appid, s = { community: communityOnly, since: seen / 1000, matched: null, busy: false, next: 0 });
      if (s.busy || s.matched === false || Date.now() < s.next) continue;
      s.busy = true;
      try {
        if (s.matched === null) {
          const shortcut = await steamUI.shortcut(appid);
          if (!shortcut.exe) continue;  // Steam's details didn't arrive in time: ask again next round
          const panel = await askPanel("getPanel", shortcut, { artwork: false });
          if (sessions.get(appid) !== s) {  // the game was closed meanwhile
            if (isLocal(panel)) await lastLocalLook(appid, Object.assign(s, { local: shortcut, provider: panel.provider, ps3: isPS3(panel), start: true }));
            continue;
          }
          if (isLocal(panel)) {
            Object.assign(s, { local: shortcut, provider: panel.provider, ps3: isPS3(panel), start: true, matched: true });
          } else {
            if (panel?.state === "error") throw new Error(panel.message);  // RA is unreachable: ask again, or the whole session has no toasts
            if (panel?.state === "matched") {
              s.matched = true;
              s.gameIds = lbGameIds(panel);
              s.icon = panel.game.iconURL;
              s.rarity = new Map(setsOf(panel).flatMap((sp) => sp.achievements ?? []).map((r) => [String(r.id), r.rarity]));
            } else if (panel?.state === "hidden") {
              s.matched = false;
              continue;
            } else {
              // notMatched / signedOut: back off up to 5 min for unmatched games so disc images aren't re-hashed every 30 s.
              s.backoff = panel?.state === "notMatched" ? Math.min((s.backoff ?? 15000) * 2, 300000) : 30000;
              s.next = Date.now() + s.backoff;
              continue;
            }
          }
        }
        if (s.local) {
          await pollLocal(appid, s);
          continue;
        }
        for (const u of await call("unlocks", { since: s.since })) {
          // RA returns the whole account's recent unlocks. Only this game's set and subsets belong here.
          if (sessions.get(appid) !== s || !s.rarity.has(String(u.id))) continue;
          const key = `${u.id}:${u.date}`;
          if (!toasted.has(key)) { toasted.add(key); toast(appid, { ...u, rarity: s.rarity.get(String(u.id)) }); }
        }
        // A score sent to a leaderboard since the game started: Steam's toast with the board, the score and the rank. RA is asked every 30 s.
        if (showBoards && Date.now() >= (s.nextBest ?? 0)) {
          s.nextBest = Date.now() + 30000;
          for (const b of await call("leaderboardBests", { gameIds: s.gameIds, since: s.since })) {
            if (!showBoards || sessions.get(appid) !== s) break;
            const key = `lb:${b.boardId}:${b.date}`;
            if (toasted.has(key)) continue;
            toasted.add(key);
            toast(appid, { id: `lb${b.boardId}`, title: `New best: ${b.title}`, description: [b.score, b.rank && `Rank #${num(b.rank)}`].filter(Boolean).join(" · "), image: s.icon, date: b.date });
            lbFresh.add(appid);
            stripData.delete(appid);
            if (strip.appid === appid) removeStrip();
            if (current?.appid === appid) { current.lb = null; if (current.payload) render(current.payload); }
          }
        }
      } catch (e) {
        // An answer that got lost may have had a trophy in it: start over, and what was announced already isn't again.
        if (s.local) s.start = true;
        s.next = Date.now() + (s.local ? 3000 : 30000);  // RA unreachable or refusing: back off
        log("error", `unlocks: ${e?.message ?? e}`);
      } finally { s.busy = false; }
    }
  });
  const unlockInterval = setInterval(pollUnlocks, 3000);

  const interval = setInterval(tick, 500);
  loadTrophyIcons().catch((e) => log("error", `trophy icons: ${e?.message ?? e}`));

  window.__sra = {
    receive: safe((msg) => {
      const p = pending.get(msg.id);
      if (!p) return;
      pending.delete(msg.id);
      clearTimeout(p.timer);
      msg.error !== undefined ? p.reject(new Error(msg.error)) : p.resolve(msg.result);
    }),
    // A background refresh can arrive after "Wrong game?" picked a different game: only accept the game on screen.
    // Recomp pack games can resolve from `recomp:<pack>` to `recomp:<pack>--<subgame>` while open.
    update: safe(async (msg) => {
      if (isLocal(msg.payload)) await dressIcons(msg.payload);
      if (disposed || !appStore.m_mapApps.has(msg.appid)) return;  // removed or installed in the meantime
      const page = pages.get(msg.appid);
      const curID = page?.payload?.game?.localID, nextID = msg.payload.game?.localID;
      const sameRecompPack = isRecomp(msg.payload) && isRecomp(page?.payload) && curID && nextID
        && curID.split("--")[0] === nextID.split("--")[0];
      if (page?.payload?.game && !sameRecompPack && (msg.payload.game?.id !== page.payload.game.id || nextID !== curID)) return;
      if (msg.appid !== current?.appid) return feedSteam(msg.appid, msg.payload);  // a game playing with its page closed
      if (!same(current.payload, msg.payload)) render(msg.payload);
    }),
    dispose: safe(() => {
      clearInterval(interval);
      accountVersion++;
      current = null;
      pages.clear();
      sessions.clear();
      for (const entry of detailsInFlight.values()) entry.done(null);
      for (const id of [...playtimes.keys()]) removePlaytime(id);
      unwatch?.();
      settling++;
      clearInterval(playtimeInterval);
      clearTimeout(playtimeRetry);
      clearInterval(unlockInterval);
      if (communityInterval !== null) clearInterval(communityInterval);
      if (initFromProto) overviewProto.InitFromProto = initFromProto;
      for (const id of [...steamAchievements.keys()]) feedSteam(id, null);
      for (const id of [...progress.keys()]) forgetProgress(id);
      if (iconURL) urlStore.BuildCachedAchievementIconURL = iconURL;
      if (toolbarButton?.def) toolbarButton.def.buttonVisible = toolbarButton.visible;
      optionsDoc?.removeEventListener("vgp_onbuttondown", onLibraryPad, true);
      if (allGames) {
        allGames.extra.set(new Set());
        allGames.installed.set(false);
        for (const { computed, derivation } of allGames.hooked) computed.derivation = derivation;
        allGames.proto.BIsShortcut = allGames.isShortcut;
      }
      overlayDocs().forEach((d) => d.querySelectorAll("style[data-sra]").forEach((n) => n.remove()));
      try { lifetime?.unregister?.(); } catch (_) {}
      clearInterval(libraryInterval);
      clearTimeout(library.timer);
      clearTimeout(shortcutSyncTimer);
      clearTimeout(artRetryTimer);
      library.on = false;
      applyLibrary();
      libraryHooks.splice(0).forEach((undo) => undo());
      if (pageHooks.length && steamUI.surface()?.bpm && steamUI.surface().history?.location?.pathname.startsWith("/settings")) go("/library/home");  // an open page would go on talking to a bridge that's gone
      pageHooks.splice(0).forEach((undo) => undo());
      clearTimeout(friends.timer);
      friends.days?.set(new Map());
      unhookFeed();
      if (storage.games.length) window.installFolderStore?.OnInstallFolderChanges(0);  // without our games
      closeOverlay?.();
      removeAllSetMounts();
      selectedView.clear();
      pendingViews.clear();
      removeStrip();
      removePanel();
      const overlayPages = (SteamUIStore.WindowStore?.OverlayWindows ?? []).map((w) => w.m_DesktopOverlay?.GetPopupForWindow?.("Achievements")?.document).filter(Boolean);
      overlayPages.forEach((d) => d.querySelectorAll("style[data-sra]").forEach((n) => n.remove()));
      [steamUI.doc(), ...overlayDocs(), ...overlayPages].forEach((d) => markGlobalStats(d, null));
      steamUI.doc()?.querySelectorAll("[data-sra]").forEach((n) => n.remove());
      steamUI.doc()?.querySelectorAll("[data-sra-platinum]").forEach((n) => n.removeAttribute("data-sra-platinum"));
      disposed = true;
      for (const p of pending.values()) { clearTimeout(p.timer); p.reject(new Error("Disconnected")); }
      pending.clear();
    }),
    // For Uninstall… in the dialog here and in the menu bar or tray: also deletes what's saved in Steam's own storage.
    uninstall: () => {
      try { indexedDB.deleteDatabase(LIBRARY_EDITS_DB); } catch (_) {}
      window.__sra.dispose();
      try { Object.keys(localStorage).filter((name) => name.startsWith("sra-")).forEach((name) => saveSetting(name, null)); } catch (_) {}
    },
    listShortcuts,
    addShortcuts,
    openSettings: () => { pendingOpen = openSettings; },
    // Signed out at startup: the sign-in dialog, unless the library already has local games, which need no account.
    welcome: () => {
      const start = async () => {
        while (!disposed && !appStore.m_bIsInitialized) await new Promise((r) => setTimeout(r, 500));
        if (disposed) return;
        const local = await call("localProgress", { shortcuts: await listShortcuts() }, 180000);
        // One without achievements (RPCS3 itself, say) is no reason to skip it.
        await communityReady;
        syncCommunity();
        if (!activeCommunity.size && !local.some((r) => r.total)) pendingOpen = openSettings;
      };
      start().catch((e) => { log("error", `welcome: ${e?.message ?? e}`); pendingOpen = openSettings; });
    },
    openAddGames: () => { pendingOpen = openAddGames; },
  };
  safe(hookPages)();
  safe(hookFriends)();
  const communityReady = safe(async () => acceptCommunity(await call("communityGames")))();
  log("info", "inject loaded");
})();
