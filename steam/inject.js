// Steam-side script, injected into SharedJSContext by Steam RetroAchievements.
// It only draws what the app sends; every entry point is wrapped in safe() so nothing reaches Steam's code.
(() => {
  window.__sra?.dispose?.();

  // ---------------------------------------------------------------- bridge
  let nextId = Date.now();  // never an id the script before this one used: its replies can still arrive
  const pending = new Map();
  const call = (method, params = {}, timeoutMs = 20000) => new Promise((resolve, reject) => {
    const id = nextId++;
    const timer = setTimeout(() => { pending.delete(id); reject(new Error(`${method} timed out`)); }, timeoutMs);
    pending.set(id, { resolve, reject, timer });
    window.__sra_send(JSON.stringify({ id, method, params }));
  });
  // Something Steam changed breaks the 500 ms tick on every run: each distinct error goes to the log once a minute, not twice a second.
  const reported = new Map();  // error text → when it was last sent
  const log = (level, message) => {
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
    try {
      const r = fn(...args);
      return r && typeof r.catch === "function" ? r.catch((e) => log("error", e?.stack ?? e)) : r;
    } catch (e) { log("error", e?.stack ?? e); }
  };

  // ---------------------------------------------------------------- Steam lookups (docs/steam-internals.md)
  const SHORTCUT = 1073741824;
  // Steam's bundle was webpack until client 1797451042 (2026-12-16) and is Vite since (docs/steam-internals.md Q21). Vite keeps no
  // readable class names, so the ones used here are listed: one object per Steam stylesheet, like webpack's class-map modules.
  // The hashes rarely change (15 of 12,989 between the November beta and this release); one that does leaves its part unstyled or missing.
  const VITE_CLASSES = [
    { AchievementIconWrapper: "Ii1w0bG4Pcc-", Icon: "CpZizjFgqhQ-" },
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
    details: (appid) => new Promise((resolve) => {
      let h;
      const done = (d) => { resolve(d); try { h?.unregister?.(); } catch (_) {} };
      h = SteamClient.Apps.RegisterForAppDetails(appid, done);
      setTimeout(() => done(null), 3000);
    }),
    shortcut: async (appid) => {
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
  const stored = (key) => { try { return JSON.parse(localStorage.getItem(key)) ?? []; } catch (_) { return []; } };
  const ART_KINDS = [["grid", "Cover"], ["wide", "Wide cover"], ["hero", "Hero"], ["logo", "Logo"], ["icon", "Icon"]];
  const ART_TYPES = { grid: 0, hero: 1, logo: 2, wide: 3 };  // Steam's asset types; an icon isn't one
  const ARTWORK_ON_KEY = "sra-artwork", ARTWORK_EMPTY_KEY = "sra-artwork-empty";
  const artwork = {
    on: localStorage.getItem(ARTWORK_ON_KEY) === "1",
    edits: new Map(),    // Add Games row → what the user changed before adding it (see `dressGame`); kept while Steam runs
    matches: new Map(),  // title or SteamGridDB id → promise of { game, images }
    empty: new Set(stored(ARTWORK_EMPTY_KEY)),  // "appid:kind" the user chose to leave empty
    noIcon: new Set(),   // appids whose icon file is gone or was never set, as of the last "Get missing artwork"
    queue: [], workers: 0,
  };
  // Images made from a PS3 game's own files: SteamGridDB's take their place when the user asks for artwork.
  // By when they were set: Steam's address for an image says when it was saved, so one replaced in Steam itself since is the user's.
  const OWN_ART_KEY = "sra-artwork-own", ownArt = (() => { try { return new Map(JSON.parse(localStorage.getItem(OWN_ART_KEY)) ?? []); } catch (_) { return new Map(); } })();
  const markOwn = (appid, kind, own) => {
    if (!own && !ownArt.has(`${appid}:${kind}`)) return;
    own ? ownArt.set(`${appid}:${kind}`, Math.round(Date.now() / 1000)) : ownArt.delete(`${appid}:${kind}`);
    localStorage.setItem(OWN_ART_KEY, JSON.stringify([...ownArt]));
  };
  const isOwnArt = (appid, kind, url) => Math.abs(Number(/[?&]v=(\d+)/.exec(url)?.[1]) - ownArt.get(`${appid}:${kind}`)) <= 15;
  const markEmpty = (appid, kind, empty) => {
    empty ? artwork.empty.add(`${appid}:${kind}`) : artwork.empty.delete(`${appid}:${kind}`);
    localStorage.setItem(ARTWORK_EMPTY_KEY, JSON.stringify([...artwork.empty]));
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
  // RPCS3 keeps a trophy's picture at 240 pixels in megabytes per game, more than Steam should hold on to. It has only the one, in colour: a
  // locked trophy's is drawn grey and faint, as Steam's and RA's own locked icons are. One without a picture (or a secret) gets a neutral cup.
  const dressTrophies = async (p) => {
    if (isPS3(p)) await Promise.all(p.achievements.map(async (r) => {
      try {
        if (!r.badgeURL) throw null;
        const picture = await loadImage(r.badgeURL), [n, g] = drawing(128, 128);
        g.imageSmoothingQuality = "high";
        g.drawImage(picture, 0, 0, 128, 128);
        r.colour = r.badgeURL = n.toDataURL("image/webp", 0.9);
        if (r.unlocked) return;
        g.clearRect(0, 0, 128, 128);
        g.globalAlpha = 0.4;
        g.filter = "grayscale(1)";
        g.drawImage(picture, 0, 0, 128, 128);
        r.badgeURL = n.toDataURL("image/webp", 0.9);
      } catch (_) { r.colour = ""; r.badgeURL = cup; }
    }));
    return p;
  };
  const askPanel = async (method, shortcut, options) => dressTrophies(await call(method, { shortcut, ...options }, 180000));

  const applyArt = async (appid, art) => {
    await Promise.all(art.images.map((i) => SteamClient.Apps.SetCustomArtworkForApp(appid, i.data, i.ext, i.assetType)));
    if (!art.iconPath) {
      if (art.icon) throw new Error("Couldn't save the icon.");
      return;
    }
    SteamClient.Apps.SetShortcutIcon(appid, art.iconPath);
    artwork.noIcon.delete(appid);
    // Steam reads the file only when it starts: until then, show it from here.
    const overview = appStore.GetAppOverviewByAppID(appid);
    if (overview && art.icon) { overview.icon_data = art.icon; overview.icon_data_format = "png"; }
  };
  // One image of a game in Steam. `pick`: { url } from SteamGridDB, { data, ext } from a file, or null for none.
  const setArt = async (appid, kind, pick) => {
    if (pick?.url) await applyArt(appid, await call("applyArtwork", { appid, kind, url: pick.url }, 60000));
    else if (pick && kind === "icon") await applyArt(appid, { images: [], ...await call("saveArtworkIcon", { appid, data: pick.data }, 60000), icon: pick.data });
    else if (pick) await applyArt(appid, { images: [{ ...pick, assetType: ART_TYPES[kind] }] });
    else if (kind === "icon") {
      SteamClient.Apps.SetShortcutIcon(appid, "");
      const overview = appStore.GetAppOverviewByAppID(appid);
      if (overview) overview.icon_data = undefined;
    } else await SteamClient.Apps.ClearCustomArtworkForApp(appid, ART_TYPES[kind]);
    markEmpty(appid, kind, !pick);
    markOwn(appid, kind, !!pick?.own);
  };
  // The best image of each of `kinds`, for a game picked by hand or else found by title. Returns the kinds there was nothing for.
  const autoArt = async (appid, title, gameId, kinds, onlyMissing = false, ps3 = false) => {
    if (!kinds.length) return [];
    const art = await call("autoArtwork", { appid, title, gameId, kinds, ps3 }, 120000);
    // While a bulk download was in flight the user could have picked an image, even in Steam itself.
    if (onlyMissing) {
      const stillMissing = missingArt(appid);
      kinds = kinds.filter((kind) => stillMissing.includes(kind));
      art.images = art.images.filter((i) => kinds.some((kind) => ART_TYPES[kind] === i.assetType));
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
    localStorage.setItem(ARTWORK_ON_KEY, on ? "1" : "0");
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
  const trophyCSS = () => `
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
  .sra-dialog-head { display: flex; justify-content: space-between; align-items: center; padding: 14px 16px; border-bottom: 1px solid rgba(255, 255, 255, 0.08); color: #fff; font-size: 16px; }
  .sra-dialog-body { overflow: auto; padding: 8px 16px 16px; }
  .sra-row { display: flex; gap: 12px; align-items: center; padding: 8px; border-radius: 2px; background: rgba(255, 255, 255, 0.04); margin-top: 6px; }
  .sra-row img { width: 48px; height: 48px; border-radius: 2px; flex: none; }
  .sra-row.sra-hc img { box-shadow: 0 0 0 2px #e5b50d; }
  .sra-row.sra-locked { opacity: 0.6; }
  .sra-row-main { flex: 1; min-width: 0; } .sra-row-title { color: #fff; } .sra-row-side { text-align: right; flex: none; font-size: 12px; color: #8b929b; }
  .sra-row + .sra-head, .sra-muted + .sra-head { margin-top: 16px; } .sra-row-title + .sra-notice, .sra-row-title + .sra-ok { margin-top: 8px; }
  .sra-pick { cursor: pointer; } .sra-pick:hover { background: rgba(26, 159, 255, 0.25); }
  .sra-search { display: flex; gap: 8px; padding: 12px 16px 0; }
  .sra-search select, .sra-search input { background: #0e141b; color: #fff; border: 1px solid rgba(255, 255, 255, 0.14); border-radius: 2px; padding: 6px 8px; font: inherit; }
  .sra-search input { flex: 1; }
  .sra-install-game { display: flex; align-items: center; gap: 12px; padding: 14px 16px 4px; } .sra-install-game img { width: 48px; height: 48px; border-radius: 3px; }
  .sra-install-game .sra-row-title { font-size: 15px; }
  .sra-ok { color: #a1cd44; }
  /* Read from the couch, or on a Deck's 7 inches. */
  .sra-couch .sra-dialog { width: min(1100px, 72vw); font-size: 17px; } .sra-couch .sra-dialog-head { font-size: 20px; }
  .sra-couch .sra-muted, .sra-couch .sra-row-side { font-size: 15px; color: #a9b2bb; } .sra-couch .sra-notice, .sra-couch .sra-error { font-size: 16px; }
  .sra-couch .sra-row { padding: 12px; } .sra-couch .sra-install-game .sra-row-title { font-size: 20px; }
  .sra-couch .sra-item:focus { background: rgba(255, 255, 255, 0.18); }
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
  .sra-hc img { outline: 2px solid #e5b143; outline-offset: -2px; }  /* RetroAchievements' gold frame for hardcore unlocks (the img is positioned, so it'd cover its wrapper's outline) */
  .sra-info { display: flex; flex-direction: column; gap: 12px; padding: 16px; font-size: 13px; color: #c6d4df; }
  .sra-info .sra-notice { margin: 0; }
  .sra-info .sra-actions { margin: 0; }
  .sra-message { font-size: 14px; line-height: 1.4; color: #c6d4df; padding: 16px; display: flex; flex-direction: column; gap: 12px; align-items: flex-start; }  /* Steam sets the column's own size to 0 */
  .sra-stat { cursor: pointer; }
  .sra-btn.sra-addgames { margin-left: 8px; background: none; color: #8b929b; font-size: 12px; padding: 4px 6px; }
  .sra-btn.sra-addgames:hover { background: none; color: #fff; }
  /* Steam's focus ring comes from its React Focusable, which our items don't have; this stands in for it. */
  .sra-carousel .sra-item { cursor: pointer; } .sra-item:focus { outline: 2px solid rgba(255, 255, 255, 0.6); outline-offset: -2px; }
  /* Steam's own achievements views: hardcore unlocks (marked by feedSteam). */
  img[src$="#hardcore"] { outline: 2px solid #e5b143; outline-offset: -2px; }
  ${trophyCSS()}
  /* Steam's own menu classes draw the rest; it sits inside the tab, so it has to cover the window itself. */
  .sra-menu[data-sra] { position: fixed; inset: 0; z-index: 1000; background: rgba(0, 0, 0, 0.7); }
  .sra-menu-row { display: flex; justify-content: space-between; gap: 24px; min-width: 320px; box-sizing: border-box; }
  .sra-menu-note { padding: 10px 14px 6px; color: #8b929a; font-size: 13px; }
  .sra-missable { display: inline-block; margin-right: 6px; padding: 0 5px; border-radius: 2px; background: rgba(229, 181, 13, 0.18); color: #e5b50d; font-size: 11px; line-height: 16px; }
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
  .sra-paths .sra-cut { max-width: 340px; }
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
  .sra-game-pane .sra-line > .sra-muted { white-space: nowrap; }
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
  .sra-art-tab { flex: 1; background: #ffffff0d; border: 0; color: #dce6ef; font: inherit; padding: 9px 3px; cursor: pointer; border-radius: 2px; }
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
  .sra-settings [role=tablist] { flex: 0 0 21%; padding: 16px 0; background: #151f2c; }
  .sra-settings [role=tab] { display: flex; align-items: center; justify-content: space-between; width: 100%; padding: 12px 20px;
    font: inherit; color: #c6d4df; border: 0; background: none; cursor: pointer; }
  .sra-settings [role=tab]:hover { color: white; background: #ffffff0c; }
  .sra-settings [role=tab][aria-selected=true] { color: white; background: #2c4259; box-shadow: inset 3px 0 #1a9fff; }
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
  .sra-game-layout:not(.sra-plain) .sra-game > :is(.sra-value, select, button) { display: none; }
  .sra-game-layout:not(.sra-plain) .sra-game-state { max-width: 42%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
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
  .sra-major .sra-news-main { position: relative; margin-top: 8px; padding: 12px; }
  .sra-major .sra-news-kind { color: #289cff; font-size: 16px; font-weight: 500; line-height: 22px; }
  .sra-major .sra-news-text { color: #92a3b7; }
  .sra-feed-row { display: flex; align-items: center; gap: 14px; padding: 14px 18px; color: #8b929a; font-size: 13px; line-height: 19px; cursor: pointer; }
  .sra-feed-row + .sra-feed-row { border-top: 1px solid #ffffff0d; }
  .sra-feed-row:not(.sra-item):hover { background: #ffffff0a; }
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
  .sra-lb-row:hover, .sra-lb-row:focus-visible { background: rgba(255, 255, 255, 0.09); outline: none; }
  .sra-lb-row:active { transform: scale(0.995); }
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
  .sra-lb-dialog-title { display: flex; align-items: center; gap: 12px; } .sra-lb-dialog-title img { width: 36px; height: 36px; border-radius: 3px; }
  .sra-lb-dialog-title .sra-muted { font-size: 12px; }
  .sra-lb-layout { flex: 1; min-height: 0; display: grid; grid-template-columns: minmax(240px, 320px) 1fr; }
  .sra-lb-side { display: flex; flex-direction: column; min-height: 0; border-right: 1px solid rgba(255, 255, 255, 0.08); background: rgba(0, 0, 0, 0.15); }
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
  .sra-lb-head { display: flex; gap: 16px; align-items: flex-start; }
  .sra-lb-head-main { flex: 1; min-width: 0; }
  .sra-lb-title { color: #fff; font-size: 20px; font-weight: 500; }
  .sra-lb-desc { color: #c6d4df; margin-top: 2px; }
  .sra-lb-meta { display: flex; gap: 8px; flex-wrap: wrap; margin-top: 8px; }
  .sra-lb-meta span { padding: 2px 8px; border-radius: 10px; background: rgba(255, 255, 255, 0.07); color: #8b929b; font-size: 11px; }
  .sra-lb-you-card { display: flex; align-items: center; gap: 16px; padding: 14px 16px; border-radius: 4px; background: linear-gradient(120deg, rgba(26, 159, 255, 0.22), rgba(26, 159, 255, 0.04) 70%); border: 1px solid rgba(26, 159, 255, 0.3); }
  .sra-lb-you-card.sra-lb-none { background: rgba(255, 255, 255, 0.04); border-color: rgba(255, 255, 255, 0.08); }
  .sra-lb-you-card .sra-lb-avatar { border-radius: 50%; box-shadow: 0 0 0 2px #1a9fff; }
  .sra-lb-you-main { flex: 1; min-width: 0; }
  .sra-lb-you-label { color: #8b929b; font-size: 11px; letter-spacing: 1px; text-transform: uppercase; }
  .sra-lb-you-score { color: #fff; font-size: 24px; font-weight: 600; font-variant-numeric: tabular-nums; }
  .sra-lb-you-rank { text-align: right; min-width: 140px; }
  .sra-lb-meter { height: 4px; margin-top: 6px; border-radius: 2px; background: rgba(255, 255, 255, 0.1); overflow: hidden; }
  .sra-lb-meter div { height: 100%; background: linear-gradient(90deg, #1465cf, #1a9fff); border-radius: 2px; animation: sra-lb-grow 600ms cubic-bezier(0.2, 0.8, 0.2, 1); transform-origin: left; }
  @keyframes sra-lb-grow { from { transform: scaleX(0); } }
  .sra-lb-podium { display: grid; grid-template-columns: 1fr 1.15fr 1fr; gap: 12px; align-items: end; }
  .sra-lb-step { display: flex; flex-direction: column; align-items: center; gap: 6px; padding: 14px 8px 12px; border-radius: 4px 4px 2px 2px; background: rgba(255, 255, 255, 0.04); position: relative; min-width: 0;
    --medal: #c0c8d0; border-top: 3px solid var(--medal); animation: sra-lb-rise 420ms cubic-bezier(0.2, 0.8, 0.2, 1) both; }
  .sra-lb-step.sra-lb-top1 { --medal: #e5b143; padding-top: 22px; background: linear-gradient(180deg, rgba(229, 177, 67, 0.14), rgba(255, 255, 255, 0.03)); animation-delay: 60ms; }
  .sra-lb-step.sra-lb-top3 { --medal: #cd8a4f; animation-delay: 120ms; }
  @keyframes sra-lb-rise { from { opacity: 0; transform: translateY(8px); } }
  .sra-lb-step .sra-lb-avatar { border-radius: 50%; box-shadow: 0 0 0 2px var(--medal); }
  .sra-lb-step.sra-lb-me .sra-lb-avatar { box-shadow: 0 0 0 2px var(--medal), 0 0 0 4px #1a9fff; }
  .sra-lb-medal { position: absolute; top: 6px; left: 8px; width: 20px; height: 20px; border-radius: 50%; background: var(--medal); color: #1b2838; font-weight: 700; font-size: 12px; line-height: 20px; text-align: center; }
  .sra-lb-step-user { color: #fff; max-width: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .sra-lb-step-score { color: var(--medal); font-weight: 600; font-variant-numeric: tabular-nums; }
  .sra-lb-thead, .sra-lb-tr { display: grid; grid-template-columns: 84px 1fr minmax(90px, auto) 120px; gap: 12px; align-items: center; padding: 0 12px; }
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
  .sra-lb-td-score { color: #fff; text-align: right; }
  .sra-lb-td-date { color: #8b929b; font-size: 12px; text-align: right; }
  .sra-lb-tr.sra-lb-me { background: rgba(26, 159, 255, 0.2); box-shadow: inset 3px 0 0 #1a9fff; }
  .sra-lb-tr.sra-lb-me .sra-lb-td-rank { color: #67c1f5; }
  .sra-lb-you { padding: 0 6px; border-radius: 2px; background: #1a9fff; color: #fff; font-size: 10px; font-weight: 700; letter-spacing: 0.5px; text-transform: uppercase; line-height: 16px; }
  .sra-lb-flash { animation: sra-lb-flash 1.2s ease-out; }
  @keyframes sra-lb-flash { 0%, 30% { background: rgba(26, 159, 255, 0.55); } }
  .sra-lb-gap { padding: 10px; text-align: center; color: #8b929b; font-size: 12px; letter-spacing: 2px; }
  .sra-lb-gap::before, .sra-lb-gap::after { content: " ⋯ "; }
  .sra-lb-loading { padding: 24px; text-align: center; }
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
  @media (max-width: 760px) { .sra-lb-layout { grid-template-columns: 1fr; } .sra-lb-side { max-height: 34%; border-right: 0; border-bottom: 1px solid rgba(255, 255, 255, 0.08); }
    .sra-lb-thead, .sra-lb-tr { grid-template-columns: 64px 1fr auto; } .sra-lb-td-date, .sra-lb-thead > :last-child { display: none; } }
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
  // RetroAchievements counts hardcore and softcore unlocks apart: each unlock says which, and hardcore icons get RA's gold frame.
  const isPS3 = (p) => p?.provider === "rpcs3";
  const trophy = (doc, grade, extra = "") => grade && el(doc, "span", { class: `sra-trophy sra-trophy-${grade.toLowerCase()}${extra}`, role: "img", "aria-label": `${grade} trophy` });
  const rowKey = (r) => r.localID ?? r.id;
  const mode = (r) => r?.grade ? r.group : r?.unlocked && r.hardcore !== undefined ? (r.hardcore ? "Hardcore" : "Softcore") : null;
  const hc = (r) => r?.unlocked && r.hardcore ? " sra-hc" : "";
  const missableTag = (doc, r) => r?.missable && el(doc, "span", { class: "sra-missable" }, "Missable");
  // Icon rows have no room for the word: a mark on the icon, and the hover card or focused card says it.
  const missableMark = (doc, r) => r?.missable && el(doc, "span", { class: "sra-missable-mark", role: "img", "aria-label": "Missable" }, "!");
  const achievementURL = (r) => r.localID ? null : `https://retroachievements.org/achievement/${r.id}`;
  // Big Picture (and the Deck's Game Mode) gets Steam's own browser: a desktop browser opened by the app wouldn't show there.
  const openRA = safe((url) => current?.bpm ? SteamClient.URL.ExecuteSteamURL(`steam://openurl/${url}`) : call("openURL", { url }));

  // The game's own set, then its subsets: Steam's achievement sets (Q20). A subset counts toward the totals once something in it
  // is unlocked, the way a Steam DLC set only counts for players who have the DLC: mastering the game alone still reads 100%.
  // Whether two answers show the same. A PS3 game's are compared without the pictures, which the quick answer (`bare`) doesn't have.
  const pictures = new Set(["badgeURL", "colour", "iconURL"]);
  const same = (a, b) => {
    const text = (p) => JSON.stringify(p, isPS3(p) ? (k, v) => pictures.has(k) ? undefined : v : undefined);
    return !!a && !a.bare && text(a) === text(b);
  };
  const setsOf = (p) => [p, ...(p.subsets ?? []).filter((sp) => sp.state === "matched")];
  const earnedIn = (sp) => sp.achievements.filter((r) => r.unlocked).length;
  const counted = (p) => setsOf(p).filter((sp, i) => i === 0 || earnedIn(sp) > 0);
  const percent = (n, of) => !of ? 0 : n === of ? 100 : Math.min(99, Math.round(n * 100 / of));
  // Steam's own achievements page (View My Achievements), which draws what feedSteam gave it.
  const openPage = safe(() => {
    if (!current) return;
    hideCard();
    const path = `/library/app/${current.appid}/achievements/my/individual`;
    current.bpm ? SteamUIStore.Navigate(path) : MainWindowBrowserManager.m_history.push(path);
  });

  const showCard = (doc, target, row) => {
    hideCard();
    const A = K.ach(), I = K.icon(), H = K.hover(), B = K.hoverBg();
    const points = row.grade ? row.group : [`${row.points} points`, mode(row)].filter(Boolean).join(" · ");
    const pos = el(doc, "div", { class: c(H, "HoverPosition", "Ready") },
      el(doc, "div", {}, el(doc, "div", { class: c(B, "AppDetailsHover") + " " + c(A, "Hover") + (row.unlocked ? " " + c(A, "Achieved") : "") },
        el(doc, "div", { class: c(B, "Background") }, el(doc, "div", { class: c(B, "BlurContainer") }, el(doc, "img", { src: row.badgeURL, alt: "" }))),
        el(doc, "div", { class: c(A, "TopSection") },
          el(doc, "div", { class: c(I, "AchievementIconWrapper") + " " + c(A, "TopSectionAchievementIcon", "Icon") + hc(row) }, el(doc, "img", { class: c(I, "Icon"), src: row.badgeURL, alt: "" })),
          el(doc, "div", { class: c(A, "TextSection") }, el(doc, "div", { class: c(A, "Name") }, row.title), el(doc, "div", { class: c(A, "Desc") }, missableTag(doc, row), trophy(doc, row.grade), row.description))),
        (row.unlockedText || points || row.rarityText) && el(doc, "div", { class: c(A, "Unlocked") }, row.unlockedText && el(doc, "div", {}, row.unlockedText),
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
  const registerNav = (doc, root, cleanups = navCleanups, actions = { [BTN.OK]: isPS3(current?.payload) ? "View My Trophies" : "View My Achievements" }) => {
    try {
      const parent = navNodeFor(doc, root);
      if (!parent) return [];
      const add = (under, element, props) => {
        const node = under.Tree.CreateNode(under, undefined);
        node.SetProperties(props);
        cleanups.push(under.Tree.RegisterNavigationItem(node, element));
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
            actionDescriptionMap: { ...actions, ...item.sraActions, ...(item.sraURL && { [BTN.SECONDARY]: "View on RetroAchievements" }) } }));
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

  const iconOf = (doc, row, extra = "") => el(doc, "div", { class: c(K.icon(), "AchievementIconWrapper") + " " + extra + " sra-stat" + hc(row),
      onmouseenter: (e) => showCard(doc, e.currentTarget, row), onmouseleave: hideCard, onclick: row.localID ? openPage : () => openRA(achievementURL(row)) },
    el(doc, "img", { class: c(K.icon(), "Icon"), src: row.badgeURL, alt: "" }), missableMark(doc, row));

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

  // One icon per subset (RetroAchievements lists each as its own game). A started one is an achievement set on Steam's page;
  // Steam lists nothing for one that isn't, so that icon opens the subset on RetroAchievements.
  const subsetName = (sp) => /\[Subset - ([^\]]+)\]/.exec(sp.game?.title ?? "")?.[1] ?? sp.game?.title ?? "Subset";
  const subsetRow = (doc, p) => {
    const I = K.icon(), row = iconGrid(doc);
    row.append(...p.subsets.map((sp) => el(doc, "div", { class: c(I, "AchievementIconWrapper") + " sra-stat", title: `${subsetName(sp)}: ${earnedIn(sp)} of ${sp.achievements.length}`, onclick: () => earnedIn(sp) ? openPage() : openRA(sp.game.raURL) },
      el(doc, "img", { class: c(I, "Icon"), src: sp.game.iconURL, alt: "" }))));
    return row;
  };

  // Steam's "set complete" trophy.
  const AWARD_SVG = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 24" fill="none"><defs><linearGradient id="sra-award" x1="7.8579" y1="14.3641" x2="7.8579" y2="25.1901" gradientUnits="userSpaceOnUse"><stop offset="0.168269" stop-color="#1A9FFF"></stop><stop offset="1" stop-color="#1465CF"></stop></linearGradient></defs><g><path fill-rule="evenodd" clip-rule="evenodd" fill="url(#sra-award)" d="M13.48 23.2439V23.8926H2.23582V23.2439H13.48ZM12.637 22.3516H3.07869V23.2439H12.637V22.3516ZM9.24241 21.1553H11.0107L13.0475 16.1082H11.3176L9.24241 17.4056L9.24348 21.1553L9.24241 21.1553Z"></path><path fill="url(#sra-award)" d="M6.47385 21.1553H4.70556L2.66825 16.1082H4.80856L6.47385 17.4056V21.1553Z"></path><path fill-rule="evenodd" clip-rule="evenodd" fill="#1A9FFF" d="M10.0846 2.33648H13.3393V5.59121L15.5688 7.89135L13.3393 10.1915V13.4462H10.0846L7.78442 15.6758L5.48428 13.4462H2.22955V10.1915L0 7.89135L2.22955 5.59121V2.33648H5.48428L7.78442 0.106934L10.0846 2.33648ZM9.06155 4.80929C8.45205 4.55683 7.78095 4.49061 7.1339 4.61924C6.48675 4.74797 5.89221 5.066 5.42563 5.53257C4.95906 5.99914 4.64104 6.59368 4.51231 7.24084C4.38367 7.88789 4.4499 8.55898 4.70236 9.16848C4.95484 9.77777 5.38229 10.2985 5.93062 10.665C6.47925 11.0316 7.12458 11.2275 7.78442 11.2275C8.2228 11.2285 8.65743 11.1429 9.06263 10.9756C9.46772 10.8083 9.83546 10.5622 10.1454 10.2523C10.4553 9.94239 10.7013 9.57465 10.8686 9.16957C11.036 8.76436 11.1216 8.32974 11.1206 7.89135C11.1206 7.23152 10.9246 6.58619 10.558 6.03756C10.1916 5.48922 9.67084 5.06177 9.06155 4.80929Z"></path></g></svg>';

  // "You've unlocked 3/35 (9%)" over Steam's progress bar: a segment per set, and a trophy for each set completed (up to 3, like Steam).
  const progressHighlight = (doc, p) => {
    const A = K.ach(), D = K.details(), F = K.flex(), X = K.box(), W = K.award(), s = p.summary;
    const sets = s ? counted(p) : [], total = sets.reduce((n, sp) => n + sp.achievements.length, 0), earned = sets.reduce((n, sp) => n + earnedIn(sp), 0);
    const complete = sets.filter((sp) => earnedIn(sp) === sp.achievements.length).length;
    // A PS3 game finished to 100%, or with its Platinum earned, shows that instead.
    const platinum = isPS3(p) && (complete > 0 || p.achievements.some((r) => r.grade === "Platinum" && r.unlocked));
    const award = (i) => { const n = el(doc, "span", { class: c(W, "CompletionAward", ...(i ? ["Stacked"] : [])), style: `--shine-index: ${i};` }); n.innerHTML = AWARD_SVG; return n; };
    return el(doc, "div", { class: c(D, "Highlight") + " " + c(A, "HighlightDiv") + (isPS3(p) ? " sra-ps3" : "") },
      el(doc, "div", { class: c(A, "UnlockedLabel") }, s ? [el(doc, "span", {}, isPS3(p) ? `${earned}/${total} trophies` : `You've unlocked ${earned === total ? "all achievements! " : ""}${earned}/${total}`), " ",
        el(doc, "span", { class: c(A, "UnlockedLabelPercent") }, `(${isPS3(p) ? s.percent : percent(earned, total)}%)`), s.awardText && ` · ${s.awardText}`] : el(doc, "span", {}, p.message)),
      s && el(doc, "div", { class: c(A, "ProgressRow") },
        platinum ? trophy(doc, "Platinum", " sra-award") : complete > 0 && el(doc, "div", { class: c(F, "Direction", "Align", "Gap", "Flex"), style: "--direction: row; --align: center; --gap: var(--spacing-0);" },
          el(doc, "span", { class: c(W, "CompletionAwardStack"), style: "--award-base: 32px;" }, Array.from({ length: Math.min(complete, 3) }, (_, i) => award(i)))),
        el(doc, "div", { class: c(A, "ProgressBar") }, el(doc, "div", { class: c(X, "Height", "Radius-lg", "Background", "Overflow") + " " + c(K.grid(), "Columns", "Grid"),
            style: `--height: 10px; --background: var(--color-dull-1); --overflow: hidden; --grid-columns: ${[...sets.map(earnedIn), total - earned].map((n) => `${n}fr`).join(" ")};` },
          sets.map(() => el(doc, "div", { class: c(K.bar(), "Unlocked") })), el(doc, "div", {})))));
  };

  const achievementsSection = (doc, p) => {
    const A = K.ach(), D = K.details(), s = p.summary;
    const unlocked = p.achievements.filter((r) => r.unlocked), locked = p.achievements.filter((r) => !r.unlocked);
    const labelled = (label, row, divider) => el(doc, "div", { class: c(A, "UnachievedSection") + (divider ? " " + c(A, "ShowDivider") : "") }, el(doc, "div", { class: c(A, "Label") }, label), row);
    const rows = [];
    if (unlocked.length) {
      const r = unlocked[0];  // most recent first (PanelBuilder sorts)
      rows.push(el(doc, "div", { class: c(A, "Featured", "RightAchievementSection") + " Panel" }, iconOf(doc, r, c(A, "Icon")),
        el(doc, "div", { class: c(A, "TextSection") }, el(doc, "div", { class: c(A, "Name") }, r.title), el(doc, "div", { class: c(A, "Desc") }, r.grade ? [trophy(doc, r.grade), describe(r)] : r.description))));
    }
    if (unlocked.length > 1) rows.push(iconRow(doc, unlocked.slice(1)));
    if (locked.length) rows.push(labelled(isPS3(p) ? "Locked Trophies" : "Locked Achievements", iconRow(doc, locked), unlocked.length > 0));
    if (p.subsets?.length) rows.push(labelled("Subsets", subsetRow(doc, p), unlocked.length > 0 || locked.length > 0));
    const body = s && el(doc, "div", { class: c(D, "Body") }, rows,
      el(doc, "button", { class: c(K.button(), "AppDetailsButton", "BottomRight") + " " + steamButton, onclick: openPage }, isPS3(p) ? "View My Trophies" : "View My Achievements"));
    return section(doc, isPS3(p) ? "Trophies" : "RetroAchievements", ["AppDetailsSectionHasLabel", "RightColumnSection"], progressHighlight(doc, p), body);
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
    // The shortcut's own portrait capsule (jpg or png), else the game's RetroAchievements icon.
    const art = [...(appStore.GetCustomVerticalCapsuleURLs?.(appStore.GetAppOverviewByAppID(current.appid)) ?? []), g.iconURL];
    let at = 0;
    const img = el(doc, "img", { class: c(IM, "Image", "Visibility", "Visible"), src: art[0], alt: "", onerror: () => { if (++at < art.length) img.src = art[at]; } });
    const row = (label, value) => el(doc, "div", { class: c(N, "AssociationList") }, el(doc, "div", { class: c(N, "Label") }, `${label}:`),
      el(doc, "div", { class: c(N, "Association") }, el(doc, "span", { class: c(N, "Name") }, value)));
    const panel = el(doc, "div", { "data-sra-panel": "" }, el(doc, "div", { class: c(N, "Container") }, el(doc, "div", { class: c(N, "InnerContainer") },
      el(doc, "div", { class: c(N, "Portrait") }, el(doc, "div", { class: c(IM, "Container", "GreyBackground") + " " + c(N, "PortraitImage", "BoxArt") }, img)),
      el(doc, "div", { class: c(N, "Description", "SectionContainer") + " sra-info" },
        p.notice && el(doc, "div", { class: "sra-notice" }, p.notice),
        el(doc, "div", { class: "sra-actions" },
          !isPS3(p) && el(doc, "button", { class: "sra-link", onclick: () => call("openURL", { url: g.raURL }) }, "View on RetroAchievements"),
          !isPS3(p) && !library.games.has(current.appid) && el(doc, "button", { class: "sra-link", onclick: () => openChooser(p.consoleId) }, "Wrong game?"),
          !current.bpm && !library.games.has(current.appid) && el(doc, "button", { class: "sra-link", onclick: () => openArtwork(current.appid, appStore.GetAppOverviewByAppID(current.appid)?.display_name) }, "Choose artwork")),
        p.updatedText && el(doc, "div", { class: "sra-muted" }, p.updatedText)),
      el(doc, "div", { class: c(N, "Stats", "SectionContainer") }, g.details.map((d) => row(d.label, d.value)), p.summary && !isPS3(p) && row("Points", pointsText(p))))));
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
  const messageSection = (doc, p) => section(doc, isPS3(p) ? "Trophies" : current?.bpm ? "Achievements" : "RetroAchievements", ["AppDetailsSectionHasLabel", "RightColumnSection"],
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
    if (payload.game && !isPS3(payload)) ensureLeaderboards(payload);
    const refocus = current.bpm && current.tab === bpmTab(doc) ? [...doc.querySelectorAll("[data-sra-panel] .sra-item")].indexOf(doc.activeElement) : -1;
    const focusKey = doc.activeElement?.sraKey ?? doc.activeElement?.sraURL;  // what it shows: entries that arrive later move its place
    removePanel();
    current.nodes = [];
    if (payload.state === "hidden") return;
    const host = steamUI.panelHost(doc, current.bpm);
    if (!host || isLeaving(host)) return;
    // Only now is the selected tab this page's, which decides what these ask for.
    if (isPS3(payload)) ensurePS3(); else if (payload.game) ensureCommunity(payload);
    ensureStyle(doc);
    if (current.bpm) {
      // Like a Steam game: unlocks in the ACTIVITY feed, the achievements section under YOUR STUFF, other players under COMMUNITY, details and links under GAME INFO.
      const tab = bpmTab(doc), p = payload, S = steamUI.classes("SeekTarget", "SpotlightLeftColumn").SeekTarget;
      const nodes = (tab === 0 ? [p.game ? activitySection(doc, p) : messageSection(doc, p)]
        : tab === 1 ? [p.summary ? bpmStuff(doc, p) : messageSection(doc, p), current.lb?.sets?.length && bpmLeaderboards(doc, current.lb.sets)]
        : tab === 2 ? [p.game ? bpmCommunity(doc, p) : messageSection(doc, p)]
        : tab === 3 ? [p.game && gameLinks(p).length > 0 && bpmLinks(doc, p)] : []).filter(Boolean);
      // GAME INFO: under the game's box art, where a Steam game has its links.
      ((S && host.querySelector(sel(S))) ?? host)[tab === 3 ? "append" : "prepend"](...nodes);
      current.nodes.push(...nodes, ...(tab === 3 && p.game ? bpmInfo(host, p) : []));
      current.tab = tab;
      const items = nodes.flatMap((n) => registerNav(doc, n, navCleanups, n.querySelector(".sra-lb-card") ? { [BTN.OK]: "View Leaderboard" } : undefined));
      if (refocus >= 0) takeFocus((focusKey && items.find((n) => focusKey === (n.m_element?.sraKey ?? n.m_element?.sraURL))) || items[refocus]);  // the update rebuilt the item that had focus
      return;
    }

    // A PS3 game whose trophies can't be read is still known: the message, with its Try Again.
    const p = payload, main = p.game && !(isPS3(p) && p.state === "error") ? achievementsSection(doc, p) : messageSection(doc, p);
    host.prepend(main);
    current.nodes.push(main);
    if (current.lb?.sets?.length) { const lb = leaderboardsSection(doc, current.lb.sets); main.after(lb); current.nodes.push(lb); }
    main.querySelectorAll(".sra-iconrow").forEach((w) => w.sraFit?.());  // the subset row shows every icon
    current.partial = !!p.game && !pageDrawn(doc);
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
      el(item.ownerDocument, "div", { class: c(A, "Description") }, missableTag(item.ownerDocument, r), trophy(item.ownerDocument, r.grade), r.description), el(item.ownerDocument, "div", { class: c(A, "Achieved") }, [mode(r), r.rarityText].filter(Boolean).join(" · "))));
  };
  const carouselItem = (doc, r, open, big, url) => {
    const A = K.ach(), I = K.icon();
    const item = el(doc, "div", { class: c(A, "AchievementCarouselItem") + " Panel Focusable sra-item", role: "button", tabindex: "0", "aria-label": r.title, onclick: open,
        onfocus: () => { detail(item); item.scrollIntoView({ block: "nearest", inline: "nearest" }); } },
      el(doc, "div", { class: c(A, r.unlocked ? "Achieved" : "NotAchieved") + " Panel" }, el(doc, "div", { class: c(A, "AchievementHoverContainer") + " Panel" },
        el(doc, "div", { class: c(I, "AchievementIconWrapper") + " " + c(A, "Icon", "CarouselIcon", ...(big ? ["Prioritized"] : [])) + hc(r) }, el(doc, "img", { class: c(I, "Icon"), src: r.badgeURL, alt: "" })), missableMark(doc, r))));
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
    if (locked.length) parts.push(label(isPS3(p) ? "Locked Trophies" : "Locked Achievements"), carousel(doc, locked.map((r) => carouselItem(doc, r, open, false, achievementURL(r)))));
    if (p.subsets?.length) parts.push(label("Subsets"), carousel(doc, p.subsets.map((sp) => carouselItem(doc, { title: subsetName(sp), description: sp.game?.title ?? "",
      badgeURL: sp.game?.iconURL, unlocked: true, rarityText: sp.summary?.text ?? sp.message }, () => earnedIn(sp) ? open() : openRA(sp.game?.raURL), true, sp.game?.raURL))));
    const first = parts[0].querySelector(".sra-item");
    if (first) detail(first);  // the most recent unlock, before anything has focus
    return section(doc, isPS3(p) ? "Trophies" : "Achievements", ["AppDetailsSectionHasLabel", "RightColumnSection"], progressHighlight(doc, p),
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
    ["game", "Game news", "New achievement sets, achievements added later, and the game's release. For PS3 games, how well RPCS3 runs them."],
    ["masters", "Players who mastered the game", "The latest three."],
    ["comments", "Comments", "The latest three from the game's page. They can contain spoilers."],
    ["news", "RetroAchievements news", "The latest three posts from the site, on every game."],
  ];
  const activity = { mine: true, scores: true, game: true, masters: false, comments: false, news: false, ...stored(ACTIVITY_KEY) };
  const setActivity = (part, on) => {
    activity[part] = on;
    localStorage.setItem(ACTIVITY_KEY, JSON.stringify(activity));
    if (current?.payload) render(current.payload);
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
  const RPCS3_STATUS = {
    Playable: "The game can be finished, at a good speed and without serious glitches.",
    Ingame: "The game starts, but can't be finished, or has serious glitches or a low speed.",
    Intro: "The game shows a picture, but doesn't get past its menus.",
    Loadable: "The game shows a black screen.",
    Nothing: "The game doesn't start yet.",
  };

  const RA = "https://retroachievements.org";
  const NEWS_SVG = '<svg viewBox="0 0 36 36" fill="currentColor" aria-hidden="true"><path fill-rule="evenodd" d="M7 7h18v4h4v15a3 3 0 0 1-3 3H10a3 3 0 0 1-3-3zm3 4v4h12v-4zm0 6.5v2h12v-2zm0 4.5v2h8v-2zm15-8V26a1 1 0 0 0 2 0V14z"/></svg>';
  // Something in the feed or the links that opens a page. Big Picture's controller focuses it; the desktop uses the mouse or Tab.
  const pressable = (doc, className, open, key, ...children) => {
    const bpm = current.bpm;
    return Object.assign(el(doc, "div", { class: `${className} Panel${bpm ? " Focusable sra-item" : ""}`, role: "link", tabindex: "0", onclick: open,
      ...(bpm ? { onfocus: (e) => e.currentTarget.scrollIntoView({ block: "nearest", inline: "nearest" }) } : { onkeydown: (e) => { if (e.key === "Enter") open(); } }) }, ...children),
    { sraKey: key, sraActions: { [BTN.OK]: isPS3(current.payload) ? "View on RPCS3's Site" : "View on RetroAchievements" } });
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
        tabindex: bpm ? "0" : undefined, onclick: (bpm || isPS3(p)) && open ? open : () => openRA(url), onfocus: (e) => e.currentTarget.scrollIntoView({ block: "nearest", inline: "nearest" }) },
      el(doc, "div", { class: c(A, "AchievementHoverContainer") + " Panel" }, el(doc, "div", { class: c(I, "AchievementIconWrapper") + " " + c(A, "Icon") + hc(r) }, el(doc, "img", { class: c(I, "Icon"), src: r.badgeURL, alt: "" }))),
      el(doc, "div", { class: c(A, "TextSection") }, el(doc, "div", { class: c(A, "Name") }, r.title), el(doc, "div", { class: c(A, "Desc") }, r.grade ? [trophy(doc, r.grade), describe(r)] : r.description))),
    open ? { sraURL: url } : { sraKey: url, sraActions: { [BTN.OK]: "View on RetroAchievements" } });
    const items = (nodes) => bpm ? carousel(doc, nodes, c(ACT, "ActivityAchievementUnlocked"))
      : el(doc, "div", { class: c(ACT, "ActivityAchievementUnlocked") + " Panel", style: "grid-template-columns: repeat(auto-fit, [col-start] minmax(49%, 260px) [col-end])" },
        nodes.map((n) => el(doc, "div", { role: "listitem", style: "display: contents" }, n)));
    const did = (who, what, ...body) => el(doc, "div", { class: c(ACT, "Event", "NoCommentSupport") + " Panel" },
      el(doc, "div", { class: c(ACT, "EventHeadline") + " Panel" },
        el(doc, "div", { class: c(ACT, "EventActorAvatar") + " Panel" }, el(doc, "div", { class: c(AV, "avatarHolder") + ` avatarHolder no-drag FillArea ${who.state}` },
          el(doc, "div", { class: c(AV, "avatarStatus") + " avatarStatus right" }), who.avatar && el(doc, "img", { class: c(AV, "avatar") + " avatar", src: who.avatar, alt: "" }))),
        el(doc, "span", { class: c(ACT, "SpanEvent") }, el(doc, "span", { class: c(ACT, "ActorName") + ` ${who.state}` }, el(doc, "span", { class: c(N, "playerName") }, who.name)), " ", el(doc, "span", {}, what))),
      el(doc, "div", { class: c(ACT, "EventBody") }, ...body));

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
    const post = (n, kind = "RetroAchievements News") => {
      const icon = el(doc, "div", { class: "sra-news-icon" });
      icon.innerHTML = NEWS_SVG;
      return inColumn(pressable(doc, "sra-news", () => openRA(n.url), `news:${n.url}`, el(doc, "div", { class: "sra-news-in" }, icon, el(doc, "div", { class: "sra-news-main" },
        el(doc, "div", { class: "sra-news-kind" }, kind), el(doc, "div", { class: "sra-news-title" }, n.title), n.text && el(doc, "div", { class: "sra-news-text" }, n.text)))));
    };
    const score = (b) => {
      const icon = el(doc, "span", { style: "display: contents" });
      icon.innerHTML = b.kind === "time" ? LB_TIME_SVG : LB_SCORE_SVG;
      const row = pressable(doc, "sra-feed-row", () => bpm ? openRA(b.url) : openLeaderboards(b.id), `board:${b.id}`, icon,
        el(doc, "div", {}, el(doc, "strong", {}, b.title), [b.mine.rank && `Rank ${rankText(b.mine.rank)}`, b.description].filter(Boolean).join(" · ")), el(doc, "div", { class: "sra-feed-score" }, b.mine.score));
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
        add(w, () => did(me, `${full ? w.kind : "beat"} this game`, items([item({ title: p.game.title, badgeURL: p.game.iconURL, description: full ? everyOne : p.summary?.awardText ?? "Beaten", unlocked: true, hardcore: w.kind === "mastered" }, p.game.raURL)])));
      }
      const unlocked = setsOf(p).flatMap((sp) => sp.achievements.filter((r) => r.unlocked && (!r.grade || r.unlockedDay))).sort((x, y) => (y.unlockedAt ?? 0) - (x.unlockedAt ?? 0));
      for (const rows of byDay(unlocked, (r) => r.unlockedDay)) add({ at: rows[0].unlockedAt, day: rows[0].unlockedDay }, () => did(me, isPS3(p) ? (rows.length === 1 ? "earned a trophy" : `earned ${rows.length} trophies`) : "achieved", items(rows.map((r) => item(r, achievementURL(r), openPage)))));
    }
    if (activity.scores) {
      const mine = allBoards(current.lb?.sets ?? []).filter((b) => b.mineAt).sort((x, y) => y.mineAt - x.mineAt);
      for (const rows of byDay(mine, (b) => b.mineDay)) add({ at: rows[0].mineAt, day: rows[0].mineDay }, () => did(me, rows.length > 1 ? `set ${rows.length} leaderboard scores` : "set a leaderboard score", el(doc, "div", { class: "sra-column" }, rows.map(score))));
    }
    if (activity.game) setsOf(p).forEach((sp) => (sp.news ?? []).filter((n) => sp === p || n.kind !== "release").forEach((n) => add(n, () => news(sp, n))));
    const others = current.community?.data;
    if (!bpm && activity.masters) others?.masters?.slice(0, 3).forEach((x) => add(x, () => did(them(x), "mastered this game", items([item({ title: p.game.title, badgeURL: p.game.iconURL, description: everyOne, unlocked: true, hardcore: true }, `${RA}/user/${encodeURIComponent(x.user)}`)]))));
    if (!bpm && activity.comments) others?.comments?.slice(0, 3).forEach((x) => add(x, () => did(them(x), "commented", inColumn(pressable(doc, "sra-feed-row sra-quote", () => openRA(`${RA}/game/${p.game.id}/comments`), `comment:${x.user}:${x.at}`, el(doc, "span", {}, x.text))))));
    if (activity.news) others?.news?.forEach((n) => add(n, () => post(n)));
    const about = isPS3(p) && activity.game && current.ps3?.about;
    if (about?.at) add(about, () => post({ url: about.url, title: about.status, text: RPCS3_STATUS[about.status] }, "RPCS3 Compatibility"));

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
    const g = p.game, total = p.achievements.length, page = `${RA}/game/${g.id}`, others = current.community?.data, site = { user: g.title, avatarURL: g.iconURL };
    const card = (className, open, key, by, ...body) => pressable(doc, `sra-tile ${className}`, open, key, ...body,
      el(doc, "div", { class: "sra-tile-by" }, by.avatarURL && el(doc, "img", { src: by.avatarURL, alt: "" }), el(doc, "div", {}, by.user)));
    const pic = (kind, src, caption) => el(doc, "div", { class: `sra-tile-pic ${kind}` }, el(doc, "img", { src, alt: "" }), el(doc, "img", { src, alt: "" }), el(doc, "div", {}, caption));
    const picture = (shape, src, caption) => src && card(shape, () => openRA(g.raURL), `picture:${caption}`, site, pic("", src, caption));
    const thumb = (x) => { if (!x.startsWith("<svg")) return el(doc, "img", { src: x, alt: "" }); const n = el(doc, "span"); n.innerHTML = x; return n; };
    const tile = (kind, icon, title, text, by, url) => card("", () => openRA(url), url, by, el(doc, "div", { class: "sra-tile-kind" }, kind),
      el(doc, "div", { class: "sra-tile-head" }, thumb(icon), el(doc, "div", { class: "sra-tile-title" }, title)), el(doc, "div", { class: "sra-tile-text" }, el(doc, "div", {}, text)));

    // The set's badges as one panorama, in as many columns as they fill: [columns, badges]. A PS3 game's hidden trophies have none.
    const colour = (r) => r.colour ?? r.badgeURL.replace("_lock.png", ".png"), shown = p.achievements.filter(colour);
    const [columns, badges] = [[10, 40], [9, 36], [8, 24], [6, 18], [5, 10]].find(([, n]) => shown.length >= n) ?? [], noun = isPS3(p) ? "trophies" : "achievements";
    const wall = columns && Object.assign(card("sra-pano", openPage, "wall", site, el(doc, "div", { class: "sra-tile-pic sra-wall", style: `grid-template-columns: repeat(${columns}, 1fr)` },
      shown.slice(0, badges).map((r) => el(doc, "img", { src: colour(r), alt: "" })), el(doc, "div", {}, `${total} ${noun}`))), { sraActions: { [BTN.OK]: isPS3(p) ? "View My Trophies" : "View My Achievements" } });
    const wallOf = (cards) => section(doc, "Community Content", ["AppDetailsSectionHasLabel"], el(doc, "div", { class: "sra-mosaic" }, cards));

    if (isPS3(p)) {
      const { about = {}, pictures: [art, ...shots] = [] } = current.ps3 ?? {};
      // Only to look at.
      const still = (src, caption, key) => { const n = card("sra-wide sra-still", () => {}, key, site, pic("", src, caption)); n.setAttribute("role", "img"); return Object.assign(n, { sraActions: { [BTN.OK]: null } }); };
      const cards = [wall,
        about.status && tile("RPCS3 Compatibility", NEWS_SVG, about.status, [RPCS3_STATUS[about.status], about.day && ` Since ${about.day}.`], site, about.url),
        art && still(art, "Artwork", "artwork"),
        ...shots.map((src, i) => src && still(src, "Your screenshot", `shot:${i}`)),
        about.forumURL && tile("Discussion", NEWS_SVG, "RPCS3 forum topic", "How the game runs for other players, and which settings they use.", site, about.forumURL),
        about.wikiURL && tile("Wiki", NEWS_SVG, "RPCS3 wiki page", "Known problems and recommended settings.", site, about.wikiURL)].filter(Boolean);
      return cards.length ? wallOf(cards) : wallOf([el(doc, "div", { class: "sra-message" }, "Nothing to show for this game yet.")]);
    }

    // A long comment gets a wide or a tall card, in turn.
    let long = 0;
    const comments = (others?.comments ?? []).map((x) => card(`sra-said${x.text.length > 280 ? long++ % 2 ? " sra-tall" : " sra-wide" : ""}`, () => openRA(`${page}/comments`), `comment:${x.user}:${x.at}`, x,
      el(doc, "div", { class: "sra-tile-kind" }, "Comment", el(doc, "span", {}, x.day)), el(doc, "div", { class: "sra-tile-text" }, el(doc, "div", {}, x.text.replace(/\s*\n\s*/g, "\n")))));
    const masters = (others?.masters ?? []).slice(0, 6).map((x) => card("", () => openRA(`${RA}/user/${encodeURIComponent(x.user)}`), `master:${x.user}`, x, pic("sra-emblem sra-gold", x.avatarURL, `Mastered ${x.day}`)));
    const best = allBoards(current.lb?.sets ?? []).filter((b) => b.top).slice(0, 8).map((b) => tile(b.kind === "time" ? "Best Time" : "Top Score", b.kind === "time" ? LB_TIME_SVG : LB_SCORE_SVG, b.title,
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
    const g = p.game, total = p.achievements.length, points = p.achievements.reduce((n, r) => n + r.points, 0), subsets = p.subsets?.length ?? 0;
    const about = isPS3(p) ? p.summary?.text ?? p.message : [total ? `${num(total)} achievement${total === 1 ? "" : "s"} worth ${num(points)} points on RetroAchievements${subsets ? `, and ${subsets} subset${subsets === 1 ? "" : "s"} with more` : ""}.` : p.message,
      g.players && `${num(g.players)} player${g.players === 1 ? " has" : "s have"} played this ${g.consoleName} game there.`].filter(Boolean).join(" ");
    const rows = isPS3(p) ? g.details.slice() : ["Developer", "Publisher", "Console", "Genre", "Released"].map((label) => g.details.find((d) => d.label === label)).filter(Boolean);
    if (p.summary && !isPS3(p)) rows.push({ label: "Points", value: pointsText(p) });
    const feature = (label, icon) => { const n = el(doc, "div", {}, el(doc, "span"), label); n.firstChild.innerHTML = icon; return n; };
    const nodes = [
      el(doc, "div", { class: c(N, "Description", "SectionContainer"), "data-sra-panel": "" }, el(doc, "div", { class: c(N, "GameDescription") }, about)),
      el(doc, "div", { class: c(N, "Stats", "SectionContainer"), "data-sra-panel": "" }, rows.map((d) => el(doc, "div", { class: c(N, "AssociationList") },
        el(doc, "div", { class: c(N, "Label") }, d.label === "Released" ? "Release Date:" : `${d.label}:`), el(doc, "div", { class: c(N, "Association") }, el(doc, "span", { class: c(N, "Name") }, d.value))))),
      el(doc, "div", { class: "sra-features", "data-sra-panel": "" },
        total > 0 && feature(isPS3(p) ? "Trophies" : "Achievements", '<img src="https://steamloopback.host/images/ico_achievements.png" alt="">'),
        current.lb?.sets?.length > 0 && feature("Leaderboards", LB_SCORE_SVG),
        subsets > 0 && feature("Subsets", SUBSETS_SVG),
        !isPS3(p) && !p.notice && !library.games.has(current.appid) && feature("Supported ROM", ROM_SVG)),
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
    if (!current || !p.game) return;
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

  const lbSummary = (doc, boards) => {
    const ranked = boards.filter((b) => b.mine), best = [...ranked].sort((a, b) => placing(a) - placing(b))[0];
    return el(doc, "div", { class: "sra-lb-summary" },
      el(doc, "div", { class: "sra-lb-summary-main" }, ranked.length
        ? [el(doc, "strong", {}, `Ranked on ${ranked.length}`), ` of ${num(boards.length)} leaderboard${boards.length === 1 ? "" : "s"}`]
        : `${num(boards.length)} leaderboard${boards.length === 1 ? "" : "s"} · set a score in the game to get ranked`),
      best && el(doc, "div", { class: "sra-lb-summary-best" }, "Best: ", el(doc, "span", { class: "sra-lb-accent" }, best.topPercent ? `Top ${best.topPercent}%` : rankText(best.mine.rank)),
        ` on ${best.title}`));
  };

  // Desktop: a Steam section under the achievements, the best placings first, then the full view.
  const LB_ROWS = 4;
  const leaderboardsSection = (doc, sets) => {
    const D = K.details(), boards = allBoards(sets).sort((a, b) => placing(a) - placing(b));
    const row = (b) => el(doc, "div", { class: "sra-lb-row" + (b.mine ? " sra-lb-ranked" : ""), role: "button", tabindex: "0", title: b.description,
        onclick: () => openLeaderboards(b.id), onkeydown: (e) => { if (e.key === "Enter") openLeaderboards(b.id); } },
      lbIcon(doc, b.kind),
      el(doc, "div", { class: "sra-lb-row-main" }, el(doc, "div", { class: "sra-lb-row-title" }, b.title),
        el(doc, "div", { class: "sra-lb-row-sub" }, sets.length > 1 ? `${b.setName} · ${b.description}` : b.description)),
      b.mine
        ? el(doc, "div", { class: "sra-lb-row-side" }, el(doc, "div", { class: "sra-lb-rank" }, rankText(b.mine.rank)),
          el(doc, "div", { class: "sra-lb-row-sub" }, [b.mine.score, b.topPercent && `Top ${b.topPercent}%`].filter(Boolean).join(" · ")))
        : el(doc, "div", { class: "sra-lb-row-side" }, el(doc, "div", { class: "sra-lb-record" }, b.top?.score ?? "No entries"),
          b.top && el(doc, "div", { class: "sra-lb-row-sub" }, `Record · ${b.top.user}`)));
    return section(doc, "Leaderboards", ["AppDetailsSectionHasLabel", "RightColumnSection"],
      el(doc, "div", { class: c(D, "Body") + " sra-lb-body" }, lbSummary(doc, boards), el(doc, "div", { class: "sra-lb-rows" }, boards.slice(0, LB_ROWS).map(row)),
        el(doc, "button", { class: c(K.button(), "AppDetailsButton", "BottomRight") + " " + steamButton, onclick: () => openLeaderboards() },
          boards.length > LB_ROWS ? `View All ${num(boards.length)} Leaderboards` : "View Leaderboards")));
  };

  // Big Picture: a row of board cards; A or X opens the board on RetroAchievements in Steam's browser.
  // A board as a card for controller rows (Big Picture's YOUR STUFF, the achievements page in Big Picture and Game Mode).
  const lbCard = (doc, b, open) => Object.assign(el(doc, "div", { class: "Panel Focusable sra-item sra-lb-card" + (b.mine ? " sra-lb-ranked" : ""), role: "button", tabindex: "0",
      "aria-label": b.title, onclick: open, onfocus: (e) => e.currentTarget.scrollIntoView({ block: "nearest", inline: "nearest" }) },
    el(doc, "div", { class: "sra-lb-card-head" }, lbIcon(doc, b.kind), b.mine && el(doc, "span", { class: "sra-lb-rank" }, rankText(b.mine.rank))),
    el(doc, "div", { class: "sra-lb-row-title" }, b.title),
    el(doc, "div", { class: "sra-lb-row-sub" }, b.mine ? [b.mine.score, b.topPercent && `Top ${b.topPercent}%`].filter(Boolean).join(" · ") : b.top ? `Record ${b.top.score} · ${b.top.user}` : "No entries yet")), { sraURL: b.url, sraBoard: b });
  const bpmLeaderboards = (doc, sets) => {
    const D = K.details(), boards = allBoards(sets).sort((a, b) => placing(a) - placing(b));
    return section(doc, "Leaderboards", ["AppDetailsSectionHasLabel", "RightColumnSection"],
      el(doc, "div", { class: c(D, "Body") + " sra-lb-body" }, lbSummary(doc, boards), carousel(doc, boards.map((b) => lbCard(doc, b, () => openRA(b.url))))));
  };

  // Steam's achievements page in Big Picture, and the same page in Game Mode's in-game menu: a strip of boards under the
  // summary, and under it the focused board's standings: your score, the place above yours, the top three and your neighbours.
  const stripData = new Map();  // appid → { sets } once loaded, {} while loading, { retry } after a failure: when to ask again
  const strip = { node: null, cleanups: [], appid: null };
  const steamBrowser = (url) => SteamClient.URL.ExecuteSteamURL(`steam://openurl/${url}`);
  const removeStrip = () => {
    strip.cleanups.reverse().forEach((fn) => { try { fn(); } catch (_) {} });
    strip.cleanups = [];
    strip.node?.remove();
    strip.node = null;
  };
  const stripSets = (appid) => {
    if (current?.appid === appid && current.lb?.sets) return current.lb.sets;
    const hit = stripData.get(appid);
    if (hit && !(Date.now() >= hit.retry)) return hit.sets;
    stripData.set(appid, {});
    (async () => {
      const shortcut = await steamUI.shortcut(appid);
      if (!shortcut.exe) return stripData.delete(appid);  // details not in yet: next tick asks again
      const panel = await call("getPanel", { shortcut }, 180000);
      if (isPS3(panel)) return stripData.set(appid, { sets: [] });
      if (panel?.state === "error") throw new Error(panel.message);
      if (panel?.state !== "matched") return stripData.set(appid, { sets: [] });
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
    detail.lastElementChild.replaceWith(el(doc, "div", { class: "sra-lb-standing" },
      ahead && el(doc, "div", { class: "sra-lb-next" }, el(doc, "span", { class: "sra-lb-you-label" }, "Next place up"), ` ${rankText(ahead.rank)} · ${ahead.score} by ${ahead.user}`),
      !rank && el(doc, "div", { class: "sra-lb-next" }, el(doc, "span", { class: "sra-lb-you-label" }, "No score yet"), " Your emulator submits it when you finish this challenge."),
      el(doc, "div", { class: "sra-lb-table" }, top.entries.map((e) => standingRow(doc, e)),
        around && el(doc, "div", { class: "sra-lb-gap" }, `${num(Math.max(0, around.entries[0]?.rank - top.entries.length - 1))} more`),
        around?.entries.map((e) => standingRow(doc, e)))));
  });
  const ensureStrip = (doc, appid) => {
    if (strip.node?.isConnected && strip.appid === appid && strip.node.ownerDocument === doc) return;
    removeStrip();
    const sets = stripSets(appid);
    if (!sets?.length) return;
    // Steam's page column: the header, then the block with the toggles, the search box and the list; the strip goes between them.
    let header = steamUI.findClass(doc, "SummaryHeading"), anchor = null;
    for (; header && !anchor; header = header.parentElement)
      for (let n = header.nextElementSibling; n && !anchor; n = n.nextElementSibling) if (n.querySelector("input[type=text]")) anchor = n;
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

  // The full view: boards down the left, the chosen board's standings on the right.
  const LB_PAGE = 50;
  const openLeaderboards = safe(async (selectId) => {
    const doc = desktopDoc();
    const sets = current?.lb?.sets, p = current?.payload;
    if (!doc || !sets?.length || !p?.game) return;
    ensureStyle(doc);
    const boards = allBoards(sets), cache = new Map();  // board id → { total, rows: Map(offset → entries) }
    const st = { filter: "all", query: "", selected: boards.find((b) => b.id === selectId) ?? [...boards].sort((a, b) => placing(a) - placing(b))[0], seq: 0 };
    const search = el(doc, "input", { class: "sra-input", type: "search", placeholder: "Search leaderboards", spellcheck: "false" });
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
    // Up and down move through the list, as in Steam's own lists.
    list.addEventListener("keydown", safe((e) => {
      if (e.key !== "ArrowDown" && e.key !== "ArrowUp") return;
      e.preventDefault();
      const shown = visible(), i = shown.indexOf(st.selected);
      select(shown[Math.max(0, Math.min(shown.length - 1, i + (e.key === "ArrowDown" ? 1 : -1)))]);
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
        if (mine === st.seq) table.replaceChildren(el(doc, "div", { class: "sra-error sra-lb-loading" }, "Couldn't reach RetroAchievements. Try again in a moment."));
        throw e;
      }
      if (mine !== st.seq) return;
      if (b.total == null) meta.append(el(doc, "span", {}, `${num(first.total)} entries`));
      main.querySelector(".sra-lb-podium-slot").replaceWith(podium(first.entries) ?? el(doc, "div"));
      table.replaceChildren();
      // Pages load as the list scrolls; a jump to your rank skips ahead to the page around it, with a marker for the rows in between.
      let next = 0, loading = false;
      const more = safe(async () => {
        if (loading || next >= first.total || mine !== st.seq) return;
        loading = true;
        try {
          const r = await page(b, next);
          if (mine !== st.seq) return;
          table.append(...r.entries.map(tableRow));
          next += LB_PAGE;
        } finally { loading = false; }
      });
      await more();
      main.onscroll = safe(() => { if (main.scrollTop + main.clientHeight > main.scrollHeight - 400) more(); });
      jump = safe(async () => {
        if (!b.mine?.rank) return;
        const offset = Math.floor((b.mine.rank - 1) / LB_PAGE) * LB_PAGE;
        if (offset >= next) {
          const r = await page(b, offset);
          if (mine !== st.seq) return;
          table.append(el(doc, "div", { class: "sra-lb-gap" }, `${num(offset - next)} more`), ...r.entries.map(tableRow));
          next = offset + LB_PAGE;
        }
        const me = table.querySelector(".sra-lb-me");
        me?.scrollIntoView({ block: "center", behavior: "smooth" });
        me?.classList.remove("sra-lb-flash"); void me?.offsetWidth; me?.classList.add("sra-lb-flash");
      });
    });
    let jump = () => {};

    const node = overlay(doc, el(doc, "div", { class: "sra-lb-dialog-title" }, el(doc, "img", { src: p.game.iconURL, alt: "" }),
      el(doc, "div", {}, el(doc, "div", {}, "Leaderboards"), el(doc, "div", { class: "sra-muted" }, p.game.title))),
      el(doc, "div", { class: "sra-lb-layout" }, el(doc, "div", { class: "sra-lb-side" }, el(doc, "div", { class: "sra-lb-side-top" }, search, tabs), list), main));
    node.firstElementChild.classList.add("sra-lb-dialog");
    drawTabs();
    drawList();
    drawBoard();
    list.focus();
  });

  // ---------------------------------------------------------------- overlays
  let closeOverlay = null;
  const overlay = (doc, title, ...body) => {
    closeOverlay?.();
    const onKey = safe((e) => {
      if (e.key !== "Escape") return;
      if (node.sraBack) {
        e.preventDefault();
        e.stopPropagation();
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
    const close = () => { node.remove(); doc.removeEventListener("keydown", onKey, true); closeOverlay = null; node.sraClosed?.(); };
    doc.addEventListener("keydown", onKey, true);
    doc.body.append(node);
    closeOverlay = close;
    return node;
  };

  const openChooser = async (consoleId) => {
    const doc = steamUI.doc();
    if (!doc || !current) return;
    const appid = current.appid, shortcut = current.shortcut;
    let consoles;
    try { consoles = await call("consoles", {}, 5000); } catch (e) {
      overlay(doc, "Choose game", el(doc, "div", { class: "sra-dialog-body" }, notRunning(doc, () => openChooser(consoleId))));
      throw e;
    }
    const select = el(doc, "select", {}, el(doc, "option", { value: "" }, "Choose a console"),
      consoles.map((c) => el(doc, "option", { value: String(c.id) }, c.name)));
    if (consoleId) select.value = String(consoleId);
    const input = el(doc, "input", { type: "search", placeholder: "Search games" });
    const results = el(doc, "div", { class: "sra-dialog-body" });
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
      if (mine !== seq) return;
      if (!hits.length) return say(input.value.trim() ? "No games found with this name." : "RetroAchievements has no games for this console yet.");
      results.replaceChildren(...hits.map((g) => el(doc, "div", { class: "sra-row sra-pick", onclick: async () => {
        let payload;
        try {
          payload = await call("chooseGame", { shortcut, gameId: g.gameId, consoleId: Number(select.value) });
        } catch (e) {
          log("error", `chooseGame: ${e?.message ?? e}`);
          results.replaceChildren(el(doc, "div", { class: "sra-error" }, "Couldn't save your choice. Try again."));
          return;
        }
        closeOverlay?.();
        syncLibrary();
        // A new page: a reply still on its way is about the game this one replaces.
        pages.delete(appid);
        if (current?.appid === appid) { pages.set(appid, current = { ...current, community: null, lb: null }); render(payload); }
      } }, el(doc, "img", { src: g.iconURL, alt: "" }),
        el(doc, "div", { class: "sra-row-main" }, el(doc, "div", { class: "sra-row-title" }, g.title)),
        el(doc, "div", { class: "sra-row-side" }, `${g.numAchievements} achievements`))));
    });
    input.addEventListener("input", safe(() => { clearTimeout(timer); timer = setTimeout(search, 300); }));
    select.addEventListener("change", search);
    overlay(doc, "Choose game", el(doc, "div", { class: "sra-search" }, select, input), results);
    input.focus();
    search();
  };

  // ---------------------------------------------------------------- desktop games and artwork
  const desktopDialog = (doc, title, style, ...body) => {
    const node = overlay(doc, title, ...body);
    const dialog = node.firstElementChild;
    dialog.classList.add("sra-desktop", style);
    dialog.setAttribute("role", "dialog");
    dialog.setAttribute("aria-modal", "true");
    dialog.setAttribute("aria-label", title);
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
  const isPS3Game = (it) => it.emulator === "rpcs3";
  const gameFile = (it) => it.id.startsWith("rpcs3:") ? it.statusText : it.id.startsWith("steam-") ? it.folder : it.id.split(/[\\/]/).pop();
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
        el(doc, "div", { class: "sra-row-main" }, heading, it.folder && el(doc, "div", { class: "sra-muted sra-cut", title: it.id }, gameFile(it))),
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
          if (it.appid) await setArt(it.appid, k, pick);
          const art = it.edit.art ??= {};
          if (reset && !it.appid) delete art[k]; else art[k] = pick;
          change(false);
        } catch (e) {
          report(pick?.url ? artError(e) : "Steam couldn't change this image.", () => { if (kind === k && grid.isConnected) apply(pick, reset); });
        } finally { saving = false; if (grid.isConnected) update(); }
      };
      const file = gameButton(doc, "Use my own image…", async () => {
        const k = kind;
        const pick = await call("chooseArtworkFile", { kind }, 600000);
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
    for (const id of [...steamAchievements.keys()]) if (!isPS3(seeded.get(id)?.payload)) feedSteam(id, null);
    for (const [id, s] of sessions) if (!s.local) sessions.delete(id);
    [stripData, lbFresh].forEach((kept) => kept.clear());
    forgetLibrary();
    syncPlaytimes();
    syncLibrary();
    pages.clear();
    if (current) startOver({ community: null, lb: null });
  };
  // The PS3's own trophies, out of its firmware's file (a PlayStation resource file, RCO): a compressed table with each picture's name, place
  // and size, then the pictures, compressed one by one. They're 100 x 100 in GIM files, as DXT5: 4 x 4 blocks of an alpha part and a colour part.
  const inflate = async (bytes) => new DataView(await new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream("deflate"))).arrayBuffer());
  const firmwareIcons = async (base64) => {
    const file = Uint8Array.from(atob(base64), (x) => x.charCodeAt(0)), head = new DataView(file.buffer);
    const table = await inflate(file.subarray(0xb0, 0xb0 + head.getUint32(0xa4)));
    const text = new TextDecoder("latin1").decode(table), names = head.getUint32(0x40) - 0xa4, pictures = head.getUint32(0x80);
    const icon = async (grade) => {
      const name = text.indexOf(`\0trophy128_tex_grade_${grade.toLowerCase()}\0`) + 1 - names;
      let at = 0;
      while (table.getUint32(at) !== 0x04010000 || table.getUint32(at + 4) !== name) at += 4;  // past the end throws
      const start = pictures + table.getUint32(at + 48), gim = await inflate(file.subarray(start, start + table.getUint32(at + 44)));
      const width = gim.getUint16(0x48), height = gim.getUint16(0x4a);
      if (gim.getUint16(0x44) !== 10 || width > 256 || height > 256) throw new Error("not a trophy in DXT5");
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
  let iconsAsked = 0;  // reading them takes a moment: an answer from before the switch was flipped again is dropped
  const loadTrophyIcons = async () => {
    const asked = ++iconsAsked;
    while (!appStore.m_bIsInitialized) await new Promise((r) => setTimeout(r, 500));  // RPCS3 may be known from the shortcuts alone
    const file = await call("ps3TrophyIcons", { shortcuts: await listShortcuts() });
    const icons = file ? await firmwareIcons(file).catch((e) => { log("error", `trophy icons: ${e?.message ?? e}`); return TROPHIES; }) : TROPHIES;
    if (asked !== iconsAsked) return;
    trophyIcons = icons;
    for (const doc of [steamUI.doc(), ...overlayDocs()]) { const s = doc?.querySelector("style[data-sra]"); if (s) s.textContent = cssText(); }
  };
  // RPCS3, its folder or its user is another one now: everything read from it is read again.
  let ps3Setup = 0;  // which one an answer is about
  const ps3Changed = async () => {
    ps3Setup++;
    for (const [id, v] of [...seeded]) if (isPS3(v.payload)) feedSteam(id, null);
    for (const [id, session] of sessions) if (session.local) sessions.delete(id);
    for (const id of localGames) forgetProgress(id);
    localGames.clear();
    pages.clear();
    if (current && (!current.payload || isPS3(current.payload))) startOver({ ps3: null });  // one that's still loading could be a PS3 game's
    else if (current) pages.set(current.appid, current);
    loadTrophyIcons().catch((e) => log("error", `trophy icons: ${e?.message ?? e}`));
    await syncPS3(await listShortcuts());
  };

  // navigator.clipboard exists in Steam's desktop window (checked 2026-11-09) but needs that window focused; execCommand is the fallback.
  const copyText = async (doc, area) => {
    try { await doc.defaultView.navigator.clipboard.writeText(area.value); return true; } catch (_) {}
    try { area.focus(); area.select(); return doc.execCommand("copy"); } catch (_) { return false; }
  };

  // The buttons outlive the app. Without this, a click on one while it isn't running did nothing.
  const notRunning = (doc, retry) => [el(doc, "div", { class: "sra-error" }, "Steam RetroAchievements isn't answering. Open the app, then try again."),
    el(doc, "div", { class: "sra-actions" }, el(doc, "button", { class: "sra-btn", onclick: retry }, "Try Again"))];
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
    let sections = new Map(), active = start;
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
      const s = await call("settings", { shortcuts: await listShortcuts() }).catch((e) => { body.replaceChildren(...notRunning(doc, draw)); throw e; });
      if (!node.isConnected) return;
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
        account.push(el(doc, "div", { class: "sra-actions sra-account" }, `Signed in as ${s.username}`,
          el(doc, "button", { class: "sra-btn", onclick: async () => { await call("signOut"); signedInChanged(); draw(); } }, "Sign Out")));
      } else {
        const user = el(doc, "input", { class: "sra-input", placeholder: "Your RetroAchievements username", autocomplete: "off", spellcheck: "false" });
        const key = el(doc, "input", { class: "sra-input", type: "password", placeholder: "Paste your Web API key", autocomplete: "off" });
        const error = el(doc, "div", { class: "sra-error" });
        const submit = el(doc, "button", { class: "sra-btn sra-primary", type: "submit" }, "Sign In");
        account.push(el(doc, "form", { onsubmit: async (e) => {
          e.preventDefault();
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
        account.push(el(doc, "div", { class: "sra-muted sra-account-note" }, "RPCS3 trophies work without signing in. Choose Add Games to get started."));
      }
      const accountPanel = section("account", "Account", s.username || "", account).panel;
      if (!s.username) accountPanel.querySelector(".sra-account-note").hidden = !s.ps3?.path;
      const library = [head(doc, "Activity"), el(doc, "div", { class: "sra-muted" }, "What shows in the Activity section. Applies to all games."), ...ACTIVITY_PARTS.map(([part, title, detail]) => {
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
      const emulatorError = el(doc, "div", { class: "sra-error", role: "alert" });
      const locate = async (e) => {
        emulatorError.textContent = "";
        const r = await call("locateEmulator", { emulator: e.id }, 600000);
        if (r.error) emulatorError.textContent = r.error;
        else if (r.path) { draw(); if (e.id === "rpcs3") safe(ps3Changed)(); }
      };
      section("emulators", "Emulators", s.emulators, [head(doc, "Emulators"), ...s.emulators.map((e) => el(doc, "div", { class: "sra-emulator", title: e.path ?? "" }, e.name,
        el(doc, "span", { class: e.installed ? "sra-ok" : "sra-muted" }, e.installed ? "Installed" : "Not found"),
        el(doc, "button", { class: "sra-link", "aria-label": `Locate ${e.name}`, onclick: () => locate(e) }, e.installed ? "Change…" : "Locate…"),
        e.chosen && el(doc, "button", { class: "sra-link", "aria-label": `Find ${e.name} automatically`, onclick: async () => { await call("forgetEmulator", { emulator: e.id }); draw(); if (e.id === "rpcs3") safe(ps3Changed)(); } }, "Find automatically"))), emulatorError]);
      if (s.ps3) {
        const ps3Error = el(doc, "div", { class: "sra-error", role: "alert" });
        const savePS3 = safe(async (change) => {
          ps3Error.textContent = "";
          const result = await call("configurePS3", change);
          if (result.error) { ps3Error.textContent = result.error; return; }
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
          const result = await call("configurePS3", { consoleIcons: icons.checked })
            .catch(() => ({ error: "Steam RetroAchievements isn't answering. Open the app, then try again." }));
          if (result.error) { ps3Error.textContent = result.error; icons.checked = !icons.checked; return; }
          iconsState.textContent = icons.checked ? "On" : "Off";
          await loadTrophyIcons();
        }) }), iconsState = el(doc, "span", {}, ps.consoleIcons && ps.firmware ? "On" : "Off");
        icons.checked = ps.consoleIcons && ps.firmware;
        icons.disabled = !ps.firmware;
        if (icons.checked && trophyIcons === TROPHIES) safe(loadTrophyIcons)();  // the firmware was installed since
        section("ps3", "PlayStation 3", ps, [head(doc, "PlayStation 3 trophies"),
          el(doc, "div", { class: "sra-muted" }, "Read locally from RPCS3. No RetroAchievements account required."),
          el(doc, "div", { class: "sra-line" },
            el(doc, "div", { class: "sra-row-main" }, "RPCS3 data folder",
              ps.path && el(doc, "div", { class: "sra-muted sra-cut", title: ps.path }, ps.path)),
            el(doc, "button", { class: "sra-link", onclick: safe(async () => {
              const { path } = await call("chooseFolder", {}, 600000);
              if (path) savePS3({ directory: path });
            }) }, "Choose folder…"),
            ps.custom && el(doc, "button", { class: "sra-link", onclick: () => savePS3({ directory: "" }) }, "Automatic")),
          el(doc, "label", { class: "sra-line" }, "Trophy profile", profiles),
          el(doc, "label", { class: "sra-line sra-toggle" }, el(doc, "div", { class: "sra-row-main" }, "Use the PS3's own trophy icons ", ...(ps.firmware ? ["Bronze", "Silver", "Gold", "Platinum"] : []).map((grade) => trophy(doc, grade)),
            el(doc, "div", { class: "sra-muted" }, ps.firmware ? "Read from the PS3 firmware you installed in RPCS3. Off uses the app's own."
              : "Install the PS3 firmware in RPCS3 to use its trophy icons.")), iconsState, icons),
          ps3Error]);
      }
      const appSwitch = (title, method, on, detail) => {
        const state = el(doc, "span", {}, on ? "On" : "Off");
        const input = el(doc, "input", { type: "checkbox", role: "switch", "aria-label": title, onchange: async () => {
          input.checked = await call(method, { on: input.checked }).catch(() => !input.checked);
          state.textContent = input.checked ? "On" : "Off";
        } });
        input.checked = on;
        return el(doc, "label", { class: "sra-line sra-toggle" }, el(doc, "div", { class: "sra-row-main" }, title, detail && el(doc, "div", { class: "sra-muted" }, detail)), state, input);
      };
      const app = [head(doc, "General"), appSwitch("Open at login", "setOpenAtLogin", s.openAtLogin),
        appSwitch("Keep Steam's debug port on after quitting", "setKeepDebugPort", s.keepDebugPort,
          "The app needs Steam's developer switch, which opens port 8080 on this computer. Turn this off to remove the switch when the app quits; Steam closes the port the next time it starts.")];
      if (s.updateVersion) {
        const note = el(doc, "span", { class: "sra-muted" }, `Version ${s.updateVersion} is available.`);
        const update = el(doc, "button", { class: "sra-btn", onclick: async () => {
          update.disabled = true;
          note.textContent = "Downloading the update…";
          const r = await call("installUpdate").catch(() => ({ error: "The update couldn't be installed." }));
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
      const ask = () => uninstall.replaceChildren(
        el(doc, "span", { class: "sra-muted" }, "This turns off Steam's debug switch and deletes your saved sign-in and cached data. On a Mac it also moves the app to the Trash; elsewhere, delete the program's folder afterwards. Games it added stay in your library. Restart Steam when it's done."),
        el(doc, "button", { class: "sra-btn sra-danger", onclick: async () => { await call("uninstall"); window.__sra.uninstall(); } }, "Uninstall"),
        el(doc, "button", { class: "sra-link", onclick: () => reset() }, "Cancel"));
      const reset = () => uninstall.replaceChildren(el(doc, "button", { class: "sra-btn", onclick: ask }, "Uninstall…"));
      reset();
      app.push(head(doc, "Uninstall"), uninstall);
      const appTab = section("app", "App", [s.openAtLogin, s.keepDebugPort, s.updateVersion], app).tab;
      appTab.replaceChildren("App");
      if (s.updateVersion) appTab.append(el(doc, "span", { class: "sra-update-dot", role: "img", "aria-label": "Update available", title: "Update available" }));
      if (!body.contains(menu) || menu.childElementCount !== sections.size) {
        const items = [...sections.values()];
        menu.replaceChildren(...items.map((item) => item.tab));
        body.replaceChildren(menu, ...items.map((item) => item.panel));
        select(sections.has(active) ? active : s.username ? "library" : "account");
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
    let consoles;
    try { consoles = await call("consoles", {}, 5000); } catch (e) {
      overlay(doc, "Add Games", el(doc, "div", { class: "sra-dialog-body" }, notRunning(doc, () => openAddGames())));
      throw e;
    }
    await editsLoaded;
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
    const st = { items: [], included: new Set(), consoleOverrides: {}, emulatorOverrides: {}, busy: false, added: [] };
    let node, selected, details, observer, visible = [], paused = false;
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
    const loadIcon = (it) => it?.iconPath && (it.icon ??= call("ps3Icon", { path: it.iconPath }).then((src) => {
      it.localIcon = src ?? undefined;
      if (src && it.row) update(it);
    }, (e) => log("error", `ps3Icon: ${e?.message ?? e}`)));
    // Its covers, made when the game is looked at or added: the background picture alone is megabytes.
    const loadLocalArt = (it) => it?.iconPath && !it.appid && (it.covers ??= (async () => {
      await loadIcon(it);
      if (!it.localIcon) return;
      it.localArt = await ps3Art(it.localIcon, it.backgroundPath && await call("ps3Icon", { path: it.backgroundPath }, 60000));
      if (it.row) update(it);
    })().catch((e) => log("error", `ps3 covers: ${e?.message ?? e}`)));
    const select = (name, options, value, onchange) => {
      const s = el(doc, "select", { class: "sra-input", "aria-label": name, onchange: () => onchange(s.value) },
        options.map(([v, label]) => el(doc, "option", { value: v }, label)));
      s.value = value;
      return s;
    };
    const choices = (it) => {
      const value = (text) => el(doc, "div", { class: "sra-value sra-cut", title: text }, text || "—");
      if (it.ra) return [value(it.consoleName), value(it.ra.total ? `${num(it.ra.unlocked)} of ${num(it.ra.total)}` : "")];
      const consoleCell = it.status === "chooseConsole"
        ? select("Console", [["", "Choose console…"], ...consoles.map((c) => [String(c.id), c.name])], "", (v) => {
          if (v) { st.consoleOverrides[it.folder] = Number(v); scan(); }
        }) : value(it.consoleName);
      const emulators = it.emulatorChoices;
      const emulatorCell = !it.appid && emulators.length > 1
        ? select("Emulator", emulators.map((c) => [c.id, c.name]), it.emulator ?? st.emulatorOverrides[it.consoleId], (v) => {
          st.emulatorOverrides[it.consoleId] = v; scan();
        }) : value(emulators.find((c) => c.id === it.emulator)?.name ?? emulators[0]?.name);
      return [consoleCell, emulatorCell];
    };
    const hint = (it) => it.status === "noEmulator" && el(doc, "div", { class: "sra-line sra-hint" },
      el(doc, "span", {}, it.statusText), link("Settings", settings));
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
      oninput: () => filterList(), onkeydown: (e) => { if (e.key === "ArrowDown") selected?.row.focus(); } });
    const all = el(doc, "input", { type: "checkbox", "aria-label": "Select all visible games", onchange: () => {
      for (const it of visible) if (it.status === "ready") {
        it.box.checked = all.checked;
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
    const bulk = link(BULK_TITLE, () => confirmDownload(), "download");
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
        if (it.id.startsWith("rpcs3:")) name.append(el(doc, "div", { class: "sra-muted sra-cut", title: it.statusText }, it.statusText));
        box.setAttribute("aria-label", it.ra ? `Show ${gameName(it)} in Steam's library` : `Add ${gameName(it)}`);
        if (it.ra) box.checked = shown(it);
        const src = artwork.on && (it.inView || it === selected || it.match) ? gameImage(it, "grid") : undefined;
        const loading = it.ra ? artwork.on && library.art.get(it.ra.gameId) === null && it.edit.art?.grid === undefined : artwork.on && !it.appid && !it.match && !paused && !it.failed && it.edit.art?.grid === undefined;
        const missing = artwork.on && !loading && !src && it.edit.art?.grid !== null;
        if (src !== last) {
          last = src;
          mini.replaceChildren(src ? el(doc, "img", { src, alt: "", onerror: () => {
            mini.replaceChildren(gameIcon(doc, "image"));
            if (ready) { state.textContent = "Image unavailable"; state.classList.add("sra-warn"); }
          } }) : gameIcon(doc, "image"));
        }
        mini.classList.toggle("sra-loading", loading && !src);
        state.textContent = it.ra ? shown(it) ? "In library" : "Hidden" : it.status === "noEmulator" ? /^In RetroArch/.test(it.statusText) ? "Core missing" : "No emulator" : it.emulator === "rpcs3" && (!artwork.on || src) ? it.appid ? "In Steam" : "Ready" : !artwork.on ? it.statusText : it.appid ? src ? "In Steam" : "No cover"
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
          if (e.key === "ArrowDown" || e.key === "ArrowUp") {
            e.preventDefault();
            const next = visible[visible.indexOf(it) + (e.key === "ArrowDown" ? 1 : -1)];
            if (next) { choose(next); next.row.focus({ preventScroll: true }); next.row.scrollIntoView({ block: "nearest" }); }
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
    const filterList = (focusId, keep = false) => {
      const term = filter.value.toLowerCase().trim(), items = [...st.items, ...playedItems()];
      listed = libraryIds();
      visible = items.filter((it) => !term || `${gameName(it)} ${it.consoleName ?? ""} ${it.id} ${isPS3Game(it) ? `ps3 rpcs3 ${it.statusText} ${it.folder}` : ""}`.toLowerCase().includes(term));
      const installed = visible.filter((it) => it.appid), fresh = visible.filter((it) => !it.appid && !it.ra), missing = visible.filter((it) => it.ra);
      visible = [...fresh, ...missing, ...installed];
      for (const it of items) it.inView = false;
      observer?.disconnect();
      const children = [];
      for (const [title, games] of [["Games to add", fresh], [null, missing], ["Already in Steam", installed]]) {
        if (!games.length) continue;
        children.push(el(doc, "div", { class: "sra-head sra-columns" }, title ? el(doc, "span", {}, `${title} · ${games.length}`) : playedTitle,
          !artwork.on && ["Console", title ? "Emulator" : "Achievements", "Status"].map((label) => el(doc, "span", {}, label)), !title && playedAll));
        for (const it of games) children.push(it.row ?? row(it));
      }
      if (!children.length && term) children.push(head(doc, "No games found"));
      drawPlayed();
      list.replaceChildren(...children);
      const next = visible.find((it) => it.id === (focusId ?? selected?.id)) ?? visible[0];
      if (!keep || next !== selected) choose(next);
      observer = new doc.defaultView.IntersectionObserver(safe((entries) => {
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
      for (const it of visible) observer.observe(it.row);
      drawFooter();
    };

    const folder = el(doc, "input", { class: "sra-input", placeholder: "Type a folder path", spellcheck: "false",
      onkeydown: (e) => { if (e.key === "Enter") addFolder(folder.value); } });
    const paths = el(doc, "div", { class: "sra-paths" });
    const addFolder = safe(async (path) => {
      path = path?.trim();
      if (!path) return;
      const r = await call("addRomFolder", { path });
      if (!r.error) { folder.value = ""; entry.hidden = true; }
      await scan(r.error ?? "");
    });
    const entry = line(folder, button("Add", () => addFolder(folder.value)),
      button("Browse…", async () => { const r = await call("chooseFolder", {}, 600000); if (r.path) await addFolder(r.path); }),
      link("Cancel", () => { entry.hidden = true; }));
    entry.classList.add("sra-folder-entry");
    entry.hidden = true;
    const folders = el(doc, "div", { class: "sra-folders" }, paths, bulk);
    const settings = () => openSettings(() => {
      notice.replaceChildren();
      paused = false;
      show(); scan();
    });
    const drawFolders = (rows) => {
      paths.replaceChildren(...rows.map((f) => line(gameIcon(doc, "folder"), el(doc, "span", { class: "sra-cut", title: f.path }, f.path),
        f.missing && el(doc, "span", { class: "sra-warn" }, "Not found"),
        link("Remove", async () => { await call("removeRomFolder", { path: f.path }); await scan(); }))),
        button("Add folder…", () => { entry.hidden = false; folder.focus(); }, "plus"));
      entry.hidden = !!rows.length;
    };
    let scanId = 0;
    const scan = safe(async (text = "") => {
      const mine = ++scanId;
      st.busy = true;
      drawFooter("Scanning…");
      try {
        const r = await call("scanGames", { shortcuts: [...await listShortcuts(), ...st.added],
          consoleOverrides: st.consoleOverrides, emulatorOverrides: st.emulatorOverrides }, 180000);
        if (mine !== scanId || !layout.isConnected) return;
        drawFolders(r.folders);
        const old = new Map(st.items.map((it) => [it.id, it]));
        st.items = r.items;
        for (const it of st.items) it.edit = it.appid ? old.get(it.id)?.appid === it.appid ? old.get(it.id).edit : {} : artwork.edits.get(it.id) ?? {};
        // New ones start checked; not one that was just removed from Steam.
        st.included = new Set(st.items.filter((it) => it.status === "ready" && (st.included.has(it.id) || (it.id !== removed && !["ready", "alreadyInSteam"].includes(old.get(it.id)?.status)))).map((it) => it.id));
        filterList();
        if (!text && !st.items.length) text = "No ROMs found in these folders.";
        if (node.firstElementChild.firstElementChild.contains(doc.activeElement) || doc.activeElement === doc.body) (selected?.row ?? folder).focus();
      } catch (e) {
        text = "The scan didn't finish. Open Settings and choose Copy Diagnostics if it happens again.";
        throw e;
      } finally {
        if (mine === scanId) { st.busy = false; drawFooter(text); }
      }
    });
    const show = () => {
      const choice = select("Show in library", [["0", "Installed only"], ["1", "All RetroAchievements games"]], library.on ? "1" : "0", (v) => setLibrary(v === "1"));
      const shows = el(doc, "label", { class: "sra-lib sra-line" }, "Show in library", choice);
      const drawStatus = () => { status.textContent = library.status || (library.on ? LIBRARY_TEXT : ""); };
      drawStatus();
      for (const it of played.values()) it.row = null;  // artwork may have been switched on or off since
      folders.replaceChildren(paths, artwork.on ? bulk : line(el(doc, "span", { class: "sra-muted" }, "Artwork downloads off"), link("Turn on", () => {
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
      node.sraClosed = () => { observer?.disconnect(); library.onstatus = library.onart = null; };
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
      const running = () => (SteamUIStore.RunningApps ?? []).some((a) => a.appid === it.appid);
      if (running()) {
        const back = button("Back", () => returnToList());
        node = small("Remove from Steam", [heading(`${gameName(it)} is running`), "Close the game, then remove it from Steam."], back);
        node.sraBack = () => { returnToList(); return true; };
        return back.focus();
      }
      const cancel = button("Cancel", () => returnToList());
      const confirm = gameButton(doc, "Remove from Steam", () => { if (running()) return confirmRemove(it); confirm.disabled = cancel.disabled = true; node.sraBack = () => true; removeGame(it); }, "sra-btn sra-danger");
      node = small("Remove from Steam", [heading(`Remove ${gameName(it)} from Steam?`),
        `Steam forgets the game, with the name and artwork you gave it. ${isPS3Game(it) ? "The game itself and your trophies stay in RPCS3." : "The ROM file and your RetroAchievements progress stay."}`], cancel, confirm);
      node.sraBack = () => { returnToList(); return true; };
      cancel.focus();
    };
    const removeGame = safe(async (it) => {
      const { appid } = it, open = steamUI.appid(steamUI.surface()) === appid;
      const overview = appStore.GetAppOverviewByAppID(appid), collections = collectionStore.userCollections.filter((c) => c.bAllowsDragAndDrop && c.apps.has(appid));
      leaveGamePage([appid]);
      // What Steam's own "Remove non-Steam game from your library" does, but the collections only once the game is gone.
      safe(() => SteamClient.Apps.RemoveShortcut(appid))();
      for (let i = 0; i < 50 && appStore.m_mapApps.has(appid); i++) await new Promise((done) => setTimeout(done, 100));
      const gone = !appStore.m_mapApps.has(appid);
      if (gone) safe(() => collections.forEach((c) => c.AsDragDropCollection().RemoveApps([overview])))();
      if (gone && isPS3Game(it)) {
        feedSteam(appid, null);
        forgetProgress(appid);
        localGames.delete(appid);
        for (const [kind] of ART_KINDS) markOwn(appid, kind, false);
      }
      st.added = st.added.filter((s) => s.appid !== appid);
      syncLibrary();  // a game played on RetroAchievements gets its Install button back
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
            const shortcut = { ...it.shortcut, name: text };
            const [r] = await addShortcuts([shortcut]);
            if (r.error || !r.appid) { errors.push(`${text}: ${r.error || "Steam couldn't add this game."}`); continue; }
            // Steam can take a few seconds to include the new shortcut in its own list.
            st.added.push({ ...shortcut, appid: r.appid });
            it.appid = r.appid;
            it.status = "alreadyInSteam";
            if (!isPS3Game(it)) it.statusText = "Already in Steam";
            st.included.delete(it.id);
            artwork.edits.delete(it.id);
            done++;
            const result = await dressGame(r.appid, text, { ...it.edit, artTitle: it.artTitle, ps3: isPS3Game(it) });
            if (isPS3Game(it)) {
              syncPS3([{ ...shortcut, appid: r.appid }]);
              for (const [kind, src] of Object.entries({ icon: it.localIcon, ...it.localArt })) {
                if (!src || it.edit.art?.[kind] !== undefined || (artwork.on && !result.missing.includes(kind))) continue;
                const [, ext, data] = /^data:image\/(\w+);base64,(.*)$/s.exec(src);
                await setArt(r.appid, kind, { ext: ext.replace("jpeg", "jpg"), data, own: true });
                result.missing = result.missing.filter((k) => k !== kind);
              }
            }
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
  const playtimes = new Map((() => { try { return JSON.parse(localStorage.getItem(PLAYTIMES_KEY)) ?? []; } catch (_) { return []; } })());  // appid → playtimes row
  const applyOverview = (ov) => {
    const t = playtimes.get(ov?.appid);
    if (!t) return;
    const last = Math.max(t.lastPlayed, ov.rt_last_time_played || 0);  // a launch through Steam can be newer than RA's last play
    if (ov.minutes_playtime_forever !== t.minutes) ov.minutes_playtime_forever = t.minutes;
    if (ov.minutes_playtime_last_two_weeks !== t.twoWeeks) ov.minutes_playtime_last_two_weeks = t.twoWeeks;  // Recent Games' "Last two weeks"
    if (ov.rt_last_time_played !== last) ov.rt_last_time_played = last;
    if ((ov.rt_recent_activity_time || 0) < last) ov.rt_recent_activity_time = last;
  };
  const applyDetails = (appid) => {
    const t = playtimes.get(appid), a = steamAchievements.get(appid), data = appDetailsStore.m_mapAppData.get(appid), d = data?.details;
    if (!d || (!t && !a)) return;
    const minutes = t?.minutes ?? d.nPlaytimeForever, last = t ? Math.max(t.lastPlayed, d.rtLastTimePlayed || 0) : d.rtLastTimePlayed;
    // A new object: the play bar redraws when the details are replaced, not when a field changes.
    if (d.nPlaytimeForever !== minutes || d.rtLastTimePlayed !== last || (a && d.achievements !== a)) {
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
  const setProgress = (appid, r) => { progress.set(appid, { unlocked: r.unlocked, total: r.total, ps3: r.ps3 }); applyProgress(appid); };
  // Steam answers for the shortcut itself again.
  const forgetProgress = (appid) => { progress.delete(appid); progressCache()?.delete(appid); };
  // A matched game's achievements go into Steam's own stores too, so Steam draws them like a Steam game's: its achievements
  // page, the overlay's Achievements button and window, the play bar's count (docs/steam-internals.md Q16, Q20).
  const steamAchievements = new Map();  // appid → details.achievements (the main set): what the overlay and Game Mode menus check
  const describe = (r) => r.grade ? [r.group, r.description].filter(Boolean).join(" · ") : `${r.missable ? "Missable: " : ""}${r.description} (${r.points} ${r.points === 1 ? "point" : "points"})`;
  const toRows = (sp) => sp?.state !== "matched" ? [] : sp.achievements.map((r) => ({ strID: String(rowKey(r)), strName: r.title, strDescription: describe(r),
    bAchieved: r.unlocked, rtUnlocked: r.unlockedAt ?? 0, strImage: r.badgeURL + (r.unlocked && r.hardcore ? "#hardcore" : ""), bHidden: false,
    flMinProgress: 0, flCurrentProgress: 0, flMaxProgress: 0, flAchieved: r.grade ? undefined : r.rarity ?? 0 }));
  // Steam's achievements views read three cached queries per game. A shortcut's hold Steam's empty answers: ours replace them,
  // with the subsets as achievement sets. The URL fragment marks hardcore unlocks for cssText's gold frame; Steam has no field for it.
  const seeded = new Map();  // appid → { payload, entries: [[queryKey, data]] }
  const seedOf = (appid, p, steamid) => {
    // Only the sets that count: with anything unlocked, Steam adds every listed set's locked achievements to the total.
    const sets = counted(p), rows = sets.flatMap((sp) => sp.achievements), key = ["achievements", appid];
    // A trophy's grade goes the same way, for the icon before its description.
    const icon = (r, locked) => r.grade ? `${r.badgeURL}#${r.grade.toLowerCase()}` : r.badgeURL.replace(/(_lock)?\.png$/, locked ? "_lock.png" : ".png") + (!locked && r.unlocked && r.hardcore ? "#hardcore" : "");
    const schema = { appid, language: "english", schema_hash: 1, schema_version: 1, groups: sets.map((sp, g) => ({
        id: g, name: g ? `${subsetName(sp)} subset` : "", archived: false, ispublic: true, developeronly: false, dlcappid: 0, order: g,
        achievements: sp.achievements.map((r) => ({ internal_key: rowKey(r), api_name: String(rowKey(r)), name: r.title, description: describe(r), hidden: false, archived: false,
          icon_achieved: icon(r, false), icon_unachieved: icon(r, true), groupid: g, min_progress: 0, max_progress: 0 })) })) };
    return [
      [[...key, "schema"], schema], [[...key, "schema_v2"], schema],  // the name before and since client 1797451042
      [[...key, "globalpercentages"], { percentages: isPS3(p) ? {} : Object.fromEntries(rows.map((r) => [r.id, r.rarity ?? 0])) }],
      [[...key, "user_achievements", steamid], { appid, steamid, schema_hash: 1,
        achievements: Object.fromEntries(rows.map((r) => [rowKey(r), { internal_key: rowKey(r), unlocked: r.unlocked, unlock_time: r.unlockedAt ?? 0, progress: 0 }])),
        groups: Object.fromEntries(sets.map((sp, g) => {
          const done = earnedIn(sp), complete = done > 0 && done === sp.achievements.length;
          return [g, { groupid: g, is_achievable: true, completed_achievements: done, is_completed: complete,
            time_completed: complete ? Math.max(...sp.achievements.map((r) => r.unlockedAt ?? 0)) : 0 }];
        })) }],
    ];
  };
  // Each tick: Steam drops an unwatched entry after 5 minutes and restores its own answer at startup, so ours go back in.
  const applySeed = (appid) => {
    const qc = steamUI.queryClient();
    for (const [queryKey, data] of qc ? seeded.get(appid)?.entries ?? [] : []) {
      const q = qc.getQueryCache().build(qc, qc.defaultQueryOptions({ queryKey, gcTime: Infinity }));
      if (q.state.data === data) continue;
      q.cancel({ silent: true });  // Steam's own request, which would land on top of ours
      // setState, not setQueryData: Steam saves "success" updates to its disk cache, and ours don't belong there.
      // Dated far ahead, so Steam never finds it stale and asks its servers again; a new date makes its summaries recompute.
      q.setState({ data, status: "success", fetchStatus: "idle", error: null, dataUpdatedAt: Date.now() + 1e12 });
    }
  };
  // Steam answers for the shortcut itself again.
  const unseed = (appid) => { if (seeded.delete(appid)) steamUI.queryClient()?.removeQueries({ queryKey: ["achievements", appid] }); };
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
  // Missing art (including a secret trophy) gets a neutral cup, never a spoiler.
  const cup = "data:image/svg+xml," + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect width="64" height="64" fill="#243445"/><path fill="#8299ae" d="M16 12h32v4h8v6q0 12-14 13l-7 5v7h8v5H21v-5h8v-7l-7-5Q8 34 8 22v-6h8zm0 8h-4q0 9 7 10zm32 0-3 10q7-1 7-10z"/></svg>');
  const feedSteam = (appid, p) => {
    const store = steamUI.achievementStore();
    if (!store || p?.state === "error") return;  // a failed fetch keeps what Steam already shows
    const page = pages.get(appid);
    if (page && page !== current) page.payload = p;  // its overlay, or a late answer: the page opens with it
    const steamid = window.App?.m_CurrentUser?.strSteamID, main = steamid ? toRows(p) : [];  // the queries are kept per Steam account
    if ((!main.length && !steamAchievements.has(appid)) || seeded.get(appid)?.payload === p) return;
    const achieved = main.filter((r) => r.bAchieved), unachieved = main.filter((r) => !r.bAchieved);
    const byID = (list) => Object.fromEntries(list.map((r) => [r.strID, r]));
    if (main.length) {
      hookToolbarButton();
      seeded.set(appid, { payload: p, entries: seedOf(appid, p, steamid) });
      applySeed(appid);
      // The old store: the overlay's Game Overview still lists recent unlocks from it.
      store.m_mapMyAchievements.set(appid, { data: { achieved: byID(achieved), unachieved: byID(unachieved), hidden: {} } });
      store.m_mapGlobalAchievements.set(appid, { data: isPS3(p) ? {} : Object.fromEntries(main.map((r) => [r.strID, r.flAchieved])) });
    } else {
      unseed(appid);
      store.m_mapMyAchievements.delete(appid);
      store.m_mapGlobalAchievements.delete(appid);
    }
    steamAchievements.set(appid, { nTotal: main.length, nAchieved: achieved.length, vecHighlight: achieved, vecUnachieved: unachieved, vecAchievedHidden: [] });
    applyDetails(appid);
    setProgress(appid, { unlocked: achieved.length, total: main.length, ps3: isPS3(p) });
  };
  // Steam's "Show Global Stats" switch does nothing for local trophies. Its label is translated, so it's the first of the two side
  // by side (not found by the search box: the overlay's narrow window folds that into an icon). Steam can reuse the page for another
  // game, which gets it back. Our own dialogs' switches are inputs.
  const hideGlobalStats = (doc, appid) => {
    if (!doc) return;
    if (!isPS3(seeded.get(appid)?.payload)) return doc.querySelectorAll("[data-sra-nostats]").forEach((n) => { n.style.display = ""; n.removeAttribute("data-sra-nostats"); });
    for (const s of doc.querySelectorAll("[role=switch]:not(input)")) {
      const row = s.parentElement, both = row?.parentElement;
      if (both?.children.length !== 2 || both.firstElementChild !== row || both.lastElementChild.querySelectorAll("[role=switch]").length !== 1) continue;
      row.style.display = "none";
      row.setAttribute("data-sra-nostats", "");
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
    const shortcut = await steamUI.shortcut(appid);
    if (shortcut.exe) feedSteam(appid, await askPanel(method, shortcut));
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
  const localGames = new Set();
  const syncPS3 = safe(async (shortcuts) => {
    for (const r of await call("ps3Progress", { shortcuts }, 180000)) {
      localGames.add(r.appid);
      if (r.total) setProgress(r.appid, { ...r, ps3: true }); else forgetProgress(r.appid);
    }
  });
  const syncPlaytimes = safe(async (only) => {
    let rows, unread;  // Steam didn't give the unread ones' details in time: they keep what they have
    try {
      const shortcuts = only ? [only] : await listShortcuts();
      // Independent of account/network availability. Never replace Steam playtime with zero.
      syncPS3(shortcuts);
      unread = new Set(shortcuts.filter((s) => !s.exe).map((s) => s.appid));
      rows = (await call("playtimes", { shortcuts }, 600000)) ?? [];
    } catch (e) { retryPlaytimes(); throw e; }
    if (!only) for (const id of playtimes.keys()) if (!unread.has(id) && !rows.some((r) => r.appid === id)) rows.push({ appid: id, minutes: 0, lastPlayed: 0, twoWeeks: 0 });
    if (rows.some((r) => r.failed)) retryPlaytimes();
    for (const r of rows) if (!r.failed) applyPlaytime(r);
    for (const r of rows) if (r.total === undefined) playtimes.delete(r.appid);  // put back to none once; Steam's own answer from then on
    try { localStorage.setItem(PLAYTIMES_KEY, JSON.stringify([...playtimes])); } catch (_) {}
  });
  const applyPlaytime = (r) => {
    playtimes.set(r.appid, r);
    applyOverview(appStore.GetAppOverviewByAppID(r.appid));
    applyDetails(r.appid);
    r.total === undefined ? forgetProgress(r.appid) : setProgress(r.appid, r);
  };
  // shortcut: a game played on another device shows up at the next hourly sync
  const playtimeInterval = setInterval(() => { syncPlaytimes(); syncLibrary(); }, 3600000);
  let playtimesSynced = false;

  // ---------------------------------------------------------------- All Games in Big Picture (docs/steam-internals.md Q19)
  // Big Picture leaves every shortcut out of All Games. X on its Non-Steam tab opens a menu that puts the matched ones back.
  const ALL_GAMES_KEY = "sra-show-in-all-games";
  let showInAllGames = localStorage.getItem(ALL_GAMES_KEY) === "1";
  let allGames = null;  // the hook: what to put back on dispose, and `extra`, an observable list so Steam redraws All Games when it changes
  const syncAllGames = () => {
    if (!allGames && !hookAllGames()) return;
    const want = showInAllGames ? [...progress].filter(([, r]) => r.total > 0).map(([id]) => id) : [];
    if (want.join() !== allGames.extra.get().join()) allGames.extra.set(want);
  };
  const hookAllGames = () => {
    const admin = Object.getOwnPropertySymbols(collectionStore).find((s) => s.description === "mobx administration");
    const computed = collectionStore[admin]?.values_?.get("allGamesCollection"), observable = steamUI.observable();
    let proto = Object.getPrototypeOf(appStore.m_mapApps.values().next().value ?? {});
    while (proto && !Object.prototype.hasOwnProperty.call(proto, "BIsShortcut")) proto = Object.getPrototypeOf(proto);
    if (!computed?.derivation || !observable || !proto) return false;
    const derivation = computed.derivation.sraOriginal ?? computed.derivation, isShortcut = proto.BIsShortcut.sraOriginal ?? proto.BIsShortcut;
    const extra = observable.box([], { deep: false });
    // Steam builds All Games by dropping whatever BIsShortcut() says; only during that build, the listed games aren't shortcuts.
    // Nothing may be written to Steam's stores in here: this runs inside a MobX computed.
    let letThrough = null;
    proto.BIsShortcut = function () { return letThrough?.includes(this.appid) ? false : isShortcut.call(this); };
    proto.BIsShortcut.sraOriginal = isShortcut;
    computed.derivation = function () {
      letThrough = extra.get();
      try { return derivation.call(this); } finally { letThrough = null; }
    };
    computed.derivation.sraOriginal = derivation;
    allGames = { computed, derivation, proto, isShortcut, extra };
    computed.trackAndCompute();  // Steam built the list before this hook: this run makes it depend on `extra`
    return true;
  };
  // Steam's context menu with on/off rows, for a controller. `back` finds what gets focus when it closes.
  const openToggleMenu = (doc, host, rows, back, note) => {
    closeOverlay?.();
    ensureStyle(doc);
    const M = steamUI.classes("BasicContextMenuModal", "BasicContextMenuContainer", "contextMenuItem"), nav = [], focused = c(M, "Focused").split(" ").filter(Boolean);
    const items = rows.map((row) => {
      const item = el(doc, "div", { class: `${c(M, "contextMenuItem")} contextMenuItem Panel sra-item sra-menu-row`, role: "menuitemcheckbox", tabindex: "0",
        onfocus: () => item.classList.add(...focused), onblur: () => item.classList.remove(...focused), onclick: () => { row.toggle(); draw(); } });
      const draw = () => { item.replaceChildren(el(doc, "span", {}, row.label), el(doc, "span", {}, row.on() ? "On" : "Off")); item.setAttribute("aria-checked", String(row.on())); };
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
    takeFocus(registerNav(doc, node, nav, { [BTN.OK]: "Toggle", [BTN.CANCEL]: "Close", [BTN.SECONDARY]: null })[0]);
  };
  const openNonSteamMenu = (doc, host) => openToggleMenu(doc, host, [{ label: "Show in All Games", on: () => showInAllGames, toggle: () => {
    showInAllGames = !showInAllGames;
    localStorage.setItem(ALL_GAMES_KEY, showInAllGames ? "1" : "0");
    syncAllGames();
  } }]);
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
    on: localStorage.getItem(LIBRARY_ON_KEY) === "1", rows: stored(LIBRARY_KEY), removed: new Set(stored(LIBRARY_REMOVED_KEY)),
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
  const hookLibrary = (owner, name, make) => {
    const now = owner?.[name], own = Object.prototype.hasOwnProperty.call(owner ?? {}, name);
    if (typeof now !== "function") return log("error", `Steam's ${name} not found`);
    const real = now.sraOriginal ?? now;
    owner[name] = make(real);
    owner[name].sraOriginal = real;
    libraryHooks.push(() => { if (own) owner[name] = real; else delete owner[name]; });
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
    localStorage.setItem(LIBRARY_REMOVED_KEY, JSON.stringify([...library.removed]));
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
    open.onupgradeneeded = () => open.result.createObjectStore("edits");
    open.onerror = () => reject(open.error);
    open.onsuccess = () => {
      const db = open.result, tx = db.transaction("edits", mode), requests = act(tx.objectStore("edits"));
      tx.oncomplete = () => { db.close(); resolve(requests); };
      tx.onabort = () => { db.close(); reject(tx.error); };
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
  let artWorkers = 0, artPausedUntil = 0;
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
            // A rate limit or no network: every game would hit it, so all of them wait and ask again when next drawn.
            artPausedUntil = Date.now() + 60000;
            for (const [waiting, q] of [next, ...artQueue.splice(0)]) {
              library.art.delete(q.gameId);
              if (q !== r) library.onart?.(q.gameId);
              if (waiting !== id && library.games.has(waiting)) appStore.m_mapApps.set(waiting, libraryOverview(waiting, library.games.get(waiting)));  // back to the box art
            }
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
      rt_custom_image_mtime: 1,  // "has custom images": without it Steam's page never places the logo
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
    const changed = [...want].filter(([id, row]) => !appStore.m_mapApps.has(id) || JSON.stringify(library.games.get(id)) !== JSON.stringify(row));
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
    localStorage.setItem(LIBRARY_KEY, JSON.stringify(rows));
    applyLibrary();
    libraryStatus(rows.length ? LIBRARY_TEXT
      : (await call("settings")).username ? "You've already added every game you've played on RetroAchievements." : "Sign in to RetroAchievements first, with the RetroAchievements button.");
  });
  // Another account's games, and the ones it hid, aren't this one's.
  const forgetLibrary = () => {
    library.seq++;
    library.rows = [];
    library.removed.clear();
    [LIBRARY_KEY, LIBRARY_REMOVED_KEY].forEach((key) => localStorage.removeItem(key));
    applyLibrary();
  };
  const setLibrary = (on) => {
    if (library.on === on) return;
    library.on = on;
    localStorage.setItem(LIBRARY_ON_KEY, on ? "1" : "0");
    libraryStatus("");
    applyLibrary();
    syncLibrary();
  };
  // A shortcut added or removed anywhere in Steam changes which games are missing.
  const watchShortcuts = () => {
    const others = appStore.m_mapApps.size - library.games.size;
    if (library.shortcuts !== null && library.shortcuts !== others) { clearTimeout(library.timer); library.timer = setTimeout(() => syncLibrary(), 5000); }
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
      el(doc, "div", {}, el(doc, "div", { class: "sra-row-title" }, row.title), el(doc, "div", { class: "sra-muted" }, row.consoleName))), body, footer);
    // `items` can be chosen with the mouse, Enter or a controller's A.
    const show = (nodes, foot = []) => {
      nav.splice(0).reverse().forEach((fn) => { try { fn(); } catch (_) {} });
      body.replaceChildren(...nodes.filter(Boolean));
      footer.replaceChildren(...foot);
      footer.style.display = foot.length ? "" : "none";
      if (bpm) takeFocus(registerNav(doc, node, nav, { [BTN.OK]: "Select", [BTN.CANCEL]: "Close" })[0]);
    };
    const pick = (title, detail, side, onclick) => el(doc, "div", { class: "sra-row sra-pick sra-item", role: "button", tabindex: "0", onclick,
        onkeydown: (e) => { if (e.key === "Enter") onclick(); }, onfocus: (e) => e.currentTarget.scrollIntoView({ block: "nearest" }) },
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
      ], bpm ? [] : [muted(items.length ? "Not in the list?" : "Pick the game's ROM file."), el(doc, "button", { class: "sra-btn", onclick: async () => {
        const r = await call("chooseRomFile", {}, 600000);
        if (r.path && node.isConnected) check(r.path);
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
      if (added.error) { if (mine === seq) failed("Adding the game", added.error); return; }
      dressGame(added.appid, row.title, edit);  // not awaited: art never holds up the add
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

  // ---------------------------------------------------------------- navigation
  const load = safe(async (appid, method) => {
    const page = current, shortcut = await steamUI.shortcut(appid);
    if (current !== page || page?.appid !== appid) return;
    // Steam's details didn't arrive in time: try the page again on the next tick rather than calling it "not an emulator".
    if (!shortcut.exe) { lastAppid = null; return; }
    current.shortcut = shortcut;
    // The first match of a disc image can take a while (hashing, game lists): say so after 20 s, but keep waiting for the reply.
    const slow = setTimeout(safe(() => {
      if (current !== page || page.payload) return;
      const ps3 = /rpcs3/i.test(shortcut.exe + shortcut.launchOptions);
      render({ state: "error", provider: ps3 ? "rpcs3" : undefined, message: ps3 ? "Still reading this game’s files…" : "Couldn't reach RetroAchievements.", achievements: [] });
    }), 20000);
    let payload;
    try {
      payload = await askPanel(method, shortcut, { artwork: false });
      // A PS3 game's trophies are read in no time, its pictures aren't: they follow, and only when there's something new to show.
      if (isPS3(payload) && payload.game) {
        if (current !== page || same(page.payload, payload)) return;
        if (!page.payload) render(Object.assign(payload, { bare: true }));
        payload = await askPanel(method, shortcut);
      }
    } catch (e) {
      log("error", e?.message ?? e);
      return;
    } finally {
      clearTimeout(slow);
    }
    // The app's saved copy, with a fresh one on its way (`update`): what the page kept from the last visit is at least as new.
    if (method === "getPanel" && payload.updatedText && page.payload?.game && page.payload.game.id === payload.game?.id) return;
    // Drop replies for an account that signed out. One for a page we've left is kept for the next visit.
    if (current === page) { if (!same(page.payload, payload)) render(payload); }
    else if (pages.get(appid) === page && payload.state !== "error") page.payload = payload;
  });

  let lastDoc = null, lastAppid = null, wasInFront = true;
  // `moved`: Steam's history just changed, and the page on screen is still the one being left.
  const followPage = (surface, moved) => {
    const doc = surface.doc, appid = steamUI.appid(surface);
    // A shortcut's overview can load after its page opens (Steam just started, or the game was just added).
    if (appid !== lastAppid || doc !== lastDoc || (!current && appid && steamUI.isShortcut(appid))) {
      const leaving = moved && lastAppid && doc === lastDoc ? steamUI.panelHost(doc, surface.bpm) : null;
      lastDoc?.querySelectorAll?.("[data-sra-panel]").forEach((n) => n.remove());
      lastDoc = doc;
      lastAppid = appid;
      removePanel();
      closeOverlay?.();
      current = null;
      if (!appid || !steamUI.isShortcut(appid)) return;
      const seen = pages.get(appid), page = current = { appid, bpm: surface.bpm, shortcut: seen?.shortcut ?? null, payload: seen?.payload ?? null, leaving,
        lb: seen?.lb?.sets ? { seen: seen.lb.key ?? seen.lb.seen, sets: seen.lb.sets } : null,
        community: seen?.community ? { gameId: seen.community.gameId, data: seen.community.data } : null,
        ps3: seen?.ps3 ? Object.assign(seen.ps3, { asked: false }) : null };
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
    }));
  };
  // Every 500 ms, each on its own: a Steam update that breaks one part must not take the others, or the buttons, with it.
  const parts = [hookOverviews, () => {
    // The library waits for the playtimes: both identify every ROM, and the second time comes from the app's cache.
    if (!playtimesSynced && appStore.m_bIsInitialized) { playtimesSynced = true; playtimes.forEach(applyPlaytime); applyLibrary(); Promise.resolve(syncPlaytimes()).then(() => syncLibrary()); }
    if (library.on && playtimesSynced) watchShortcuts();
  }, () => {
    if (current) applyDetails(current.appid);  // Steam replaces a page's details when it hears about the app again
    steamAchievements.forEach((_, id) => applyDetails(id));
    progress.forEach((_, id) => applyProgress(id));  // Steam's own reply can land after ours
    seeded.forEach((_, id) => applySeed(id));
  }, () => syncAllGames(), () => {
    // A shortcut's in-game overlay: its game's achievements when the game starts, fresh ones each time the overlay opens.
    const overlayWindows = SteamUIStore.WindowStore?.OverlayWindows ?? [];
    if (overlayWindows.length) overlayDocs().forEach(ensureStyle);  // the hardcore frame, in the overlay and the windows it opens
    for (const w of overlayWindows) {
      const appid = w.params?.appid, open = !!w.m_DesktopOverlay?.overlay_active, seen = overlays.has(w);
      if (open) hideGlobalStats(w.m_DesktopOverlay.GetPopupForWindow?.("Achievements")?.document, appid);
      if (!appid || (seen && overlays.get(w) === open) || !steamUI.isShortcut(appid)) continue;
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
      if (inGame && steamUI.isShortcut(inGameApp)) loadForOverlay(inGameApp, "refreshPanel");
    }
    const gamepadDoc = gamepad?.BrowserWindow?.document;
    if (inGame && gamepadDoc) ensureStyle(gamepadDoc);
    if (inGame) hideGlobalStats(gamepadDoc, inGameApp);
    // The achievements page in Game Mode's in-game menu, or Big Picture's library: the leaderboards strip.
    const libraryAch = /^\/library\/app\/(\d+)\/achievements\//.exec(gamepad?.m_history?.location?.pathname ?? "");
    const stripApp = inGame ? inGameApp : Number(libraryAch?.[1]);
    if (stripApp && gamepadDoc && steamUI.isShortcut(stripApp)) ensureStrip(gamepadDoc, stripApp);
    else if (strip.node) removeStrip();
  }, () => {
    const surface = steamUI.surface();
    if (surface) surface.bpm ? ensureNonSteamOptions(surface.doc) : ensureLibraryButtons(surface.doc);
  }, () => {
    const surface = steamUI.surface();
    if (!surface) return;
    const doc = surface.doc, appid = steamUI.appid(surface);
    if (/\/achievements\//.test(surface.route)) hideGlobalStats(doc, appid);
    markPlatinum(doc);
    // A PS3 game can also be played without Steam: coming back to its page reads its trophies again.
    const inFront = !!doc.hasFocus?.();
    if (inFront && !wasInFront && appid === lastAppid && isPS3(current?.payload)) load(appid, "getPanel");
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
      if (e && e.bRunning === false && steamUI.isShortcut(e.unAppID)) {
        const appid = e.unAppID;
        setTimeout(safe(async () => {
          syncPlaytimes(await steamUI.shortcut(appid));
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
  // The trophies a running PS3 game earned since the last look, or since it started.
  const pollPS3 = async (appid, s) => {
    const setup = ps3Setup, update = await call("ps3Poll", { shortcut: s.local, start: !!s.start, since: s.since }, 120000);
    if (setup !== ps3Setup) return;
    // Not found yet, or the settings changed: look the game up again, which can take a walk through the disk.
    s.start = update.restart;
    if (update.restart) s.next = Date.now() + 15000;
    if (!update.panel) return;
    await dressTrophies(update.panel);
    if (setup !== ps3Setup) return;
    // Steam's own windows first: the page may be closed, with Steam in the tray.
    feedSteam(appid, update.panel);
    if (current?.appid === appid) render(update.panel);
    for (const r of update.panel.achievements) {
      if (!update.unlocks.includes(r.localID)) continue;
      const key = r.localID + ":" + r.unlockedAt;
      if (toasted.has(key)) continue;
      toasted.add(key);
      toast(appid, { id: r.localID, title: r.title, description: describe(r), image: await toastPicture(r).catch(() => r.badgeURL), date: r.unlockedAt });
    }
  };
  // Once a game was closed, and RPCS3 has saved: a trophy earned right before quitting counts too.
  const lastPS3Look = async (appid, s) => {
    if (sessions.has(appid)) return;  // started again: that session goes on from here
    await pollPS3(appid, s);
    if (!sessions.has(appid)) await call("ps3Stop", { shortcut: s.local });
  };
  let lastLook = Date.now();  // a game first seen now started after this
  const pollUnlocks = safe(async () => {
    const seen = lastLook;
    lastLook = Date.now();
    const running = new Set((SteamUIStore.RunningApps ?? []).map((a) => a.appid).filter((id) => steamUI.isShortcut(id)));
    for (const [id, s] of sessions) if (!running.has(id)) {
      sessions.delete(id);
      if (s.local) setTimeout(safe(() => lastPS3Look(id, s)), 2000);
    }
    for (const appid of running) {
      let s = sessions.get(appid);
      if (!s) sessions.set(appid, s = { since: seen / 1000, matched: null, busy: false, next: 0 });
      if (s.busy || s.matched === false || Date.now() < s.next) continue;
      s.busy = true;
      try {
        if (s.matched === null) {
          const shortcut = await steamUI.shortcut(appid);
          if (!shortcut.exe) continue;  // Steam's details didn't arrive in time: ask again next round
          const panel = await askPanel("getPanel", shortcut);
          if (sessions.get(appid) !== s) {  // the game was closed meanwhile
            if (isPS3(panel)) await lastPS3Look(appid, Object.assign(s, { local: shortcut, start: true }));
            continue;
          }
          if (isPS3(panel)) {
            Object.assign(s, { local: shortcut, start: true, matched: true });
          } else {
            if (panel?.state === "error") throw new Error(panel.message);  // RA is unreachable: ask again, or the whole session has no toasts
            s.matched = panel?.state === "matched";
            if (!s.matched) continue;
            s.gameIds = lbGameIds(panel);
            s.icon = panel.game.iconURL;
            s.rarity = new Map(setsOf(panel).flatMap((sp) => sp.achievements ?? []).map((r) => [String(r.id), r.rarity]));
          }
        }
        if (s.local) {
          await pollPS3(appid, s);
          continue;
        }
        for (const u of await call("unlocks", { since: s.since })) {
          const key = `${u.id}:${u.date}`;
          if (!toasted.has(key)) { toasted.add(key); toast(appid, { ...u, rarity: s.rarity.get(String(u.id)) }); }
        }
        // A score sent to a leaderboard since the game started: Steam's toast with the board, the score and the rank. RA is asked every 30 s.
        if (Date.now() >= (s.nextBest ?? 0)) {
          s.nextBest = Date.now() + 30000;
          for (const b of await call("leaderboardBests", { gameIds: s.gameIds, since: s.since })) {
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
    update: safe((msg) => {
      if (!appStore.m_mapApps.has(msg.appid)) return;  // removed or installed in the meantime
      const page = pages.get(msg.appid);
      if (page?.payload?.game && msg.payload.game?.id !== page.payload.game.id) return;
      if (msg.appid !== current?.appid) return feedSteam(msg.appid, msg.payload);  // a game playing with its page closed
      if (!same(current.payload, msg.payload)) render(msg.payload);
    }),
    dispose: safe(() => {
      clearInterval(interval);
      unwatch?.();
      settling++;
      clearInterval(playtimeInterval);
      clearTimeout(playtimeRetry);
      clearInterval(unlockInterval);
      if (initFromProto) overviewProto.InitFromProto = initFromProto;
      for (const id of steamAchievements.keys()) feedSteam(id, null);
      for (const id of progress.keys()) forgetProgress(id);
      if (iconURL) urlStore.BuildCachedAchievementIconURL = iconURL;
      if (toolbarButton?.def) toolbarButton.def.buttonVisible = toolbarButton.visible;
      optionsDoc?.removeEventListener("vgp_onbuttondown", onLibraryPad, true);
      if (allGames) { allGames.extra.set([]); allGames.computed.derivation = allGames.derivation; allGames.proto.BIsShortcut = allGames.isShortcut; }
      overlayDocs().forEach((d) => d.querySelectorAll("style[data-sra]").forEach((n) => n.remove()));
      try { lifetime?.unregister?.(); } catch (_) {}
      clearInterval(libraryInterval);
      clearTimeout(library.timer);
      library.on = false;
      applyLibrary();
      libraryHooks.splice(0).forEach((undo) => undo());
      closeOverlay?.();
      removeStrip();
      removePanel();
      const overlayPages = (SteamUIStore.WindowStore?.OverlayWindows ?? []).map((w) => w.m_DesktopOverlay?.GetPopupForWindow?.("Achievements")?.document);
      [steamUI.doc(), ...overlayDocs(), ...overlayPages].forEach((d) => hideGlobalStats(d, null));
      steamUI.doc()?.querySelectorAll("[data-sra]").forEach((n) => n.remove());
      steamUI.doc()?.querySelectorAll("[data-sra-platinum]").forEach((n) => n.removeAttribute("data-sra-platinum"));
      for (const p of pending.values()) clearTimeout(p.timer);
      pending.clear();
    }),
    // For Uninstall… in the dialog here and in the menu bar or tray: also deletes what's saved in Steam's own storage.
    uninstall: () => {
      indexedDB.deleteDatabase(LIBRARY_EDITS_DB);
      window.__sra.dispose();
      Object.keys(localStorage).filter((name) => name.startsWith("sra-")).forEach((name) => localStorage.removeItem(name));
    },
    listShortcuts,
    addShortcuts,
    openSettings: () => { pendingOpen = openSettings; },
    // Signed out at startup: the sign-in dialog, unless the library already has RPCS3 games, which need no account.
    welcome: () => {
      const start = async () => {
        while (!appStore.m_bIsInitialized) await new Promise((r) => setTimeout(r, 500));
        const local = await call("ps3Progress", { shortcuts: await listShortcuts() }, 180000);
        // One without trophies (RPCS3 itself, say) is no reason to skip it.
        if (!local.some((r) => r.total)) pendingOpen = openSettings;
      };
      start().catch((e) => { log("error", `welcome: ${e?.message ?? e}`); pendingOpen = openSettings; });
    },
    openAddGames: () => { pendingOpen = openAddGames; },
  };
  log("info", "inject loaded");
})();
