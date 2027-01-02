// Run with node --test Tests/SteamUI/inject.test.mjs. No Steam instance or account is used.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { runInNewContext } from "node:vm";

const source = readFileSync(new URL("../../steam/inject.js", import.meta.url), "utf8");
// Expose private functions inside this isolated copy, without adding a test API to the client.
const script = source.replace(/\}\)\(\);\s*$/, "window.test = { storageChanged, couch, scanForCouch, withGames, syncStorage, storage, RemoveDialog, SettingsRouter, steamControls, load, applyPlaytime, playtimes, progress, syncPlaytimes, signedInChanged, steamUI, call, library, artwork, autoArt, applyArt, setArt, fitSavedLogos, firmwareIcons, sameLibRow, pages, overlay, dressIcons, hasTrophies, describe, trophyCSS, showCard, detail, toRows, seedOf, setViews, selectView, syncSets, openPage, subsetRow, bpmStuff, feedSteam, steamAchievements, seeded, setMounts, selectedView, ensureStrip, achAnchor, boardSets, setLeaderboards, stripSets, leaderboardsSection, bpmLeaderboards, lbCard, lbSummary, activitySection, ensureLeaderboards, openLeaderboards, stripSets, render, activity, bpmInfo, isRecompGame, isPS3Game, gameFile, gamesDialog, syncAllGames, openSettings, renameRecompGames, registerNav, achievementsSection, pollLocal, cssText, ACTIVITY_PARTS, unlocks, noteUnlocks, hookFriends, FriendRow, setActivity, ensureRecomp, gameLinks, bpmCommunity, gameInfo, linkBar, pressable, same, openRA, steamBrowser, ps3Changed, resetProvider, isLocal, isCommunity, providerGames, loadForOverlay, syncLocal, sessions, recompGames, setCurrent: (v) => { current = v; }, getCurrent: () => current };\n})();");

function client(storage = new Map(), more = {}) {
  const apps = new Map(), details = new Map(), timers = new Set(), requests = [];
  const w = {
    appStore: { m_bIsInitialized: true, m_mapApps: apps, GetAppOverviewByAppID: (id) => apps.get(id) },
    appDetailsStore: { m_mapAppData: details },
    SteamClient: { Apps: {}, GameSessions: { RegisterForAppLifetimeNotifications: () => null } },
    g_PopupManager: { GetExistingPopup: () => null, m_mapPopups: new Map() }, SteamUIStore: {},
    localStorage: {
      getItem: (k) => storage.get(k) ?? null, setItem: (k, v) => storage.set(k, v), removeItem: (k) => storage.delete(k),
    },
    setInterval() {}, clearInterval() {},
    setTimeout(fn) { timers.add(fn); return fn; }, clearTimeout(fn) { timers.delete(fn); },
    __sra_send(raw) {
      const { id, method } = JSON.parse(raw);
      if (method === "log") return;
      const reply = (result) => w.__sra.receive({ id, result });
      if (method === "playtimes") requests.push(reply);
      else queueMicrotask(() => reply(method === "ps3TrophyIcons" ? null : []));
    },
  };
  Object.assign(w, more);
  w.window = w;
  runInNewContext(script, w, { filename: "inject.js" });
  return { w, apps, details, timers, requests, ...w.test };
}

const row = { appid: 12, minutes: 123, lastPlayed: 1000, twoWeeks: 7, total: 5, unlocked: 2 };

test("corrupt or unavailable Steam storage does not prevent injection", () => {
  const store = new Map([["sra-playtimes", '[null,[12,{}]]'], ["sra-artwork-empty", "{}"],
    ["sra-library", '[false,null,{"gameId":"NaN"}]'], ["sra-library-removed", "123"]]);
  const c = client(store);
  assert.equal(c.playtimes.size, 0);
  assert.equal(c.library.rows.length, 0);
  assert.equal(c.library.removed.size, 0);
  assert.ok(client({ get() { throw Error("unavailable"); } }).w.__sra);
});

test("synchronous, overlapping and unavailable shortcut details release every registration", async () => {
  const { w, steamUI, timers } = client();
  let replies = 0, done;
  const handle = { unregister() { replies++; } };
  w.SteamClient.Apps.RegisterForAppDetails = (id, cb) => { cb(id); return handle; };
  assert.equal(await steamUI.details(1), 1);
  assert.equal(replies, 1);
  w.SteamClient.Apps.RegisterForAppDetails = (_, cb) => { done = cb; return handle; };
  const a = steamUI.details(2), b = steamUI.details(2);
  assert.equal(timers.size, 1);
  done(2);
  assert.deepEqual(await Promise.all([a, b]), [2, 2]);
  assert.equal(replies, 2);
  w.SteamClient.Apps.RegisterForAppDetails = () => { throw Error("removed"); };
  assert.equal(await steamUI.details(3), null);
  assert.equal(timers.size, 0);
});

test("sign-out restores Steam timestamps and ignores a late answer from the old account", async () => {
  const c = client();
  const ov = { appid: 12, minutes_playtime_forever: 3, rt_last_time_played: 90 };
  const entry = { details: { nPlaytimeForever: 3, rtLastTimePlayed: 90 } };
  c.apps.set(12, ov);
  c.details.set(12, entry);
  c.applyPlaytime(row);
  assert.equal(ov.minutes_playtime_forever, 123);
  const old = c.syncPlaytimes({ appid: 12 });
  c.signedInChanged();
  assert.equal(ov.minutes_playtime_forever, 3);
  assert.equal(ov.rt_last_time_played, 90);
  assert.equal(entry.details.rtLastTimePlayed, 90);
  c.requests[0]([row]);
  await old;
  assert.equal(c.playtimes.size, 0);
  assert.equal(c.progress.has(12), false);
});

test("a late full sync cannot undo a newer per-game refresh", async () => {
  const c = client();
  const all = c.syncPlaytimes();
  await new Promise(setImmediate);
  const recent = c.syncPlaytimes({ appid: row.appid });
  c.requests[1]([row]);
  await recent;
  c.requests[0]([{ ...row, minutes: 10 }]);
  await all;
  assert.equal(c.playtimes.get(row.appid).minutes, 123);
});

test("a RecompLauncher game shows the launcher's play time, unless Steam counted more, and a full sync keeps it", async () => {
  const c = client(), sc = { appid: 12, name: "Game", exe: "/recomplauncher", launchOptions: "--play game" };
  const ov = { appid: 12, minutes_playtime_forever: 3, rt_last_time_played: 90 }, entry = { details: { nPlaytimeForever: 3, rtLastTimePlayed: 90 } };
  c.apps.set(12, ov);
  c.details.set(12, entry);
  c.steamUI.details = async () => ({ strShortcutExe: sc.exe, strShortcutLaunchOptions: sc.launchOptions });
  let minutes = 50;
  c.w.__sra_send = (raw) => { const { id, method } = JSON.parse(raw); if (method !== "log") queueMicrotask(() => c.w.__sra.receive({ id, result: method === "localProgress" ? [{ appid: 12, provider: "recomp", unlocked: 1, total: 4, minutes, lastPlayed: 500 }] : [] })); };
  await c.syncPlaytimes(sc);
  await new Promise(setImmediate);
  assert.deepEqual([ov.minutes_playtime_forever, ov.rt_last_time_played, entry.details.nPlaytimeForever, entry.details.rtLastTimePlayed], [50, 500, 50, 500]);
  ov.app_type = 1073741824;
  await c.syncPlaytimes();
  assert.ok(c.playtimes.has(12));
  c.signedInChanged();
  assert.equal(ov.minutes_playtime_forever, 3);
  minutes = 1;
  await c.syncPlaytimes(sc);
  await new Promise(setImmediate);
  assert.equal(ov.minutes_playtime_forever, 3);
});

test("disposing the script settles pending work and leaves no timeouts", async () => {
  const { w, timers, call, steamUI } = client();
  w.SteamClient.Apps.RegisterForAppDetails = () => ({ unregister() {} });
  const details = steamUI.details(5);
  const reply = assert.rejects(call("playtimes"), /Disconnected/);
  w.__sra.dispose();
  assert.equal(timers.size, 0);
  assert.equal(await details, null);
  await reply;
});

test("a bulk download cannot overwrite an icon selected while waiting", async () => {
  const c = client();
  const written = [];
  c.apps.set(12, { appid: 12 });
  c.w.appStore.GetCustomImageURLs = () => [];
  c.w.appStore.GetIconURLForApp = () => "my-icon.png";
  c.w.SteamClient.Apps.SetShortcutIcon = (...args) => written.push(args);
  c.w.__sra_send = (raw) => {
    const { id, method } = JSON.parse(raw);
    if (method !== "autoArtwork") return;
    c.artwork.noIcon.delete(12);
    c.w.__sra.receive({ id, result: { images: [], icon: "auto", iconPath: "bulk.png" } });
  };
  c.artwork.noIcon.add(12);
  assert.equal((await c.autoArt(12, "Mega Man", null, ["icon"], true)).length, 0);
  assert.deepEqual(written, []);
});

// Pictures by address or base64 data: [width, height, animated].
function artClient(pictures) {
  const c = client(), saved = [], drawn = [], find = (src) => pictures[/base64,(.+)/.exec(src)?.[1] ?? src];
  c.w.Image = class {
    set src(v) {
      const size = find(v);
      if (size) [this.width, this.height] = size;
      queueMicrotask(() => size ? this.onload() : this.onerror());
    }
  };
  c.w.fetch = async (src) => ({ blob: async () => ({ type: "image/png", arrayBuffer: async () => find(src) }) });
  c.w.ImageDecoder = class { constructor({ data }) { this.tracks = { ready: Promise.resolve(), selectedTrack: { animated: !!data[2] } }; } close() {} };
  c.w.document = { createElement: () => ({ getContext: () => ({ drawImage: (_, x, y, w, h) => drawn.push([x, y, w, h]) }), toDataURL: () => "data:image/png;base64,c2hydW5r" }) };
  c.w.SteamClient.Apps.SetCustomArtworkForApp = async (appid, data, ext, type) => { saved.push([appid, data, ext, type]); };
  return { ...c, saved, drawn };
}

test("an oversized logo is shrunk to Steam's own size before it's saved; other pictures are saved as they are", async () => {
  const c = artClient({ huge: [6406, 5101], small: [1600, 927], moving: [6406, 5101, true] });
  await c.applyArt(12, { images: [["huge", "jpg", 2], ["small", "png", 2], ["broken", "png", 2], ["moving", "png", 2], ["huge", "png", 1]].map(([data, ext, assetType]) => ({ data, ext, assetType })) });
  assert.deepEqual(c.saved.sort(), [[12, "broken", "png", 2], [12, "c2hydW5r", "png", 2], [12, "huge", "png", 1], [12, "moving", "png", 2], [12, "small", "png", 2]]);
  assert.deepEqual(c.drawn, [[0, 0, 904, 720]]);
});

test("applying and clearing artwork replaces the app overview so Steam redraws immediately", async () => {
  const c = artClient({ small: [400, 200] });
  const notified = [];
  c.w.collectionStore = { OnAppOverviewChange: (added) => notified.push(...added) };
  c.w.SteamClient.Apps.SetShortcutIcon = () => {};
  c.w.SteamClient.Apps.ClearCustomArtworkForApp = async () => {};
  class Overview { constructor() { this.custom_images_found = 0; this.rt_custom_image_mtime = 0; } }
  const initial = Object.assign(new Overview(), { appid: 12, custom_images_found: 1 << 0, rt_custom_image_mtime: Math.floor(Date.now() / 1000) + 10 });
  c.apps.set(12, initial);

  await c.applyArt(12, { images: [{ data: "small", ext: "png", assetType: 0 }], iconPath: "/tmp/12.png", icon: "bGluaw==" });
  const afterApply = c.apps.get(12);
  assert.notEqual(afterApply, initial);
  assert.ok(afterApply instanceof Overview);
  assert.equal(afterApply.icon_data, "bGluaw==");
  assert.equal(afterApply.icon_data_format, "png");
  assert.equal(afterApply.custom_images_found, 1 << 4);
  assert.ok(afterApply.rt_custom_image_mtime > initial.rt_custom_image_mtime);
  assert.equal(notified.at(-1), afterApply);

  await c.setArt(12, "icon", null);
  const afterClearIcon = c.apps.get(12);
  assert.notEqual(afterClearIcon, afterApply);
  assert.equal(afterClearIcon.icon_data, "");
  assert.equal(afterClearIcon.icon_data_format, "");

  await c.setArt(12, "grid", null);
  const afterClearGrid = c.apps.get(12);
  assert.notEqual(afterClearGrid, afterClearIcon);
  assert.equal(afterClearGrid.custom_images_found, 0);
  assert.equal(afterClearGrid.rt_custom_image_mtime, 0);
});

test("oversized logos that are already saved are shrunk, only for games added to Steam that still have them", async () => {
  const c = artClient({ "/1": [5584, 2631], "/2": [1600, 927], "/3": [5584, 2631, true], "/4": [5584, 2631], "/5": [5584, 2631], "/7": [5584, 2631] });
  // 4 is a Steam game, 5 isn't installed, 6 has no logo, and 7 gets another one meanwhile.
  for (const appid of [1, 2, 3, 4, 5, 6, 7]) c.apps.set(appid, { appid, app_type: appid === 4 ? 1 : 1073741824 });
  c.library.games.set(5, {});
  let asked = 0;
  c.w.appStore.GetCustomImageURLs = (app, type) => type !== 2 || app.appid === 6 ? [] : [app.appid === 7 && asked++ ? "/new" : `/${app.appid}`];
  await c.fitSavedLogos();
  assert.deepEqual(c.saved, [[1, "c2hydW5r", "png", 2]]);
});

test("overlay derives a readable aria-label when given a DOM node title", () => {
  const c = client();
  const makeNode = (tag) => {
    const attrs = new Map(), children = [];
    const n = {
      tagName: tag.toUpperCase(), className: "", children,
      get firstElementChild() { return children[0]; },
      setAttribute(k, v) { attrs.set(k, String(v)); },
      getAttribute(k) { return attrs.get(k) ?? null; },
      addEventListener() {}, removeEventListener() {},
      append(...items) { children.push(...items); },
      querySelector() { return { focus() {} }; },
      querySelectorAll() { return []; },
      remove() {},
    };
    return n;
  };
  const doc = {
    body: makeNode("body"), activeElement: null,
    createElement: makeNode, createTextNode: (t) => ({ textContent: t }),
    addEventListener() {}, removeEventListener() {},
  };
  const titleNode = Object.assign(makeNode("div"), { sraLabel: "Leaderboards — Chrono Trigger" });
  const node = c.overlay(doc, titleNode);
  assert.equal(node.firstElementChild.getAttribute("aria-label"), "Leaderboards — Chrono Trigger");
  const fallbackNode = Object.assign(makeNode("div"), { textContent: "  Details  " });
  const node2 = c.overlay(doc, fallbackNode);
  assert.equal(node2.firstElementChild.getAttribute("aria-label"), "Details");
});

test("sameLibRow detects field changes without serialization overhead", () => {
  const c = client();
  const a = { gameId: 1, consoleId: 3, title: "Chrono", consoleName: "SNES", name: "Chrono", sortName: undefined, minutes: 50, lastPlayed: 100, unlocked: 3, total: 10, iconURL: "a", boxArtURL: "b" };
  assert.equal(c.sameLibRow(a, { ...a }), true);
  assert.equal(c.sameLibRow(a, { ...a, minutes: 51 }), false);
  assert.equal(c.sameLibRow(a, { ...a, sortName: "Chrono" }), false);
  assert.equal(c.sameLibRow(null, a), false);
});

test("PS3 games read like Steam's own only when that's switched on", async () => {
  const panel = () => ({ provider: "rpcs3", summary: { text: "1/8 trophies (12%)", percent: 12 }, notice: "1 of this game's 2 trophy sets can't be read, so its trophies aren't shown.", achievements: [
    { title: "All done", description: "Obtained all trophies.", grade: "Platinum", unlocked: true, badgeURL: "", rarityText: "About 4% of players have this trophy (estimate)" },
    { title: "Betrayal", description: "He did it.", grade: "Bronze", unlocked: false, badgeURL: "", hidden: true },
    ...Array.from({ length: 6 }, () => ({ title: "Trophy Hunter", description: "", grade: "Gold", unlocked: false, badgeURL: "" }))] });
  const off = client(), as = await off.dressIcons(panel());
  assert.equal(as.summary.text, "1/8 trophies (12%)");
  assert.equal(as.achievements[1].title, "Hidden trophy");
  assert.equal(as.achievements[1].description, "Details for this trophy will be revealed once you've unlocked it");
  assert.ok(off.hasTrophies(as) && off.trophyCSS().includes("#platinum"));

  const on = client(new Map([["sra-ps3-steam-style", "1"]])), p = await on.dressIcons(panel());
  assert.equal(p.summary.text, "1/8 achievements (13%)");  // as Steam rounds it on its own page
  assert.equal(p.notice, "1 of this game's 2 achievement sets can't be read, so its achievements aren't shown.");
  assert.equal(p.achievements[0].rarityText, "About 4% of players have this achievement (estimate)");
  assert.equal(p.achievements[0].description, "Obtained all trophies.");  // the game's own words stay
  assert.equal(p.achievements[1].title, "Hidden achievement");
  assert.equal(p.achievements[1].description, "Details for this achievement will be revealed once you've unlocked it");
  assert.equal(p.achievements[2].title, "Trophy Hunter");
  assert.equal(on.describe(p.achievements[0]), "Obtained all trophies.");  // and no points
  assert.ok(!on.hasTrophies(p) && on.trophyCSS() === "");
});

test("PS3 recomps show trophies only when that's switched on, independent of RPCS3", async () => {
  const recompPanel = () => ({
    state: "matched", provider: "recomp",
    game: { localID: "recomp:ps3g", title: "PS3 Recomp", consoleName: "PlayStation 3", details: [{ label: "Console", value: "PlayStation 3" }] },
    summary: { text: "You've unlocked 1/2 (50%)", pointsText: "5 / 30 points", hardcoreText: "1 Ranked", percent: 50 },
    achievements: [
      { localID: "recomp:ps3g:1", title: "First", description: "Beat stage 1.", grade: "Bronze", points: 5, unlocked: true, hardcore: true, badgeURL: "", icon: "trophy" },
      { localID: "recomp:ps3g:2", title: "Final", description: "Beat the game.", grade: "Gold", points: 25, unlocked: false, hardcore: false, badgeURL: "", icon: "trophy" },
    ],
    subsets: [{
      state: "matched", provider: "recomp",
      game: { localID: "recomp:ps3g:bonus", title: "PS3 Recomp [Subset - Bonus]" },
      achievements: [{ localID: "recomp:ps3g:3", title: "Bonus", description: "Extra.", grade: "Silver", points: 10, unlocked: false, hardcore: false, badgeURL: "", icon: "trophy" }],
    }],
  });
  const rpcs3Panel = () => ({
    state: "matched", provider: "rpcs3",
    game: { localID: "ps3:NPUB", title: "PS3 Disc", consoleName: "PlayStation 3", details: [] },
    summary: { text: "1/2 trophies (50%)", percent: 50 },
    achievements: [
      { localID: "ps3:NPUB:0", title: "T1", description: "Desc 1.", grade: "Gold", unlocked: true, badgeURL: "" },
      { localID: "ps3:NPUB:1", title: "T2", description: "Desc 2.", grade: "Bronze", unlocked: false, badgeURL: "" },
    ],
  });
  const schemaOf = (c, p) => c.seedOf(1, p, "76561198")[0][1].groups[0].achievements;

  // Off (default): grades stripped on main & bonus, points kept.
  const off = client(), rOff = await off.dressIcons(recompPanel());
  assert.equal(rOff.achievements[0].grade, undefined);
  assert.equal(rOff.subsets[0].achievements[0].grade, undefined);
  assert.equal(off.hasTrophies(rOff), false);
  assert.equal(off.describe(rOff.achievements[0]), "Beat stage 1. (5 points)");
  assert.ok(!schemaOf(off, rOff)[0].icon_achieved.includes("#bronze"));

  // On: trophies shown for recomp, no points, fragments added.
  const on = client(new Map([["sra-recomp-trophies", "1"]])), rOn = await on.dressIcons(recompPanel());
  assert.equal(rOn.achievements[0].grade, "Bronze");
  assert.equal(rOn.subsets[0].achievements[0].grade, "Silver");
  assert.equal(on.hasTrophies(rOn), true);
  assert.equal(on.describe(rOn.achievements[0]), "Beat stage 1.");
  assert.ok(schemaOf(on, rOn)[0].icon_achieved.endsWith("#bronze"));
  assert.ok(schemaOf(on, rOn)[1].icon_unachieved.endsWith("#gold"));
  assert.ok(on.trophyCSS().includes("#platinum"));

  // All 4 combinations of (sra-ps3-steam-style, sra-recomp-trophies) are independent.
  const combos = [
    [false, false, true, false, true],
    [true, false, false, false, false],
    [false, true, true, true, true],
    [true, true, false, true, true],
  ];
  for (const [steamOn, recompOn, wantPS3, wantRecomp, wantCSS] of combos) {
    const store = new Map();
    if (steamOn) store.set("sra-ps3-steam-style", "1");
    if (recompOn) store.set("sra-recomp-trophies", "1");
    const c = client(store);
    const pPS3 = await c.dressIcons(rpcs3Panel()), pRecomp = await c.dressIcons(recompPanel());
    assert.equal(c.hasTrophies(pPS3), wantPS3);
    assert.equal(c.hasTrophies(pRecomp), wantRecomp);
    assert.equal(c.trophyCSS().includes("#platinum"), wantCSS);
    assert.equal(schemaOf(c, pPS3)[0].icon_achieved.endsWith("#gold"), wantPS3);
    assert.equal(schemaOf(c, pRecomp)[0].icon_achieved.endsWith("#bronze"), wantRecomp);
  }
});

function makeDoc(opts = {}) {
  const sent = [];
  const makeNode = (tag) => {
    const attrs = new Map(), children = [], listeners = new Map(), classes = new Set();
    let text = "";
    const n = {
      tagName: String(tag).toUpperCase(), children, parentElement: null, style: {}, hidden: false, disabled: false,
      value: "", checked: false, indeterminate: false, tabIndex: -1,
      get textContent() { return children.length ? children.map(textOf).join("") : text; },
      set textContent(v) { children.length = 0; text = String(v ?? ""); },
      ownerDocument: null, isConnected: true, clientWidth: 400, scrollTop: 0, scrollHeight: 400, clientHeight: 400,
      get className() { return [...classes].join(" "); },
      set className(v) { classes.clear(); for (const k of String(v ?? "").split(/\s+/).filter(Boolean)) classes.add(k); },
      classList: {
        add: (...ks) => ks.forEach((k) => { if (k) classes.add(k); }),
        remove: (...ks) => ks.forEach((k) => classes.delete(k)),
        toggle: (k, force) => { const on = force ?? !classes.has(k); on ? classes.add(k) : classes.delete(k); return on; },
        contains: (k) => classes.has(k),
      },
      get firstChild() { return children[0] ?? null; },
      get firstElementChild() { return children.find((c) => typeof c === "object" && c.tagName) ?? null; },
      get lastElementChild() { return [...children].reverse().find((c) => typeof c === "object" && c.tagName) ?? null; },
      get nextElementSibling() {
        const siblings = n.parentElement?.children.filter((c) => typeof c === "object" && c.tagName) ?? [];
        return siblings[siblings.indexOf(n) + 1] ?? null;
      },
      get previousElementSibling() {
        const siblings = n.parentElement?.children.filter((c) => typeof c === "object" && c.tagName) ?? [];
        return siblings[siblings.indexOf(n) - 1] ?? null;
      },
      setAttribute(k, v) { attrs.set(k, String(v)); if (k === "role") n.role = String(v); },
      getAttribute(k) { return attrs.get(k) ?? null; },
      hasAttribute(k) { return attrs.has(k); },
      removeAttribute(k) { attrs.delete(k); },
      addEventListener(type, fn) { (listeners.get(type) ?? listeners.set(type, []).get(type)).push(fn); },
      removeEventListener(type, fn) { const list = listeners.get(type); if (list) listeners.set(type, list.filter((f) => f !== fn)); },
      dispatch(type, event = {}) { for (const fn of listeners.get(type) ?? []) fn({ currentTarget: n, target: n, preventDefault() {}, stopPropagation() {}, ...event }); },
      click() { n.dispatch("click"); },
      append(...items) {
        for (const item of items) {
          const node = typeof item === "object" && item ? item : { tagName: "#TEXT", textContent: String(item), children: [], parentElement: n, matches: () => false, querySelectorAll: () => [] };
          node.parentElement = n;
          node.isConnected = true;
          children.push(node);
        }
      },
      prepend(...items) {
        for (const item of items.reverse()) {
          const node = typeof item === "object" && item ? item : { tagName: "#TEXT", textContent: String(item), children: [], parentElement: n, matches: () => false, querySelectorAll: () => [] };
          node.parentElement = n;
          node.isConnected = true;
          children.unshift(node);
        }
      },
      after(...items) {
        if (!n.parentElement) return;
        const idx = n.parentElement.children.indexOf(n);
        items.forEach((item, i) => { item.parentElement = n.parentElement; n.parentElement.children.splice(idx + 1 + i, 0, item); });
      },
      before(...items) {
        if (!n.parentElement) return;
        const idx = n.parentElement.children.indexOf(n);
        items.forEach((item, i) => { item.parentElement = n.parentElement; n.parentElement.children.splice(idx + i, 0, item); });
      },
      replaceChildren(...items) { children.length = 0; n.append(...items); },
      remove() {
        if (n.parentElement) {
          const idx = n.parentElement.children.indexOf(n);
          if (idx >= 0) n.parentElement.children.splice(idx, 1);
        }
        n.parentElement = null;
        n.isConnected = false;
      },
      showPopover() {},
      focus() { doc.activeElement = n; },
      scrollIntoView() {},
      getBoundingClientRect: () => ({ left: 10, top: 10, right: 50, bottom: 50, width: 280, height: 120 }),
      matches(selector) {
        return selector.split(",").some((part) => {
          const s = part.trim();
          if (s.startsWith(".")) return classes.has(s.slice(1).replace(/\\/g, ""));
          const m = /^([a-zA-Z0-9_-]*)\[([^\]=]+)(?:=([^\]]+))?\]$/.exec(s);
          if (m) return (!m[1] || n.tagName === m[1].toUpperCase()) && (m[3] === undefined ? attrs.has(m[2]) : attrs.get(m[2]) === m[3].replace(/^["']|["']$/g, ""));
          return n.tagName === s.toUpperCase();
        });
      },
      closest(selector) {
        for (let cur = n; cur; cur = cur.parentElement) if (cur.matches?.(selector)) return cur;
        return null;
      },
      querySelector(selector) { return n.querySelectorAll(selector)[0] ?? null; },
      querySelectorAll(selector) {
        const out = [];
        const walk = (cur) => {
          for (const ch of cur.children ?? []) {
            if (!ch || typeof ch !== "object" || !ch.tagName) continue;
            if (ch.matches?.(selector)) out.push(ch);
            walk(ch);
          }
        };
        walk(n);
        return out;
      },
      contains(target) {
        if (target === n) return true;
        return children.some((ch) => typeof ch === "object" && ch?.contains?.(target));
      },
    };
    n.ownerDocument = doc;
    return n;
  };
  const doc = {
    activeElement: null,
    defaultView: {
      innerWidth: 1280, innerHeight: 800,
      IntersectionObserver: class {
        constructor(cb) { this.cb = cb; }
        observe(target) { this.cb([{ target, isIntersecting: true }], this); }
        unobserve() {} disconnect() {}
      },
    },
    createElement: (tag) => makeNode(tag),
    createElementNS: (_, tag) => makeNode(tag),
    createTextNode: (t) => ({ tagName: "#TEXT", textContent: String(t), children: [], matches: () => false, querySelectorAll: () => [] }),
    addEventListener() {}, removeEventListener() {},
    querySelector: (s) => doc.body.querySelector(s) ?? doc.head.querySelector(s),
    querySelectorAll: (s) => [...doc.head.querySelectorAll(s), ...doc.body.querySelectorAll(s)],
    ...opts,
  };
  doc.head = makeNode("head");
  doc.body = makeNode("body");
  doc.activeElement = doc.body;
  return { doc, makeNode, sent };
}

const textOf = (n) => {
  if (!n) return "";
  if (n.tagName === "#TEXT") return n.textContent;
  return (n.children?.length ? n.children.map(textOf).join("") : n.textContent ?? "");
};

const recompPanel = (overrides = {}) => ({
  state: "matched",
  provider: "recomp",
  game: { id: "rec-1", title: "Ocarina Recomp", consoleName: "N64", raURL: "https://recomplauncher.com/game/rec-1", iconURL: "icon.png", details: [] },
  summary: { text: "1/3 achievements (33%)", percent: 33, pointsText: "10/40" },
  achievements: [
    { localID: "recomp:1", title: "Collector", description: "Collect 100 tokens", points: 20, unlocked: false, badgeURL: "lock.png", lockedURL: "lock.png", colour: "col.png", progress: { value: 37, target: 100 } },
    { localID: "recomp:2", title: "Plain", description: "No progress", points: 10, unlocked: false, badgeURL: "lock2.png", lockedURL: "lock2.png", colour: "col2.png" },
    { localID: "recomp:3", title: "Done", description: "Already earned", points: 10, unlocked: true, hardcore: true, unlockedAt: 1756600000, unlockedDay: "August 31", badgeURL: "done.png", lockedURL: "done_lock.png", colour: "done.png" },
  ],
  boards: [
    { id: "b0", title: "No Result", description: "Finish fast", kind: "time", lowerIsBetter: true },
    { id: "b1", title: "Ranked Time", description: "Any%", kind: "time", lowerIsBetter: true, score: "1:02.35", ranked: true, at: 1756600000, day: "August 31" },
    { id: "b2", title: "Casual Score", description: "High score", kind: "score", lowerIsBetter: false, score: "12,400", ranked: false, at: 1756500000, day: "August 30" },
    { id: "b3", title: "Unknown Mode", description: "Mystery run", kind: "score", lowerIsBetter: false, score: "55", at: 1756400000, day: "August 29" },
  ],
  ...overrides,
});

test("RecompLauncher's bonus achievements are a subset: apart from the game's count, with icons and pop-ups of their own", async () => {
  const c = client(), { doc } = makeDoc();
  const row = (id, unlocked) => ({ localID: `recomp:g:${id}`, title: `T${id}`, description: "", points: 5, unlocked, badgeURL: "", hardcore: false, missable: false, ...(unlocked && { unlockedAt: 1756600000, unlockedDay: "August 31" }) });
  const panel = (bonusUnlocked) => {
    const p = recompPanel({ achievements: [row(1, true), row(2, false)], boards: undefined });
    p.subsets = [{ state: "matched", provider: "recomp", game: { ...p.game, localID: "recomp:g:bonus", title: "Ocarina Recomp [Subset - Bonus]", iconURL: "" }, summary: { text: "", percent: 0, pointsText: "" }, achievements: [row(3, bonusUnlocked)], subsets: [] }];
    return p;
  };
  const p = await c.dressIcons(panel(false));
  for (const r of [...p.achievements, ...p.subsets[0].achievements]) assert.ok(r.colour && r.lockedURL && r.badgeURL);
  assert.ok(p.subsets[0].game.iconURL);
  c.setCurrent({ appid: 99, bpm: false, payload: p, lb: null });
  const text = textOf(c.achievementsSection(doc, p));
  assert.match(text, /1\/2/);
  assert.match(text, /Subsets/);
  // One that's started still isn't part of the game's own count, trophy or achievements page.
  const all = await c.dressIcons(panel(true));
  all.achievements[1].unlocked = true;
  all.subsets[0].achievements.push(row(4, false));
  assert.match(textOf(c.achievementsSection(doc, all)), /all achievements! 2\/2/);
  assert.deepEqual([...c.seedOf(99, all, "me")[0][1].groups.map((g) => g.achievements.length)], [2]);
  assert.equal(c.seedOf(99, all, "me").at(-1)[1].groups[0].is_completed, true);
  // An unlock in it pops up too.
  const update = panel(true), sent = [];
  c.w.NotificationStore = { m_nNextTestNotificationID: 1, GetNotificationTargets: () => ({ 1: { strTest: "Achievement", proto: { fromObject: (o) => { sent.push(o.achievement_id); return { serializeBinary() {} }; } } } }), OnNotification() {} };
  c.w.__sra_send = (raw) => { const { id, method } = JSON.parse(raw); if (method !== "log") queueMicrotask(() => c.w.__sra.receive({ id, result: { unlocks: ["recomp:g:3"], panel: update } })); };
  c.setCurrent(null);
  await c.pollLocal(99, { local: {}, since: 0 });
  assert.deepEqual(sent, ["recomp:g:3"]);
});

test("a hidden PS3 trophy looks like Steam's hidden achievements, and only Steam's own page can reveal it", async () => {
  const c = client(), { doc, makeNode } = makeDoc();
  const row = (id, more) => ({ localID: `rpcs3:S:${id}`, title: `Trophy ${id}`, description: `Do ${id}`, grade: "Bronze", unlocked: false, badgeURL: "", hardcore: false, missable: false, ...more });
  const p = await c.dressIcons({ state: "matched", provider: "rpcs3", game: { localID: "S", title: "Game", iconURL: "", raURL: "", details: [] }, summary: { text: "1/3 trophies (33%)", percent: 33, pointsText: "" },
    achievements: [row(1, { unlocked: true, unlockedAt: 1756600000 }), row(2), row(3, { title: "Betrayal", description: "He did it", group: "Epilogue", hidden: true })] });
  c.setCurrent({ appid: 99, bpm: false, payload: p, lb: null });

  // Steam's page groups by this, and shows the name once it's asked to.
  const set = c.seedOf(99, p, "me")[0][1].groups[0].achievements;
  assert.deepEqual([...set.map((a) => a.hidden)], [false, false, true]);
  assert.equal(set[2].name, "Betrayal");
  assert.equal(set[2].description, "Epilogue · He did it");
  assert.match(set[2].icon_achieved, /#bronze$/);
  const rows = c.toRows(p);
  assert.deepEqual([...rows.map((r) => r.bHidden)], [false, false, true]);

  // Everywhere else: Steam's "?" tile and nothing about the trophy.
  const target = makeNode("div");
  c.showCard(doc, target, p.achievements[2]);
  const card = doc.body.lastElementChild;
  assert.ok(card.querySelector(".sra-hidden"));
  const item = makeNode("div"), carousel = makeNode("div");
  item.className = "sra-item"; carousel.className = "sra-carousel";
  item.sraRow = p.achievements[2];
  carousel.append(item);
  c.detail(item);
  for (const text of [textOf(card), textOf(item), rows[2].strName + rows[2].strDescription]) {
    assert.match(text, /Hidden trophy.*Details for this trophy/);
    assert.doesNotMatch(text, /Betrayal|He did it|Epilogue|undefined/);
  }
});

test("progress renders in hover card, Big Picture detail, toRows, and seedOf while leaving rows without it unchanged", () => {
  const c = client();
  const { doc, makeNode } = makeDoc();
  const p = recompPanel();
  const [withProg, withoutProg] = p.achievements;

  // CSS rules for progress track and bar
  const css = c.cssText();
  assert.match(css, /\.sra-progress\b/);
  assert.match(css, /\.sra-progress-bar\b/);
  assert.match(css, /#1a9fff/);

  // Hover card with progress
  const target = makeNode("div");
  c.showCard(doc, target, withProg);
  const card = doc.body.querySelector(".sra-progress");
  assert.ok(card);
  assert.equal(textOf(card), "37 / 100");
  assert.match(card.querySelector(".sra-progress-bar").firstElementChild.getAttribute("style"), /width:\s*37%/);
  const cardText = textOf(doc.body.lastElementChild);
  assert.ok(cardText.indexOf("37 / 100") < cardText.indexOf("20 points"));

  // Hover card without progress
  c.showCard(doc, target, withoutProg);
  assert.equal(doc.body.querySelector(".sra-progress"), null);

  // Big Picture opened icon detail
  const carousel = makeNode("div");
  carousel.className = "sra-carousel";
  const item = makeNode("div");
  item.className = "sra-item";
  item.sraRow = withProg;
  carousel.append(item);
  c.detail(item);
  const detailProg = item.querySelector(".sra-progress");
  assert.ok(detailProg);
  assert.equal(textOf(detailProg), "37 / 100");
  item.sraRow = withoutProg;
  c.detail(item);
  assert.equal(item.querySelector(".sra-progress"), null);

  // toRows and seedOf
  const rows = c.toRows(p);
  assert.equal(rows[0].flMinProgress, 0);
  assert.equal(rows[0].flCurrentProgress, 37);
  assert.equal(rows[0].flMaxProgress, 100);
  assert.equal(rows[1].flMinProgress, 0);
  assert.equal(rows[1].flCurrentProgress, 0);
  assert.equal(rows[1].flMaxProgress, 0);

  const entries = c.seedOf(42, p, "76561198000000001");
  const schema = entries.find(([k]) => k[2] === "schema")[1];
  const user = entries.find(([k]) => k[2] === "user_achievements")[1];
  assert.equal(schema.groups[0].achievements[0].min_progress, 0);
  assert.equal(schema.groups[0].achievements[0].max_progress, 100);
  assert.equal(schema.groups[0].achievements[1].min_progress, 0);
  assert.equal(schema.groups[0].achievements[1].max_progress, 0);
  assert.equal(user.achievements["recomp:1"].progress, 37);
  assert.equal(user.achievements["recomp:2"].progress, 0);
});

test("turning leaderboards off empties them everywhere, asks RetroAchievements for none, and is remembered", () => {
  const storage = new Map(), c = client(storage), asked = [];
  c.w.__sra_send = (raw) => asked.push(JSON.parse(raw).method);
  const p = recompPanel(), ra = subsetFixture();
  assert.ok(c.boardSets(p).length);
  c.setLeaderboards(false);
  c.setCurrent({ appid: 42, bpm: false, payload: null, lb: { sets: [{ gameId: 100, name: "Base Game", boards: [{ id: 1, title: "B" }] }] } });
  assert.equal(c.boardSets(p).length, 0);
  assert.equal(c.boardSets(ra).length, 0);
  assert.equal(c.stripSets(42).length, 0);
  assert.equal(c.stripSets(43).length, 0);
  assert.deepEqual(asked.filter((m) => m !== "log"), []);
  assert.equal(client(storage).boardSets(p).length, 0);
  c.setLeaderboards(true);
  assert.equal(c.boardSets(ra).length, 1);
});

test("boardSets, desktop section, Big Picture card, and activity feed render Recomp results with no ranks or bridge calls", async () => {
  const calls = [];
  const c = client();
  c.w.__sra_send = (raw) => {
    const { id, method, params } = JSON.parse(raw);
    if (method === "log") return;
    calls.push({ method, params });
    queueMicrotask(() => c.w.__sra.receive({ id, result: [] }));
  };
  const { doc } = makeDoc();
  const p = recompPanel();
  c.setCurrent({ appid: 99, bpm: false, payload: p, lb: { key: "stale", sets: [{ gameId: 1, name: "Stale", boards: [{ id: 9, title: "STALE" }] }] } });

  // boardSets returns one set shaped like RA sets for recomp, never stale current.lb
  const sets = c.boardSets(p);
  assert.equal(sets.length, 1);
  assert.equal(sets[0].name, "Ocarina Recomp");
  assert.equal(sets[0].boards[1].url, "https://recomplauncher.com/game/rec-1");
  assert.deepEqual({ ...sets[0].boards[1].mine }, { score: "1:02.35", ranked: true });
  assert.deepEqual({ ...sets[0].boards[2].mine }, { score: "12,400", ranked: false });
  assert.deepEqual({ ...sets[0].boards[3].mine }, { score: "55", ranked: undefined });
  assert.equal(sets[0].boards[0].mine, undefined);
  assert.equal(c.boardSets(recompPanel({ boards: undefined })).length, 0);

  // No bridge calls for recomp games
  c.ensureLeaderboards(p);
  await c.openLeaderboards("b1");
  assert.equal(c.stripSets(99).length, 0);
  assert.deepEqual(calls, []);

  // Desktop section: results first, summary, expand button, no button when <= LB_ROWS
  const sec = c.leaderboardsSection(doc, sets, p);
  assert.equal(sec.querySelector(".sra-lb-summary").textContent || textOf(sec.querySelector(".sra-lb-summary")), "Results on 3 of 4 leaderboards");
  assert.equal(sec.querySelectorAll("button").length, 0);
  const rowNodes = sec.querySelectorAll(".sra-lb-row");
  assert.deepEqual(rowNodes.map((r) => textOf(r.querySelector(".sra-lb-row-title"))), ["Ranked Time", "Casual Score", "Unknown Mode", "No Result"]);
  assert.equal(textOf(rowNodes[0].querySelector(".sra-lb-rank")), "1:02.35");
  assert.equal(textOf(rowNodes[0].querySelector(".sra-lb-row-side").children[1]), "Ranked · August 31");
  assert.equal(textOf(rowNodes[1].querySelector(".sra-lb-row-side").children[1]), "Casual · August 30");
  assert.equal(textOf(rowNodes[2].querySelector(".sra-lb-row-side").children[1]), "August 29");
  assert.equal(textOf(rowNodes[3].querySelector(".sra-lb-row-side")), "No result yet");
  for (const r of rowNodes) {
    assert.equal(r.getAttribute("role"), "button");
    assert.equal(r.getAttribute("tabindex"), "0");
    assert.doesNotMatch(textOf(r), /#|undefined|false/);
  }
  rowNodes[0].click();
  assert.equal(calls.at(-1).method, "openURL");
  assert.equal(calls.at(-1).params.url, "https://recomplauncher.com/game/rec-1");

  // Empty URL: rows are not buttons
  const noUrlPanel = recompPanel({ game: { ...p.game, raURL: "" } });
  const noUrlSets = c.boardSets(noUrlPanel);
  const noUrlSec = c.leaderboardsSection(doc, noUrlSets, noUrlPanel);
  for (const r of noUrlSec.querySelectorAll(".sra-lb-row")) {
    assert.equal(r.getAttribute("role"), null);
    assert.equal(r.getAttribute("tabindex"), null);
  }

  // Zero results summary
  const emptyBoards = c.boardSets(recompPanel({ boards: [{ id: "x", title: "A", description: "d", kind: "score", lowerIsBetter: false }] }));
  assert.equal(textOf(c.lbSummary(doc, emptyBoards[0].boards, true)), "1 leaderboard · play the game to set a result");

  // More than LB_ROWS: Show All button expands in place and stays expanded on redraw
  const many = recompPanel({ boards: Array.from({ length: 12 }, (_, i) => ({ id: `m${i}`, title: `Board ${i}`, description: "", kind: "score", lowerIsBetter: false })) });
  const manySets = c.boardSets(many);
  const manySec = c.leaderboardsSection(doc, manySets, many);
  assert.equal(manySec.querySelectorAll(".sra-lb-row").length, 4);
  const showBtn = manySec.querySelector("button");
  assert.equal(textOf(showBtn), "Show All 12 Leaderboards");
  showBtn.click();
  assert.equal(manySec.querySelectorAll(".sra-lb-row").length, 12);
  assert.equal(manySec.querySelector("button"), null);
  const redrawn = c.leaderboardsSection(doc, manySets, many);
  assert.equal(redrawn.querySelectorAll(".sra-lb-row").length, 12);
  assert.equal(redrawn.querySelector("button"), null);

  // Big Picture cards and action hints
  c.setCurrent({ appid: 99, bpm: true, payload: p, lb: null });
  const bpmSec = c.bpmLeaderboards(doc, sets, p);
  const cards = bpmSec.querySelectorAll(".sra-lb-card");
  assert.equal(textOf(cards[0].querySelector(".sra-lb-rank")), "1:02.35");
  assert.equal(textOf(cards[0].querySelector(".sra-lb-row-sub")), "Ranked · August 31");
  assert.equal(textOf(cards[1].querySelector(".sra-lb-row-sub")), "Casual · August 30");
  assert.equal(textOf(cards[2].querySelector(".sra-lb-row-sub")), "August 29");
  assert.equal(textOf(cards[3].querySelector(".sra-lb-row-sub")), "No result yet");
  assert.deepEqual({ ...cards[0].sraActions }, { 1: "View on RecompLauncher" });
  const noUrlCard = c.lbCard(doc, noUrlSets[0].boards[0], null, true);
  assert.deepEqual({ ...noUrlCard.sraActions }, {});
  assert.equal(noUrlCard.sraURL, undefined);
  // Check registerNav never leaks "View Leaderboard" or "View My Achievements" on Recomp cards
  const navNodes = [];
  const fakeTree = { CreateNode: () => { const node = { Tree: fakeTree, SetProperties(p) { this.m_Properties = p; } }; navNodes.push(node); return node; }, RegisterNavigationItem: () => () => {} };
  const fakeRoot = { Tree: fakeTree, m_element: { contains: () => true }, m_rgChildren: [] };
  c.w.FocusNavController = { m_rgAllContexts: [{ m_rootWindow: doc.defaultView, m_rgGamepadNavigationTrees: [{ m_Root: fakeRoot }] }] };
  const noUrlBpmSec = c.bpmLeaderboards(doc, noUrlSets, noUrlPanel);
  c.registerNav(doc, bpmSec, [], {});
  const withUrlProps = navNodes.filter((n) => n.m_Properties.focusable).map((n) => n.m_Properties.actionDescriptionMap);
  assert.deepEqual({ ...withUrlProps[0] }, { 1: "View on RecompLauncher" });
  // Each card is told apart after a redraw, though they all open the same page; one that opens nothing isn't a button.
  assert.equal(new Set(cards.map((card) => card.sraKey ?? card.sraURL)).size, cards.length);
  assert.equal(noUrlCard.getAttribute("role"), "group");
  navNodes.length = 0;
  c.registerNav(doc, noUrlBpmSec, [], {});
  const noUrlProps = navNodes.filter((n) => n.m_Properties.focusable).map((n) => n.m_Properties.actionDescriptionMap);
  assert.deepEqual({ ...noUrlProps[0] }, {});

  // Activity feed entries and switch
  c.activity.scores = true;
  const feed = c.activitySection(doc, p);
  const feedRows = feed.querySelectorAll(".sra-feed-row");
  assert.equal(feedRows.length, 3);
  assert.match(textOf(feed), /set a leaderboard score/);
  assert.equal(textOf(feedRows[0].querySelector(".sra-feed-score")), "1:02.35");
  assert.doesNotMatch(textOf(feedRows[0]), /Rank\s+(?:#|\d)|#|undefined|false/);
  c.activity.scores = false;
  const hiddenFeed = c.activitySection(doc, p);
  assert.equal(hiddenFeed.querySelectorAll(".sra-feed-row").length, 0);
  assert.ok(c.ACTIVITY_PARTS.some(([id, label]) => id === "scores" && label === "Your leaderboard scores"));

  // Feed rows with no URL are not clickable buttons
  c.activity.scores = true;
  const noUrlFeed = c.activitySection(doc, noUrlPanel);
  // In Big Picture the controller still has to reach them, to scroll there.
  for (const r of noUrlFeed.querySelectorAll(".sra-feed-row")) {
    assert.ok(r.classList.contains("sra-item") && r.sraKey.startsWith("board:"));
    assert.equal(r.getAttribute("role"), null);
    assert.equal(r.sraActions[1], null);
  }
  c.setCurrent({ appid: 99, bpm: false, payload: noUrlPanel, lb: null });
  for (const r of c.activitySection(doc, noUrlPanel).querySelectorAll(".sra-feed-row")) {
    assert.equal(r.getAttribute("role"), null);
    assert.equal(r.getAttribute("tabindex"), null);
  }
});

test("Add Games handles RecompLauncher rows cleanly without ROM text, Settings hint, or dropdowns", async () => {
  const c = client();
  const { doc } = makeDoc();
  c.artwork.on = false;
  const sent = [];
  const items = [
    { id: "recomp:oot", title: "Ocarina", folder: "/games/oot", status: "ready", statusText: "RecompLauncher · 3 of 71 achievements", consoleName: "N64", emulator: "recomp", emulatorChoices: [{ id: "recomp", name: "RecompLauncher" }], shortcut: { name: "Ocarina", exe: "/apps/recomp", launchOptions: "--play oot", startDir: "/games/oot" } },
    { id: "recomp:mm", title: "Majora", folder: "/games/mm", status: "alreadyInSteam", statusText: "RecompLauncher", consoleName: "PC", emulator: "recomp", emulatorChoices: [{ id: "recomp", name: "RecompLauncher" }], appid: 55 },
    { id: "recomp:sm64", title: "Mario 64", folder: "/games/sm64", status: "noEmulator", statusText: "Couldn’t find RecompLauncher. Add this game to Steam from RecompLauncher itself.", consoleName: "N64", emulator: "recomp", emulatorChoices: [{ id: "recomp", name: "RecompLauncher" }] },
  ];
  assert.equal(c.isRecompGame(items[0]), true);
  assert.equal(c.isPS3Game(items[0]), false);
  assert.equal(c.gameFile(items[0]), "RecompLauncher · 3 of 71 achievements");

  c.w.SteamClient.Apps.GetAllShortcuts = undefined;
  c.w.SteamClient.Apps.RemoveShortcut = () => {};
  c.w.collectionStore = { userCollections: [] };
  c.w.__sra_send = (raw) => {
    const { id, method, params } = JSON.parse(raw);
    if (method === "log") { if (params.level === "error") console.error("SRA ERROR:", params.message); return; }
    sent.push({ method, params });
    const result = method === "scanGames" ? { folders: [], items }
      : method === "localProgress" ? []
      : [];
    queueMicrotask(() => c.w.__sra.receive({ id, result }));
  };

  c.gamesDialog(doc);
  await new Promise((r) => setTimeout(r, 20));

  const rows = doc.body.querySelectorAll(".sra-game");
  assert.equal(rows.length, 3);
  const byTitle = (t) => rows.find((r) => r.game?.title === t);

  // Ready row shows statusText under name and "Ready" state
  assert.match(textOf(byTitle("Ocarina")), /RecompLauncher · 3 of 71 achievements/);
  assert.equal(textOf(byTitle("Ocarina").querySelector(".sra-game-state")), "Ready");
  assert.equal(byTitle("Ocarina").querySelector("select"), null);

  // Already in Steam row shows statusText and "In Steam"
  assert.equal(textOf(byTitle("Majora").querySelector(".sra-game-state")), "In Steam");

  // noEmulator row shows "Launcher missing" and hint without Settings link
  assert.equal(textOf(byTitle("Mario 64").querySelector(".sra-game-state")), "Launcher missing");
  const hint = byTitle("Mario 64").querySelector(".sra-hint");
  assert.ok(hint);
  assert.equal(hint.querySelector("button"), null);
  assert.doesNotMatch(textOf(byTitle("Mario 64")), /\bROM\b/);

  // Filter finds them by "recomp" and "recomplauncher"
  const filter = doc.body.querySelector("input");
  for (const term of ["recomp", "recomplauncher"]) {
    filter.value = term;
    filter.dispatch("input");
    assert.equal(doc.body.querySelectorAll(".sra-game").length, 3);
  }

  // Also check adding keeps statusText and calls syncLocal (localProgress), and removing says the RecompLauncher text and clears progress
  c.w.SteamClient.Apps.AddShortcut = () => 777;
  c.w.SteamClient.Apps.SetShortcutName = () => {};
  c.w.SteamClient.Apps.SetShortcutExe = () => {};
  c.w.SteamClient.Apps.SetShortcutStartDir = () => {};
  c.w.SteamClient.Apps.SetShortcutLaunchOptions = () => {};
  c.w.collectionStore = { userCollections: [] };
  c.w.__sra_send = (raw) => {
    const { id, method, params } = JSON.parse(raw);
    if (method === "log") { if (params.level === "error") console.error("SRA ERROR:", params.message); return; }
    sent.push({ method, params });
    const result = method === "scanGames" ? { folders: [], items }
      : method === "localProgress" ? [{ appid: 777, provider: "recomp", unlocked: 3, total: 71 }]
      : [];
    queueMicrotask(() => c.w.__sra.receive({ id, result }));
  };
  const addBtn = doc.body.querySelectorAll("button").find((b) => /^Add \d+ game/.test(textOf(b)));
  assert.ok(addBtn);
  addBtn.click();
  await new Promise((r) => setTimeout(r, 30));
  assert.equal(items[0].statusText, "RecompLauncher · 3 of 71 achievements");
  assert.ok(sent.some((s) => s.method === "localProgress" && s.params.shortcuts?.[0]?.appid === 777));
  assert.equal(c.progress.get(777)?.total, 71);

  // Open Majora (already in Steam) and verify remove confirmation text and progress clear
  const doneBtn = doc.body.querySelectorAll("button").find((b) => textOf(b) === "Done");
  assert.ok(doneBtn);
  doneBtn.click();
  await new Promise((r) => setTimeout(r, 20));
  const majoraRow = doc.body.querySelectorAll(".sra-game").find((r) => r.game?.title === "Majora");
  majoraRow.querySelector("button").click(); // Edit
  const removeBtn = doc.body.querySelectorAll("button").find((b) => textOf(b) === "Remove from Steam");
  assert.ok(removeBtn);
  removeBtn.click();
  assert.match(textOf(doc.body), /The game itself and your achievements stay in RecompLauncher\./);
  assert.doesNotMatch(textOf(doc.body), /\bROM\b/);
  c.progress.set(55, { unlocked: 1, total: 5, local: true });
  const confirmBtn = doc.body.querySelectorAll("button").find((b) => b.classList.contains("sra-danger"));
  confirmBtn.click();
  await new Promise((r) => setTimeout(r, 20));
  assert.equal(c.progress.has(55), false);
});

test("RecompLauncher game names follow sra-recomp-names, keep artTitle, honor typed edits, and rename only exact matches on switch flip", async () => {
  const mkItems = () => [
    {
      id: "recomp:odyssey", title: "Super Mario Odyssey", gameName: "Super Mario Odyssey", recompName: "Super Odyssey PC Recomp",
      artTitle: "Super Mario Odyssey", folder: "/games/odyssey", status: "ready", statusText: "RecompLauncher", consoleName: "Switch",
      emulator: "recomp", emulatorChoices: [{ id: "recomp", name: "RecompLauncher" }],
      shortcut: { name: "Super Mario Odyssey", exe: "/apps/recomp", launchOptions: "--play odyssey", startDir: "/games/odyssey" },
    },
    {
      id: "recomp:alpha", title: "Alpha Real", gameName: "Alpha Real", recompName: "Zeta Recomp",
      artTitle: "Alpha Real", folder: "/games/alpha", status: "ready", statusText: "RecompLauncher", consoleName: "PC",
      emulator: "recomp", emulatorChoices: [{ id: "recomp", name: "RecompLauncher" }],
      shortcut: { name: "Alpha Real", exe: "/apps/recomp", launchOptions: "--play alpha", startDir: "/games/alpha" },
    },
    {
      id: "recomp:existing", title: "My Custom Name", gameName: "Zelda Real", recompName: "Zelda PC Recomp",
      artTitle: "Zelda Real", folder: "/games/zelda", status: "alreadyInSteam", statusText: "RecompLauncher", consoleName: "N64",
      emulator: "recomp", emulatorChoices: [{ id: "recomp", name: "RecompLauncher" }], appid: 88,
    },
  ];

  // Default mode: gameName shown, sorted by gameName, filter finds both names, art searches artTitle.
  const storeOff = new Map();
  const cOff = client(storeOff);
  const { doc: docOff } = makeDoc();
  cOff.artwork.on = true;
  const artQueriesOff = [], addedOff = [];
  cOff.w.collectionStore = { userCollections: [] };
  cOff.w.SteamClient.Apps.AddShortcut = () => 900 + addedOff.length;
  cOff.w.SteamClient.Apps.SetShortcutName = (id, name) => addedOff.push([id, name]);
  cOff.w.SteamClient.Apps.SetShortcutExe = () => {};
  cOff.w.SteamClient.Apps.SetShortcutStartDir = () => {};
  cOff.w.SteamClient.Apps.SetShortcutLaunchOptions = () => {};
  cOff.w.__sra_send = (raw) => {
    const { id, method, params } = JSON.parse(raw);
    if (method === "log") return;
    if (method === "artworkMatch") artQueriesOff.push(params.title);
    const result = method === "scanGames" ? { folders: [], items: mkItems() }
      : method === "artworkMatch" ? { game: { id: 1, name: params.title }, images: {} }
      : method === "autoArtwork" ? { images: [] }
      : [];
    queueMicrotask(() => cOff.w.__sra.receive({ id, result }));
  };
  cOff.gamesDialog(docOff);
  await new Promise((r) => setTimeout(r, 30));
  const offFresh = docOff.body.querySelectorAll(".sra-game").filter((r) => !r.game.appid);
  assert.deepEqual(offFresh.map((r) => r.game.title), ["Alpha Real", "Super Mario Odyssey"]);
  assert.equal(docOff.body.querySelectorAll(".sra-game").find((r) => r.game.appid === 88).game.title, "My Custom Name");
  const filterOff = docOff.body.querySelectorAll("input").find((i) => i.getAttribute("aria-label") === "Filter games");
  filterOff.value = "Super Odyssey PC Recomp";
  filterOff.dispatch("input");
  assert.deepEqual(docOff.body.querySelectorAll(".sra-game").map((r) => r.game.id), ["recomp:odyssey"]);
  filterOff.value = "";
  filterOff.dispatch("input");
  const existingOff = docOff.body.querySelectorAll(".sra-game").find((r) => r.game.appid === 88);
  existingOff.click();
  await new Promise((r) => setTimeout(r, 20));
  assert.ok(artQueriesOff.includes("Super Mario Odyssey"));
  assert.ok(artQueriesOff.includes("Zelda Real"));
  assert.ok(!artQueriesOff.includes("Super Odyssey PC Recomp"));
  assert.ok(!artQueriesOff.includes("My Custom Name"));

  // Own-names mode: recompName shown and sorted by recompName, art still searches artTitle, typed name wins.
  const storeOn = new Map([["sra-recomp-names", "1"]]);
  const cOn = client(storeOn);
  const { doc: docOn } = makeDoc();
  cOn.artwork.on = true;
  const artQueriesOn = [], renamedOn = [];
  let nextId = 500;
  cOn.w.collectionStore = { userCollections: [] };
  cOn.w.SteamClient.Apps.AddShortcut = () => nextId++;
  cOn.w.SteamClient.Apps.SetShortcutName = (id, name) => renamedOn.push([id, name]);
  cOn.w.SteamClient.Apps.SetShortcutExe = () => {};
  cOn.w.SteamClient.Apps.SetShortcutStartDir = () => {};
  cOn.w.SteamClient.Apps.SetShortcutLaunchOptions = () => {};
  cOn.w.__sra_send = (raw) => {
    const { id, method, params } = JSON.parse(raw);
    if (method === "log") return;
    if (method === "artworkMatch") artQueriesOn.push(params.title);
    if (method === "autoArtwork") artQueriesOn.push(params.title);
    const result = method === "scanGames" ? { folders: [], items: mkItems() }
      : method === "artworkMatch" ? { game: { id: 1, name: params.title }, images: {} }
      : method === "autoArtwork" ? { images: [] }
      : [];
    queueMicrotask(() => cOn.w.__sra.receive({ id, result }));
  };
  cOn.gamesDialog(docOn);
  await new Promise((r) => setTimeout(r, 30));
  const onFresh = docOn.body.querySelectorAll(".sra-game").filter((r) => !r.game.appid);
  assert.deepEqual(onFresh.map((r) => r.game.title), ["Super Odyssey PC Recomp", "Zeta Recomp"]);
  assert.equal(docOn.body.querySelectorAll(".sra-game").find((r) => r.game.appid === 88).game.title, "My Custom Name");
  // Filter finds the real game name too.
  const filterOn = docOn.body.querySelectorAll("input").find((i) => i.getAttribute("aria-label") === "Filter games");
  filterOn.value = "Super Mario Odyssey";
  filterOn.dispatch("input");
  assert.deepEqual(docOn.body.querySelectorAll(".sra-game").map((r) => r.game.id), ["recomp:odyssey"]);
  filterOn.value = "";
  filterOn.dispatch("input");
  // User-typed name wins on the second row; first row keeps recompName for shortcut and artTitle for art.
  const zetaRow = docOn.body.querySelectorAll(".sra-game").find((r) => r.game.id === "recomp:alpha");
  zetaRow.game.edit.name = "My Zeta";
  const addBtn = docOn.body.querySelectorAll("button").find((b) => /^Add \d+ game/.test(textOf(b)));
  addBtn.click();
  await new Promise((r) => setTimeout(r, 40));
  assert.deepEqual(renamedOn, [[500, "Super Odyssey PC Recomp"], [501, "My Zeta"]]);
  assert.ok(artQueriesOn.includes("Super Mario Odyssey"));
  assert.ok(artQueriesOn.includes("My Zeta"));
  assert.ok(!artQueriesOn.includes("Super Odyssey PC Recomp"));
  assert.ok(!artQueriesOn.includes("Zeta Recomp"));

  // Settings switch: absent when s.recomp is null, shown when present; flipping renames ONLY exact automatic matches.
  const settingsStore = new Map();
  const cSet = client(settingsStore);
  const { doc: setDoc } = makeDoc();
  const setCalls = [], renamed = [];
  let duringNames = () => {};
  const scannedNames = [];
  const shortcutMap = new Map([
    [1, { appid: 1, name: "Super Mario Odyssey", exe: "/recomp", launchOptions: "--play ody" }],
    [2, { appid: 2, name: "My Custom Odyssey", exe: "/recomp", launchOptions: "--play custom" }],
    [3, { appid: 3, name: "Dual Pack PC Recomp", exe: "/recomp", launchOptions: "--play pack" }],
  ]);
  for (const [id, sc] of shortcutMap) {
    cSet.w.appStore.m_mapApps.set(id, { appid: id, app_type: 1073741824, display_name: sc.name });
  }
  cSet.w.SteamClient.Apps.RegisterForAppDetails = (id, cb) => {
    const sc = shortcutMap.get(id);
    cb({ strDisplayName: sc.name, strShortcutExe: sc.exe, strShortcutLaunchOptions: sc.launchOptions });
    return { unregister() {} };
  };
  cSet.w.SteamClient.Apps.SetShortcutName = (id, name) => {
    renamed.push([id, name]);
    shortcutMap.get(id).name = name;
    cSet.w.appStore.m_mapApps.get(id).display_name = name;
  };
  let hasRecomp = false;
  cSet.w.__sra_send = (raw) => {
    const { id, method, params } = JSON.parse(raw);
    if (method === "log") return;
    setCalls.push(method);
    const result = method === "settings" ? {
      ps3: { path: "", custom: false, profiles: [], profile: "", firmware: false, consoleIcons: false },
      recomp: hasRecomp ? { path: "/data/recomp" } : null,
      username: null, openAtLogin: false, keepDebugPort: true, emulators: [], updateVersion: null,
    } : method === "recompNames" ? [
      { appid: 1, gameName: "Super Mario Odyssey", recompName: "Super Odyssey PC Recomp" },
      { appid: 2, gameName: "Super Mario Odyssey", recompName: "Super Odyssey PC Recomp" },
      { appid: 3, gameName: "Dual Pack PC Recomp", recompName: "Dual Pack PC Recomp" },
      { appid: 4, gameName: "Real Fourth", recompName: "Fourth PC Recomp", cleanName: "Fourth" },
    ] : [];
    if (method === "recompNames") duringNames();
    if (method === "scanGames") scannedNames.push(params.shortcuts.map((sc) => sc.name));
    queueMicrotask(() => cSet.w.__sra.receive({ id, result }));
  };
  cSet.steamUI.surface = () => ({ doc: setDoc, bpm: false });
  cSet.openSettings();
  await new Promise((r) => setTimeout(r, 30));
  assert.doesNotMatch(textOf(setDoc.body), /Use the recomps’ own names/);
  assert.equal(setCalls.includes("recompNames"), false);

  hasRecomp = true;
  cSet.openSettings();
  await new Promise((r) => setTimeout(r, 30));
  assert.match(textOf(setDoc.body), /Use the recomps’ own names/);
  assert.match(textOf(setDoc.body), /For example Super Odyssey PC Recomp instead of Super Mario Odyssey\./);
  assert.doesNotMatch(textOf(setDoc.body), /undefined|false/);
  // Nothing is renamed without flipping the switch.
  assert.deepEqual(renamed, []);
  const toggle = setDoc.body.querySelectorAll("input").find((i) => i.getAttribute("aria-label") === "Use the recomps’ own names");
  assert.ok(toggle);
  toggle.checked = true;
  toggle.dispatch("change");
  await new Promise((r) => setTimeout(r, 30));
  assert.equal(settingsStore.get("sra-recomp-names"), "1");
  assert.deepEqual(renamed, [[1, "Super Odyssey PC Recomp"]]);

  // Flipping back renames only exact match of the recomp name.
  shortcutMap.get(2).name = "Super Odyssey PC Recomp";
  cSet.w.appStore.m_mapApps.get(2).display_name = "Super Odyssey PC Recomp";
  toggle.checked = false;
  toggle.dispatch("change");
  await new Promise((r) => setTimeout(r, 30));
  assert.equal(settingsStore.get("sra-recomp-names"), undefined);
  assert.deepEqual(renamed, [[1, "Super Odyssey PC Recomp"], [1, "Super Mario Odyssey"], [2, "Super Mario Odyssey"]]);

  // A name given while GitHub was out of reach is still ours to change; one typed while the names were looked up isn't.
  const setName = (id, name) => { shortcutMap.get(id).name = name; cSet.w.appStore.m_mapApps.get(id).display_name = name; };
  shortcutMap.set(4, { appid: 4, name: "Fourth", exe: "/recomp", launchOptions: "--play fourth" });
  cSet.w.appStore.m_mapApps.set(4, { appid: 4, app_type: 1073741824, display_name: "Fourth" });
  renamed.length = 0;
  duringNames = () => setName(1, "Typed Meanwhile");
  toggle.checked = true;
  toggle.dispatch("change");
  await new Promise((r) => setTimeout(r, 30));
  assert.deepEqual(renamed, [[2, "Super Odyssey PC Recomp"], [4, "Fourth PC Recomp"]]);

  // Add Games waits for the new names before it lists what's in Steam.
  duringNames = () => {};
  setCalls.length = 0;
  toggle.checked = false;
  toggle.dispatch("change");
  cSet.gamesDialog(setDoc);
  await new Promise((r) => setTimeout(r, 40));
  assert.ok(setCalls.indexOf("scanGames") > setCalls.indexOf("recompNames"));
  assert.deepEqual(scannedNames.slice(0, 1).flat(), ["Typed Meanwhile", "Super Mario Odyssey", "Dual Pack PC Recomp", "Real Fourth"]);
});

const recompAboutSample = (overrides = {}) => ({
  name: "Ship of Harkinian",
  version: "1.7.0",
  history: [
    { kind: "updated", version: "1.7.0", at: 1756700000, day: "September 1" },
    { kind: "installed", version: "1.6.0", at: 1756400000, day: "August 29" },
  ],
  minutes: 42,
  lastPlayed: 1756700000,
  repoURL: "https://github.com/HarbourMasters/Shipwright",
  releasesURL: "https://github.com/HarbourMasters/Shipwright/releases",
  issuesURL: "https://github.com/HarbourMasters/Shipwright/issues",
  guideURL: "https://github.com/HarbourMasters/Shipwright#readme",
  updates: [
    { version: "1.7.0", title: "New rendering options", text: "Added widescreen fixes.", at: 1756700000, day: "September 1", url: "https://github.com/HarbourMasters/Shipwright/releases/tag/1.7.0" },
    { version: "1.6.0", title: "Bug fix release", text: "Fixed audio stutter.", at: 1756500000, day: "August 30", url: "https://github.com/HarbourMasters/Shipwright/releases/tag/1.6.0" },
  ],
  pictures: [
    { url: "https://example.com/pic1.png", caption: "Hyrule Field" },
    { url: "https://example.com/pic2.png", caption: "" },
    { url: "https://example.com/pic3.png", caption: "Temple" },
  ],
  stale: false,
  ...overrides,
});

test("ensureRecomp reads cache, fetches when stale, and handles null, failure, and switching games", async () => {
  const c = client();
  const { doc } = makeDoc();
  const calls = [], pending = [];
  let renders = 0;
  c.steamUI.doc = () => doc;
  c.steamUI.panelHost = () => { renders++; return null; };
  c.w.__sra_send = (raw) => {
    const { id, method, params } = JSON.parse(raw);
    if (method === "log" || method === "ps3TrophyIcons") return;
    calls.push({ method, params });
    pending.push({ method, params, reply: (result) => c.w.__sra.receive({ id, result }), fail: (error) => c.w.__sra.receive({ id, error }) });
  };
  const p = recompPanel();
  const page = { appid: 99, bpm: false, shortcut: { name: "Ocarina" }, payload: p, lb: null };
  c.setCurrent(page);

  // fetch:false stale -> redraws once, then fetch:true -> redraws with fresh data
  c.ensureRecomp();
  await new Promise((r) => setImmediate(r));
  assert.deepEqual(calls.map((x) => [x.method, x.params.fetch]), [["recompAbout", false]]);
  pending[0].reply(recompAboutSample({ version: "1.6.0", stale: true }));
  await new Promise((r) => setTimeout(r, 10));
  assert.equal(page.recomp.about.version, "1.6.0");
  assert.equal(renders, 1);
  assert.deepEqual(calls.map((x) => [x.method, x.params.fetch]), [["recompAbout", false], ["recompAbout", true]]);
  pending[1].reply(recompAboutSample({ version: "1.7.0", stale: false }));
  await new Promise((r) => setTimeout(r, 10));
  assert.equal(page.recomp.about.version, "1.7.0");
  assert.equal(renders, 2);

  // null answer does not throw or redraw needlessly
  const pageNull = { appid: 100, bpm: false, shortcut: { name: "Null" }, payload: p, lb: null };
  renders = 0;
  c.setCurrent(pageNull);
  c.ensureRecomp();
  await new Promise((r) => setImmediate(r));
  pending.at(-1).reply(null);
  await new Promise((r) => setTimeout(r, 10));
  assert.equal(pageNull.recomp.about, null);
  assert.equal(renders, 0);

  // rejected call does not throw or clear existing data
  const pageErr = { appid: 101, bpm: false, shortcut: { name: "Err" }, payload: p, lb: null };
  c.setCurrent(pageErr);
  c.ensureRecomp();
  await new Promise((r) => setImmediate(r));
  pending.at(-1).fail("network down");
  await new Promise((r) => setTimeout(r, 10));
  assert.equal(pageErr.recomp.about, undefined);
  assert.equal(renders, 0);

  // late answer after switching to another game is ignored completely
  const pageA = { appid: 102, bpm: false, shortcut: { name: "A" }, payload: p, lb: null };
  const pageB = { appid: 103, bpm: false, shortcut: { name: "B" }, payload: p, lb: null };
  const beforeCalls = calls.length;
  c.setCurrent(pageA);
  c.ensureRecomp();
  await new Promise((r) => setImmediate(r));
  const staleReply = pending.at(-1).reply;
  c.setCurrent(pageB);
  staleReply(recompAboutSample({ version: "9.9.9", stale: true }));
  await new Promise((r) => setTimeout(r, 10));
  assert.equal(pageA.recomp.about, undefined);
  assert.equal(pageB.recomp, undefined);
  assert.equal(renders, 0);
  assert.equal(calls.length, beforeCalls + 1);
});

test("recomp gameLinks and pressable hints distinguish GitHub from RecompLauncher on desktop and Big Picture", () => {
  const c = client(), { doc } = makeDoc(), p = recompPanel();
  const opened = [];
  c.w.__sra_send = (raw) => { const { id, method, params } = JSON.parse(raw); if (method === "openURL") opened.push(params.url); if (method !== "log") queueMicrotask(() => c.w.__sra.receive({ id, result: [] })); };

  // Desktop with all links
  c.setCurrent({ appid: 99, bpm: false, payload: p, recomp: { about: recompAboutSample() } });
  assert.deepEqual([...c.gameLinks(p).map((x) => [...x])], [
    ["Game Page", "https://recomplauncher.com/game/rec-1"],
    ["Updates", "https://github.com/HarbourMasters/Shipwright/releases"],
    ["GitHub", "https://github.com/HarbourMasters/Shipwright"],
    ["Report a Problem", "https://github.com/HarbourMasters/Shipwright/issues"],
  ]);
  const raBtn = c.pressable(doc, "", () => {}, "https://recomplauncher.com/game/rec-1", "Game Page");
  const ghBtn = c.pressable(doc, "", () => {}, "https://github.com/HarbourMasters/Shipwright", "GitHub");
  assert.equal(raBtn.sraActions[1], "View on RecompLauncher");
  assert.equal(ghBtn.sraActions[1], "View on GitHub");

  // Missing repo/releases/issues leaves only existing links
  c.setCurrent({ appid: 99, bpm: false, payload: p, recomp: { about: recompAboutSample({ repoURL: "", releasesURL: null, issuesURL: undefined }) } });
  assert.deepEqual([...c.gameLinks(p).map((x) => [...x])], [["Game Page", "https://recomplauncher.com/game/rec-1"]]);

  // Big Picture opens links via SteamClient.URL.ExecuteSteamURL
  const steamURLs = [];
  c.w.SteamClient.URL = { ExecuteSteamURL: (u) => steamURLs.push(u) };
  c.setCurrent({ appid: 99, bpm: true, payload: p, recomp: { about: recompAboutSample() } });
  const under = doc.createElement("div");
  doc.body.append(under);
  c.steamUI.classes = () => ({ Container: "Container", InPage: "InPage" });
  const [realBar] = c.linkBar(doc, p, under);
  assert.equal(realBar.children.length, 4);
  assert.equal(realBar.children[0].sraActions[1], "View on RecompLauncher");
  assert.equal(realBar.children[2].sraActions[1], "View on GitHub");
  realBar.children[2].click();
  assert.deepEqual(steamURLs, ["steam://openurl/https://github.com/HarbourMasters/Shipwright"]);
});

test("recomp activity shows update cards with removable hero picture and bodyless history events", () => {
  const c = client(), { doc } = makeDoc(), p = recompPanel({ boards: undefined, achievements: [] });
  const opened = [];
  c.w.__sra_send = (raw) => { const { id, method, params } = JSON.parse(raw); if (method === "openURL") opened.push(params.url); if (method !== "log") queueMicrotask(() => c.w.__sra.receive({ id, result: [] })); };
  const gamePart = c.ACTIVITY_PARTS.find(([id]) => id === "game");
  assert.match(gamePart[2], /For RecompLauncher games, the project's updates\./);

  // Desktop: newest update is sra-major with picture, second is normal, history has no body
  c.activity.game = true; c.activity.mine = true;
  c.setCurrent({ appid: 99, bpm: false, payload: p, recomp: { about: recompAboutSample() } });
  const feed = c.activitySection(doc, p);
  const news = feed.querySelectorAll(".sra-news");
  assert.equal(news.length, 2);
  assert.ok(news[0].classList.contains("sra-major"));
  assert.equal(textOf(news[0].querySelector(".sra-news-kind")), "Update 1.7.0");
  assert.equal(news[0].querySelector(".sra-news-pic").firstElementChild.getAttribute("src"), "https://example.com/pic1.png");
  assert.equal(news[0].sraActions[1], "View on GitHub");
  assert.ok(!news[1].classList.contains("sra-major"));
  assert.equal(textOf(news[1].querySelector(".sra-news-kind")), "Update 1.6.0");
  news[0].click();
  assert.equal(opened.at(-1), "https://github.com/HarbourMasters/Shipwright/releases/tag/1.7.0");

  // Broken picture removes blur, picture wrapper, and sra-major class (no hole)
  news[0].querySelector(".sra-news-pic").firstElementChild.dispatch("error");
  assert.ok(!news[0].classList.contains("sra-major"));
  assert.equal(news[0].querySelector(".sra-news-pic"), null);
  assert.equal(news[0].querySelector(".sra-news-blur"), null);

  // History events render without EventBody
  const text = textOf(feed);
  assert.match(text, /updated to version 1\.7\.0/);
  assert.match(text, /installed this game/);
  c.steamUI.classes = () => ({ Event: "Event", EventBody: "EventBody", EventHeadline: "EventHeadline" });
  c.setCurrent({ appid: 99, bpm: true, payload: p, recomp: { about: recompAboutSample() } });
  const bpmFeed = c.activitySection(doc, p);
  const events = bpmFeed.querySelectorAll(".Event");
  assert.equal(events.length, 2);
  for (const ev of events) assert.equal(ev.querySelector(".EventBody"), null);
  const navNodes = [];
  const fakeTree = { CreateNode: () => { const node = { Tree: fakeTree, SetProperties(pr) { this.m_Properties = pr; } }; navNodes.push(node); return node; }, RegisterNavigationItem: () => () => {} };
  const fakeRoot = { Tree: fakeTree, m_element: { contains: () => true }, m_rgChildren: [] };
  c.w.FocusNavController = { m_rgAllContexts: [{ m_rootWindow: doc.defaultView, m_rgGamepadNavigationTrees: [{ m_Root: fakeRoot }] }] };
  c.registerNav(doc, bpmFeed, [], {});
  assert.equal(events.every((ev) => ev.querySelectorAll(".sra-item").length === 0), true);

  // Without pictures, newest update is a normal card; missing url is not a clickable link
  c.setCurrent({ appid: 99, bpm: false, payload: p, recomp: { about: recompAboutSample({ pictures: [], updates: [{ version: "1.7.0", title: "No pic", text: "t", at: 1756700000, day: "September 1" }] }) } });
  const noPicCard = c.activitySection(doc, p).querySelector(".sra-news");
  assert.ok(!noPicCard.classList.contains("sra-major"));
  assert.equal(noPicCard.getAttribute("role"), null);
  assert.equal(noPicCard.getAttribute("tabindex"), null);

  // Switches hide updates and history independently
  c.activity.game = false; c.activity.mine = false;
  c.setCurrent({ appid: 99, bpm: false, payload: p, recomp: { about: recompAboutSample() } });
  const emptyFeed = c.activitySection(doc, p);
  assert.equal(emptyFeed.querySelectorAll(".sra-news").length, 0);
  assert.doesNotMatch(textOf(emptyFeed), /installed this game|updated to version/);
});

test("Big Picture bpmCommunity for recomp filters identical walls, alternates pictures and tiles, guards image sizes, and falls back to Steam hero artwork", () => {
  const c = client(), { doc } = makeDoc();
  const sameRows = Array.from({ length: 10 }, (_, i) => ({ localID: `recomp:${i}`, title: `T${i}`, description: "", points: 5, unlocked: false, colour: "same.png", badgeURL: "same.png", lockedURL: "same.png" }));
  const variedRows = Array.from({ length: 10 }, (_, i) => ({ localID: `recomp:${i}`, title: `T${i}`, description: "", points: 5, unlocked: false, colour: `c${i % 5}.png`, badgeURL: `c${i % 5}.png`, lockedURL: `c${i % 5}.png` }));

  // Wall hidden when < 5 distinct colours; shown when >= 5
  const pSame = recompPanel({ achievements: sameRows });
  c.setCurrent({ appid: 99, bpm: true, payload: pSame, recomp: { about: recompAboutSample() } });
  const sec = c.bpmCommunity(doc, pSame);
  assert.equal(sec.querySelector(".sra-wall"), null);
  const tiles = sec.querySelectorAll(".sra-tile");
  // Picture first, then alternate: pic1, Latest Update, pic2, Guide, pic3, Feedback, then the updates before it
  assert.deepEqual(tiles.map((t) => textOf(t.querySelector(".sra-tile-kind")) || textOf(t.querySelector(".sra-tile-pic").lastElementChild)),
    ["Hyrule Field", "Latest Update", "From the project's page", "Guide", "Temple", "Feedback", "Earlier Update"]);
  assert.equal(tiles[0].sraActions[1], "View on GitHub");
  assert.match(textOf(tiles[3]), /Ship of Harkinian on GitHub.*How to set it up, what works, and what's still missing\./);
  assert.match(textOf(tiles[5]), /Report a problem.*See what others ran into, or tell the makers what went wrong\./);

  // Dimension and error guards on project pictures (keeps 1200x400 = 3:1, removes <400w, >3:1, and errors)
  const pic1Img = tiles[0].querySelector(".sra-tile-pic").querySelectorAll("img")[1];
  Object.defineProperties(pic1Img, { naturalWidth: { value: 1200 }, naturalHeight: { value: 400 } });
  pic1Img.dispatch("load");
  assert.ok(tiles[0].parentElement);
  const pic2Img = tiles[2].querySelector(".sra-tile-pic").querySelectorAll("img")[1];
  Object.defineProperties(pic2Img, { naturalWidth: { value: 399 }, naturalHeight: { value: 300 } });
  pic2Img.dispatch("load");
  assert.equal(tiles[2].parentElement, null);
  const pic3Img = tiles[4].querySelector(".sra-tile-pic").querySelectorAll("img")[1];
  Object.defineProperties(pic3Img, { naturalWidth: { value: 1201 }, naturalHeight: { value: 400 } });
  pic3Img.dispatch("load");
  assert.equal(tiles[4].parentElement, null);
  pic1Img.dispatch("error");
  assert.equal(tiles[0].parentElement, null);

  // With >= 5 distinct colours, wall appears right after first picture
  const pVaried = recompPanel({ achievements: variedRows });
  c.setCurrent({ appid: 99, bpm: true, payload: pVaried, recomp: { about: recompAboutSample() } });
  const vTiles = c.bpmCommunity(doc, pVaried).querySelectorAll(".sra-tile");
  assert.ok(vTiles[1].querySelector(".sra-wall"));

  // Fewer than 2 pictures -> Steam hero artwork card (and NOT dropped for >3:1 Steam hero aspect ratio)
  c.apps.set(99, { appid: 99 });
  c.w.appStore.GetCustomImageURLs = (_, type) => type === 1 ? ["steam-hero.jpg"] : type === 0 ? ["steam-grid.jpg"] : [];
  c.w.appStore.GetIconURLForApp = () => "icon.png";
  c.setCurrent({ appid: 99, bpm: true, payload: pSame, recomp: { about: recompAboutSample({ pictures: [{ url: "https://example.com/only.png", caption: "Only" }] }) } });
  const heroTiles = c.bpmCommunity(doc, pSame).querySelectorAll(".sra-tile");
  assert.deepEqual(heroTiles.map((t) => textOf(t.querySelector(".sra-tile-kind")) || textOf(t.querySelector(".sra-tile-pic").lastElementChild)),
    ["Only", "Latest Update", "Artwork", "Guide", "Feedback", "Earlier Update"]);
  const heroImg = heroTiles[2].querySelector(".sra-tile-pic").querySelectorAll("img")[1];
  assert.equal(heroImg.getAttribute("src"), "steam-hero.jpg");
  Object.defineProperties(heroImg, { naturalWidth: { value: 1920 }, naturalHeight: { value: 620 } });
  heroImg.dispatch("load");
  assert.ok(heroTiles[2].parentElement);

  // No repo and no pictures and no Steam artwork -> still picture card when one exists, or empty message when nothing
  c.w.appStore.GetCustomImageURLs = () => [];
  c.setCurrent({ appid: 99, bpm: true, payload: pSame, recomp: { about: { history: [], updates: [], pictures: [{ url: "https://example.com/p.png", caption: "" }], stale: false } } });
  const noRepoCard = c.bpmCommunity(doc, pSame).querySelector(".sra-tile");
  assert.equal(noRepoCard.getAttribute("role"), "img");
  assert.equal(noRepoCard.sraActions[1], null);

  c.setCurrent({ appid: 99, bpm: true, payload: pSame, recomp: { about: null } });
  assert.match(textOf(c.bpmCommunity(doc, pSame)), /Nothing to show for this game yet\./);
});

test("gameInfo and bpmInfo show Version and Port after existing rows for recomp games when known", () => {
  const c = client(), { doc } = makeDoc(), p = recompPanel({ game: { ...recompPanel().game, details: [{ label: "Console", value: "N64" }] } });
  c.w.CSS = { escape: (s) => s };
  c.steamUI.classes = () => new Proxy({}, { get: (_, k) => String(k) });
  c.apps.set(99, { appid: 99, display_name: "Ocarina" });
  c.w.appStore.GetCustomVerticalCapsuleURLs = () => [];
  c.w.appStore.GetIconURLForApp = () => "icon.png";

  // Desktop (i) panel
  const play = doc.createElement("div"); play.className = "Container InPage";
  const bar = doc.createElement("div"); bar.className = "AppButtonsContainer";
  bar.insertBefore = (n) => bar.children.push(n);
  doc.body.append(play, bar);
  c.setCurrent({ appid: 99, bpm: false, payload: p, recomp: { about: recompAboutSample() } });
  const [panel] = c.gameInfo(doc, p);
  const desktopRows = panel.querySelectorAll(".AssociationList").filter((n) => n.children.length === 2).map((n) => [textOf(n.children[0]), textOf(n.children[1])]);
  assert.deepEqual(desktopRows, [["Console:", "N64"], ["Points:", "10/40"], ["Version:", "1.7.0"], ["Port:", "Ship of Harkinian"]]);

  // Big Picture GAME INFO
  const host = doc.createElement("div"), box = doc.createElement("div"); box.className = "InnerContainer"; host.append(box);
  c.setCurrent({ appid: 99, bpm: true, payload: p, recomp: { about: recompAboutSample() } });
  const bpmNodes = c.bpmInfo(host, p);
  const bpmRows = bpmNodes[1].querySelectorAll(".AssociationList").map((n) => [textOf(n.children[0]), textOf(n.children[1])]);
  assert.deepEqual(bpmRows, [["Console:", "N64"], ["Points:", "10/40"], ["Version:", "1.7.0"], ["Port:", "Ship of Harkinian"]]);

  // Missing version/name omits both rows
  const host2 = doc.createElement("div"), box2 = doc.createElement("div"); box2.className = "InnerContainer"; host2.append(box2);
  c.setCurrent({ appid: 99, bpm: true, payload: p, recomp: { about: { history: [], updates: [], pictures: [], stale: false } } });
  const bareRows = c.bpmInfo(host2, p)[1].querySelectorAll(".AssociationList").map((n) => textOf(n.children[0]));
  assert.deepEqual(bareRows, ["Console:", "Points:"]);
});

test("dressIcons draws real recomp pictures at 128px with grey locked copies, picks first subset picture, and falls back to star on failure", async () => {
  const c = client();
  const draws = [];
  c.w.Image = class {
    set src(v) {
      this._src = v;
      queueMicrotask(() => v.includes("bad") ? this.onerror?.() : this.onload?.());
    }
    get src() { return this._src; }
  };
  c.w.document = {
    createElement: (tag) => {
      assert.equal(tag, "canvas");
      const ops = [];
      const canvas = {
        width: 0, height: 0,
        getContext: () => ({
          imageSmoothingQuality: "", globalAlpha: 1, filter: "none",
          drawImage(img) { ops.push({ src: img.src, alpha: this.globalAlpha, filter: this.filter, w: canvas.width, h: canvas.height }); },
          clearRect() {},
        }),
        toDataURL() {
          const last = ops.at(-1);
          draws.push(last);
          return `data:image/webp;base64,${last.filter === "grayscale(1)" ? "LOCK" : "COL"}:${last.src.slice(0, 18)}`;
        },
      };
      return canvas;
    },
  };
  const real1 = "data:image/png;base64,AAA", real2 = "data:image/jpeg;base64,BBB", bad = "data:image/png;base64,bad";
  const make = () => ({
    state: "matched", provider: "recomp",
    game: { id: "g", title: "Game", raURL: "", iconURL: "", details: [] },
    summary: { text: "", percent: 0, pointsText: "" },
    achievements: [
      { localID: "recomp:1", title: "Real Unlocked", description: "", points: 5, unlocked: true, badgeURL: real1 },
      { localID: "recomp:2", title: "Real Locked", description: "", points: 5, unlocked: false, badgeURL: real2 },
      { localID: "recomp:3", title: "Bad", description: "", points: 5, unlocked: false, badgeURL: bad },
      { localID: "recomp:4", title: "Empty", description: "", points: 5, unlocked: false, badgeURL: "" },
    ],
    subsets: [
      { state: "matched", provider: "recomp", game: { id: "s1", title: "G [Subset - One]", iconURL: "" }, achievements: [
        { localID: "recomp:s1", title: "No pic", description: "", points: 5, unlocked: false, badgeURL: "" },
        { localID: "recomp:s2", title: "Has pic", description: "", points: 5, unlocked: false, badgeURL: real2 },
      ], subsets: [] },
      { state: "matched", provider: "recomp", game: { id: "s2", title: "G [Subset - Two]", iconURL: "" }, achievements: [
        { localID: "recomp:s3", title: "Bad pic", description: "", points: 5, unlocked: false, badgeURL: bad },
      ], subsets: [] },
    ],
  });
  const raw = make(), dressed = await c.dressIcons(make());
  // A page showing stars redraws when the pictures arrive later, and not again for the same ones.
  const strip = (p) => { for (const sp of [p, ...p.subsets]) for (const r of sp.achievements) r.badgeURL = ""; return p; };
  const stars = await c.dressIcons(strip(make()));
  assert.equal(c.same(stars, dressed), false);
  assert.equal(c.same(dressed, await c.dressIcons(make())), true);
  // Some of them first, the rest later.
  const part = make();
  part.achievements[1].badgeURL = "";
  assert.equal(c.same(await c.dressIcons(part), dressed), false);
  // An answer for the game the shortcut had before isn't shown.
  c.apps.set(5, { appid: 5 });
  const page = { appid: 5, payload: { ...stars, game: { ...stars.game, localID: "recomp:new" } } };
  c.pages.set(5, page);
  c.steamUI.achievementStore = () => ({});
  await c.w.__sra.update({ appid: 5, payload: { ...make(), game: { ...stars.game, localID: "recomp:old" } } });
  assert.equal(page.payload.game.localID, "recomp:new");
  await c.w.__sra.update({ appid: 5, payload: { ...make(), game: { ...stars.game, localID: "recomp:new" } } });
  assert.equal(page.payload.pictured, dressed.pictured);
  assert.match(dressed.achievements[0].colour, /COL:data:image\/png/);
  assert.equal(dressed.achievements[0].badgeURL, dressed.achievements[0].colour);
  assert.match(dressed.achievements[0].lockedURL, /LOCK:data:image\/png/);
  assert.match(dressed.achievements[1].colour, /COL:data:image\/jpeg/);
  assert.match(dressed.achievements[1].lockedURL, /LOCK:data:image\/jpeg/);
  assert.equal(dressed.achievements[1].badgeURL, dressed.achievements[1].lockedURL);
  // Broken and empty fall back to the star, a drawing used as it is: making pictures of a whole set froze Steam for half a second.
  for (const r of dressed.achievements.slice(2)) {
    assert.match(r.colour, /^data:image\/svg/);
    assert.match(decodeURIComponent(r.lockedURL), /^data:image\/svg[^<]*<svg [^>]*><filter id="grey".*<g filter="url\(#grey\)" opacity="\.4">[^]*<\/g><\/svg>$/);
  }
  // Subset 1 gets its first real picture (colour), subset 2 gets the star
  assert.match(dressed.subsets[0].game.iconURL, /COL:data:image\/jpeg/);
  assert.match(dressed.subsets[1].game.iconURL, /^data:image\/svg/);
  // Nothing but the pictures, and that there are some, was added
  assert.equal(c.same(dressed, { ...raw, pictured: 3 }), true);
  assert.ok(draws.every((d) => d.w === 128 && d.h === 128 && !d.src.startsWith("data:image/svg")));
  assert.ok(draws.some((d) => d.alpha === 0.4 && d.filter === "grayscale(1)"));
});

test("PS3 and RetroAchievements links, hints, community, and info stay unchanged", () => {
  const c = client(), { doc } = makeDoc();
  const ps3 = { state: "matched", provider: "rpcs3", game: { localID: "S", title: "Demon's Souls", raURL: "", iconURL: "ps3.png", details: [{ label: "Serial", value: "BLUS" }] }, summary: { text: "1/2 trophies (50%)", percent: 50, pointsText: "" }, achievements: [{ localID: "rpcs3:S:1", title: "T1", description: "", grade: "Bronze", unlocked: true, badgeURL: "t.png", colour: "t.png" }] };
  c.setCurrent({ appid: 7, bpm: true, payload: ps3, ps3: { about: { url: "https://rpcs3.net/c", forumURL: "https://forums.rpcs3.net/1", wikiURL: "https://wiki.rpcs3.net/1", status: "Playable", at: 1756700000, day: "September 1" }, pictures: ["art.jpg"] } });
  assert.deepEqual([...c.gameLinks(ps3).map((x) => [...x])], [["Compatibility", "https://rpcs3.net/c"], ["Forum", "https://forums.rpcs3.net/1"], ["Wiki", "https://wiki.rpcs3.net/1"]]);
  assert.equal(c.pressable(doc, "", () => {}, "https://github.com/any/repo", "x").sraActions[1], "View on RPCS3's Site");
  const ps3Comm = textOf(c.bpmCommunity(doc, ps3));
  assert.match(ps3Comm, /RPCS3 Compatibility.*Artwork.*RPCS3 forum topic.*RPCS3 wiki page/);

  const ra = { state: "matched", game: { id: 42, title: "Chrono", consoleName: "SNES", raURL: "https://retroachievements.org/game/42", iconURL: "ra.png", details: [{ label: "Developer", value: "Square" }], forumTopicId: 77 }, summary: { text: "1/2 (50%)", percent: 50, pointsText: "5/10" }, achievements: [{ id: 1, title: "A1", description: "", points: 5, unlocked: true, badgeURL: "a.png", rarity: 5 }] };
  c.setCurrent({ appid: 8, bpm: true, payload: ra, community: { data: { comments: [], masters: [], news: [] } } });
  assert.equal(c.gameLinks(ra)[0][0], "Game Page");
  assert.equal(c.gameLinks(ra)[1][0], "Discussions");
  assert.equal(c.pressable(doc, "", () => {}, "https://github.com/any/repo", "x").sraActions[1], "View on RetroAchievements");
  assert.match(textOf(c.bpmCommunity(doc, ra)), /Comments on Chrono.*Rarest: 5\.0% of players have it.*Top Players/);
});

function subsetFixture({ s1Unlocked = false, s2Unlocked = false, includeUnmatched = false } = {}) {
  const row = (id, unlocked, extra = {}) => ({ id, title: `A${id}`, description: `Desc ${id}`, points: 5, unlocked, badgeURL: `https://ra.org/${id}.png`, hardcore: false, missable: false, rarity: 25, ...(unlocked && { unlockedAt: 1756600000 }), ...extra });
  const sub = (id, name, rows, state = "matched") => ({
    state,
    game: { id, title: `Mario [Subset - ${name}]`, iconURL: `https://ra.org/icon-${id}.png`, raURL: `https://retroachievements.org/game/${id}` },
    summary: { text: `${rows.filter((r) => r.unlocked).length}/${rows.length}`, percent: 0, pointsText: "" },
    achievements: rows,
    subsets: [],
  });
  return {
    state: "matched",
    game: { id: 100, title: "Mario", consoleName: "NES", iconURL: "https://ra.org/icon-100.png", raURL: "https://retroachievements.org/game/100", details: [] },
    summary: { text: "1/2 (50%)", percent: 50, pointsText: "5/10" },
    achievements: [row(1, true), row(2, false)],
    subsets: [
      sub(201, "Bonus", [row(10, s1Unlocked), row(11, false)]),
      sub(202, "Master", [row(20, s2Unlocked), row(21, false), row(22, false)]),
      ...(includeUnmatched ? [sub(203, "Empty", [], "matched"), sub(204, "Unmatched", [row(30, false)], "unmatched")] : []),
    ],
  };
}

function queryStub(c) {
  const queries = new Map();
  const keyStr = (k) => JSON.stringify(k);
  const qc = {
    defaultQueryOptions: (o) => o,
    getQueryCache: () => ({
      build(_, opts) {
        const k = keyStr(opts.queryKey);
        if (!queries.has(k)) queries.set(k, { queryKey: opts.queryKey, state: { data: undefined, dataUpdatedAt: 0 }, cancel() {}, setState(s) { this.state = { ...this.state, ...s }; } });
        return queries.get(k);
      },
    }),
    removeQueries({ queryKey }) {
      const prefix = JSON.stringify(queryKey).slice(0, -1);
      for (const k of [...queries.keys()]) if (k.startsWith(prefix)) queries.delete(k);
    },
  };
  const store = { m_mapMyAchievements: new Map(), m_mapGlobalAchievements: new Map() };
  c.w.App = { m_CurrentUser: { strSteamID: "76561198000000001" } };
  c.steamUI.queryClient = () => qc;
  c.steamUI.achievementStore = () => store;
  return { queries, store, get: (k) => queries.get(keyStr(k))?.state };
}

const plain = (x) => JSON.parse(JSON.stringify(x));

test("setViews covers unstarted, started, recomp bonus sharing game.id, no subsets, PS3, and Saga", async () => {
  const c = client();

  // (i) Unstarted subsets: default is "Base Game", plus each matched subset with achievements
  const unstarted = subsetFixture({ includeUnmatched: true });
  const v1 = c.setViews(unstarted);
  assert.deepEqual(plain(v1.map(({ key, label, icon, earned, total }) => ({ key, label, icon, earned, total }))), [
    { key: "default", label: "Base Game", icon: "https://ra.org/icon-100.png", earned: 1, total: 2 },
    { key: "set:201", label: "Bonus", icon: "https://ra.org/icon-201.png", earned: 0, total: 2 },
    { key: "set:202", label: "Master", icon: "https://ra.org/icon-202.png", earned: 0, total: 3 },
  ]);

  // (ii) A started subset changes only its own count
  const started = subsetFixture({ s1Unlocked: true });
  const v2 = c.setViews(started);
  assert.deepEqual(plain(v2.map(({ key, label, earned, total }) => ({ key, label, earned, total }))), [
    { key: "default", label: "Base Game", earned: 1, total: 2 },
    { key: "set:201", label: "Bonus", earned: 1, total: 2 },
    { key: "set:202", label: "Master", earned: 0, total: 3 },
  ]);

  // (iii) Recomp bonus whose game.id equals the base game's (identified by localID)
  const rRow = (id, unlocked) => ({ localID: `recomp:smo:${id}`, title: `R${id}`, description: "", points: 5, unlocked, badgeURL: "", hardcore: false, missable: false });
  const recomp = await c.dressIcons(recompPanel({
    game: { id: "smo", localID: "recomp:smo", title: "Super Mario Odyssey", iconURL: "", raURL: "https://recomplauncher.com/game/smo", details: [] },
    achievements: [rRow(1, true), rRow(2, false)],
    subsets: [{
      state: "matched", provider: "recomp",
      game: { id: "smo", localID: "recomp:smo:bonus", title: "Super Mario Odyssey [Subset - Bonus]", iconURL: "", raURL: "https://recomplauncher.com/game/smo" },
      summary: { text: "", percent: 0, pointsText: "" },
      achievements: [rRow(3, false), rRow(4, false)],
      subsets: [],
    }],
  }));
  c.w.appStore.m_mapApps.set(42, { appid: 42 });
  c.w.appStore.GetIconURLForApp = (app) => `steam-icon-${app.appid}`;
  const vRecomp = c.setViews(recomp, 42);
  assert.equal(vRecomp.length, 2);
  assert.equal(vRecomp[0].key, "default");
  assert.equal(vRecomp[0].label, "Base Game");
  assert.equal(vRecomp[0].icon, "steam-icon-42");
  assert.equal(vRecomp[1].key, "set:recomp:smo:bonus");
  assert.equal(vRecomp[1].label, "Bonus");
  assert.ok(vRecomp[1].icon);

  // (iv) No subsets
  assert.deepEqual(plain(c.setViews({ ...unstarted, subsets: [] })), []);

  // (v) PS3 and Saga never get views
  assert.deepEqual(plain(c.setViews({ ...unstarted, provider: "rpcs3" })), []);
  assert.deepEqual(plain(c.setViews({ ...unstarted, provider: "saga" })), []);
});

test("seeding a subset view isolates Steam queries without changing steamAchievements, progress, or old stores, and survives new payloads", () => {
  const c = client(), q = queryStub(c);
  const p1 = subsetFixture();
  c.feedSteam(42, p1);

  const snapStore = () => plain({
    ach: c.steamAchievements.get(42),
    prog: c.progress.get(42),
    my: Object.keys(q.store.m_mapMyAchievements.get(42).data.achieved),
    un: Object.keys(q.store.m_mapMyAchievements.get(42).data.unachieved),
  });
  const before = snapStore();
  assert.deepEqual(plain(q.get(["achievements", 42, "schema_v2"]).data.groups.map((g) => [g.id, g.name, g.achievements.map((a) => a.internal_key)])),
    [[0, "", [1, 2]]]);
  const initialUpdated = q.get(["achievements", 42, "schema_v2"]).dataUpdatedAt;

  // Switch to unstarted subset 201 (same payload object: feedSteam's early return must not block switching)
  c.selectView(42, "set:201");
  const subSchema = q.get(["achievements", 42, "schema_v2"]);
  const subUser = q.get(["achievements", 42, "user_achievements", "76561198000000001"]);
  assert.ok(subSchema.dataUpdatedAt > initialUpdated);
  assert.deepEqual(plain(subSchema.data.groups.map((g) => [g.id, g.name, g.achievements.map((a) => a.internal_key)])),
    [[0, "", [10, 11]]]);
  assert.deepEqual(plain(Object.keys(subUser.data.achievements)), ["10", "11"]);
  assert.equal(subUser.data.groups[0].is_achievable, true);
  assert.equal(subUser.data.groups[0].completed_achievements, 0);
  // Everything outside Steam's query cache is untouched
  assert.deepEqual(snapStore(), before);

  // Calling feedSteam with the same payload keeps the chosen subset view
  c.feedSteam(42, p1);
  assert.deepEqual(plain(q.get(["achievements", 42, "schema_v2"]).data.groups[0].achievements.map((a) => a.internal_key)), [10, 11]);

  // A new payload (live unlock in subset 201) keeps subset 201 selected and updates its unlocks
  const p2 = subsetFixture({ s1Unlocked: true });
  c.feedSteam(42, p2);
  assert.equal(c.selectedView.get(42), "set:201");
  assert.equal(q.get(["achievements", 42, "user_achievements", "76561198000000001"]).data.achievements[10].unlocked, true);
  assert.equal(q.get(["achievements", 42, "user_achievements", "76561198000000001"]).data.groups[0].completed_achievements, 1);
  assert.deepEqual(snapStore(), before);

  // A new payload where the shown subset vanished falls back to default
  const p3 = { ...p2, subsets: [p2.subsets[1]] };
  c.feedSteam(42, p3);
  assert.equal(c.selectedView.has(42), false);
  assert.deepEqual(plain(q.get(["achievements", 42, "schema_v2"]).data.groups[0].achievements.map((a) => a.internal_key)), [1, 2]);
});

test("clicking subsets opens the subset view, unmatched subsets open RA, and leaving the achievements page restores default", () => {
  const c = client(), q = queryStub(c), { doc } = makeDoc();
  const openedURLs = [], pushedRoutes = [];
  c.w.__sra_send = (raw) => { const { method, params } = JSON.parse(raw); if (method === "openURL") openedURLs.push(params.url); };
  c.w.SteamClient.URL = { ExecuteSteamURL: (u) => openedURLs.push(u) };
  c.w.CSS = { escape: (s) => s };
  c.steamUI.classes = () => new Proxy({}, { get: (_, k) => String(k) });
  c.steamUI.findClass = (d, k) => d.querySelector("." + k);
  c.apps.set(42, { appid: 42, app_type: 1073741824 });

  let route = "/library/app/42";
  c.w.g_PopupManager.GetExistingPopup = (name) => name === "SP Desktop_uid0" ? { m_popup: { document: doc } } : null;
  c.w.MainWindowBrowserManager = {
    get m_lastLocation() { return { pathname: route }; },
    m_history: { push: (path) => { pushedRoutes.push(path); } },
  };

  // Build Steam's achievements page anchor DOM
  const mountAchDOM = (targetDoc) => {
    const col = targetDoc.createElement("div");
    const header = targetDoc.createElement("div");
    const heading = targetDoc.createElement("div");
    heading.className = "SummaryHeading";
    header.append(heading);
    const body = targetDoc.createElement("div");
    const sw = targetDoc.createElement("div");
    sw.setAttribute("role", "switch");
    body.append(sw);
    col.append(header, body);
    targetDoc.body.replaceChildren(col);
    return { col, header, body };
  };

  const p = subsetFixture({ includeUnmatched: true });
  c.setCurrent({ appid: 42, bpm: false, payload: p, lb: null });
  c.feedSteam(42, p);

  // Desktop subsetRow: matched unstarted subset opens achievements page switched to it; empty/unmatched open RA
  const row = c.subsetRow(doc, p);
  const icons = row.children;
  assert.equal(icons.length, 4);

  // Unmatched subset (index 3) and empty subset (index 2) open RA, never navigate
  icons[3].click();
  icons[2].click();
  assert.deepEqual(openedURLs, ["https://retroachievements.org/game/204", "https://retroachievements.org/game/203"]);
  assert.deepEqual(pushedRoutes, []);

  // Matched unstarted subset (index 0 -> id 201) seeds 201 BEFORE navigation and holds while pending
  icons[0].click();
  assert.deepEqual(pushedRoutes, ["/library/app/42/achievements/my/individual"]);
  assert.deepEqual(plain(q.get(["achievements", 42, "schema_v2"]).data.groups[0].achievements.map((a) => a.internal_key)), [10, 11]);
  // Unfinished navigation (route hasn't updated yet) must NOT reset selection
  c.syncSets();
  assert.equal(c.selectedView.get(42), "set:201");

  // Route lands on achievements page: switcher mounts above toggles/list with tab 201 active
  route = "/library/app/42/achievements/my/individual";
  const { body } = mountAchDOM(doc);
  // Put a fake leaderboards strip before body to verify sets row goes directly before strip
  const fakeStrip = doc.createElement("div");
  fakeStrip.setAttribute("data-sra-lbstrip", "");
  body.before(fakeStrip);
  c.syncSets();
  const setsEl = doc.body.querySelector(".sra-views");
  assert.ok(setsEl);
  assert.equal(setsEl.nextElementSibling, fakeStrip);
  assert.equal(setsEl.getAttribute("role"), "tablist");
  assert.doesNotMatch(source, /\.sra-set[\s.:{,]/);  // the activity's "New subset" entries have the class sra-set
  const tabs = setsEl.querySelectorAll(".sra-view");
  assert.equal(tabs.length, 3);
  assert.equal(tabs[1].classList.contains("sra-view-on"), true);
  assert.equal(tabs[1].getAttribute("aria-selected"), "true");

  // Selecting updates existing nodes in place (no rebuild) and arrow keys move between tabs
  tabs[1].focus();
  setsEl.dispatch("keydown", { key: "ArrowRight" });
  assert.equal(doc.body.querySelector(".sra-views"), setsEl);
  assert.equal(doc.activeElement, tabs[2]);
  assert.equal(tabs[2].classList.contains("sra-view-on"), true);
  assert.deepEqual(plain(q.get(["achievements", 42, "schema_v2"]).data.groups[0].achievements.map((a) => a.internal_key)), [20, 21, 22]);
  // The open subset's name stands over the list, and the game's own set has none
  const title = body.querySelector(".sra-view-title");
  assert.equal(title.textContent, "Master subset");
  setsEl.dispatch("keydown", { key: "Home" });
  assert.equal(title.textContent, "");
  setsEl.dispatch("keydown", { key: "End" });
  assert.equal(title.textContent, "Master subset");

  // Multi-document: overlay Achievements window open at the same time keeps selection after library leaves
  // (the overlay and the in-game menu have Steam's smaller header, over a column that scrolls)
  const { doc: overlayDoc } = makeDoc();
  const part = (className, ...children) => { const n = overlayDoc.createElement("div"); n.className = className; n.append(...children); return n; };
  const block = part("", part("toolbar"), part("list")), scroll = part("", block);
  overlayDoc.body.replaceChildren(part("", part("", part("CompactHeader")), scroll));
  let overlayOpen = true;
  c.w.SteamUIStore = {
    WindowStore: {
      OverlayWindows: [{ params: { appid: 42 }, m_DesktopOverlay: { GetPopupForWindow: (w) => w === "Achievements" && overlayOpen ? { document: overlayDoc } : null } }],
    },
  };
  c.syncSets();
  assert.equal(c.setMounts.size, 2);
  assert.equal(overlayDoc.body.querySelector(".sra-views").parentElement, scroll);
  assert.equal(overlayDoc.body.querySelector(".sra-views").nextElementSibling, block);
  assert.deepEqual([...block.children].map((n) => n.className), ["toolbar", "sra-view-title", "list"]);
  // Steam dropping the node re-mounts it on the next sync
  overlayDoc.body.querySelector(".sra-views").remove();
  c.syncSets();
  assert.ok(overlayDoc.body.querySelector(".sra-views"));

  // Leaving library route removes library mount but keeps overlay mount and selection
  route = "/library/app/42";
  c.syncSets();
  assert.equal(doc.body.querySelector(".sra-views"), null);
  assert.equal(c.setMounts.size, 1);
  assert.equal(c.selectedView.get(42), "set:202");

  // Closing the overlay Achievements window unmounts the last mount and restores default seed
  overlayOpen = false;
  c.syncSets();
  assert.equal(c.setMounts.size, 0);
  assert.equal(c.selectedView.has(42), false);
  assert.deepEqual(plain(q.get(["achievements", 42, "schema_v2"]).data.groups[0].achievements.map((a) => a.internal_key)), [1, 2]);

  // Clicking "View My Achievements" (with a MouseEvent arg) opens the default view
  c.openPage({ type: "click" });
  assert.equal(c.selectedView.has(42), false);
  assert.deepEqual(plain(q.get(["achievements", 42, "schema_v2"]).data.groups[0].achievements.map((a) => a.internal_key)), [1, 2]);

  // Big Picture bpmStuff: clicking matched subset opens subset; unmatched opens RA; controller switcher uses carousel + registerNav
  const { doc: padDoc } = makeDoc();
  let padRoute = "/library/app/42";
  const padNavs = [];
  c.w.SteamUIStore = {
    Navigate: (path) => { padNavs.push(path); padRoute = path; },
    WindowStore: { GamepadUIMainWindowInstance: { BrowserWindow: { document: padDoc }, m_history: { get location() { return { pathname: padRoute }; } } }, OverlayWindows: [] },
  };
  const navNodes = [];
  const fakeTree = { CreateNode: () => { const node = { Tree: fakeTree, SetProperties(pr) { this.m_Properties = pr; } }; navNodes.push(node); return node; }, RegisterNavigationItem: () => () => {} };
  const fakeRoot = { Tree: fakeTree, m_element: { contains: () => true }, m_rgChildren: [] };
  c.w.FocusNavController = { m_rgAllContexts: [{ m_rootWindow: padDoc.defaultView, m_rgGamepadNavigationTrees: [{ m_Root: fakeRoot }] }] };
  c.setCurrent({ appid: 42, bpm: true, payload: p, lb: null });
  const stuff = c.bpmStuff(padDoc, p);
  const subItems = stuff.querySelectorAll(".sra-carousel").at(-1).querySelectorAll(".sra-item");
  openedURLs.length = 0;
  subItems[3].click();  // unmatched
  assert.deepEqual(openedURLs, ["steam://openurl/https://retroachievements.org/game/204"]);
  subItems[0].click();  // matched subset 201
  assert.deepEqual(padNavs, ["/library/app/42/achievements/my/individual"]);
  mountAchDOM(padDoc);
  c.syncSets();
  const padSets = padDoc.body.querySelector(".sra-views-pad");
  assert.equal(padSets.nextElementSibling.className, "sra-view-title");
  assert.ok(padSets && padSets.querySelector(".sra-carousel"));
  const focusables = navNodes.filter((n) => n.m_Properties.focusable);
  assert.equal(focusables[0].m_Properties.actionDescriptionMap[1], "Show Base Game");
  // X opens RA page via steamBrowser
  openedURLs.length = 0;
  padSets.querySelectorAll(".sra-item")[1].dispatch("vgp_onbuttondown", { detail: { button: 3 } });
  assert.deepEqual(openedURLs, ["steam://openurl/https://retroachievements.org/game/201"]);

  // Payload going away cleans up mount and selection
  c.feedSteam(42, null);
  assert.equal(c.setMounts.size, 0);
  assert.equal(c.selectedView.size, 0);
  assert.equal(padDoc.body.querySelector(".sra-views-pad"), null);

  // Account change cleans up RA mount and selection, and dispose cleans up everything
  c.feedSteam(42, p);
  c.selectView(42, "set:201");
  c.syncSets();
  assert.equal(c.setMounts.size, 1);
  c.signedInChanged();
  assert.equal(c.setMounts.size, 0);
  assert.equal(c.selectedView.size, 0);

  c.feedSteam(42, p);
  c.selectView(42, "set:201");
  c.syncSets();
  c.w.__sra.dispose();
  assert.equal(c.setMounts.size, 0);
  assert.equal(c.selectedView.size, 0);
  assert.equal(padDoc.body.querySelector(".sra-views-pad"), null);
});

test("Community Achievements gallery shows unowned/uninstalled covers, and downloads + highlights when installed", async () => {
  const c = client();
  const { doc } = makeDoc();
  let state = [{ appid: 32440, title: "LEGO® Star Wars™: The Complete Saga", exe: "LEGOStarWarsSaga.exe", count: 41, enabled: false, cached: false }];
  const configured = [];
  c.w.__sra_send = (raw) => {
    const { id, method, params } = JSON.parse(raw);
    if (method === "log") return;
    let result = [];
    if (method === "settings") {
      result = {
        ps3: { path: "", custom: false, profiles: [], profile: "", firmware: false, consoleIcons: false },
        recomp: null, username: null, openAtLogin: false, keepDebugPort: true, emulators: [], updateVersion: null,
      };
    } else if (method === "communityGames") {
      result = state;
    } else if (method === "configureCommunity") {
      configured.push(params);
      state = state.map((g) => g.appid === params.appid ? { ...g, enabled: params.enabled, cached: true } : g);
      result = state;
    } else if (method === "getPanel") {
      result = { state: "matched", provider: "saga", game: { localID: "saga:32440", title: state[0].title, consoleName: "PC", iconURL: "", raURL: "", details: [] }, summary: { text: "0/41 unlocked", pointsText: "0 / 980G", percent: 0 }, achievements: [], news: [], subsets: [] };
    }
    queueMicrotask(() => c.w.__sra.receive({ id, result }));
  };
  c.steamUI.surface = () => ({ doc, bpm: false });

  // Visible in Community Achievements even when not in the user's library / not installed, but disabled.
  c.openSettings(null, "community");
  await new Promise((r) => setTimeout(r, 30));
  const cover = doc.body.querySelector(".sra-community-cover");
  assert.ok(cover);
  assert.equal(cover.disabled, true);
  assert.equal(cover.getAttribute("aria-pressed"), "false");
  assert.match(textOf(cover), /Not installed/);
  cover.click();
  await new Promise((r) => setTimeout(r, 20));
  assert.deepEqual(configured, []);

  // Once installed in Steam, clicking downloads, enables, and highlights the cover.
  c.w.appStore.m_mapApps.set(32440, { appid: 32440, display_name: state[0].title, installed: true });
  c.openSettings(null, "community");
  await new Promise((r) => setTimeout(r, 30));
  const installedCover = doc.body.querySelector(".sra-community-cover");
  assert.equal(installedCover.disabled, false);
  assert.match(textOf(installedCover), /Download & enable/);
  installedCover.click();
  await new Promise((r) => setTimeout(r, 30));
  assert.deepEqual(configured, [{ appid: 32440, enabled: true }]);
  assert.equal(installedCover.getAttribute("aria-pressed"), "true");
  assert.match(textOf(installedCover), /Enabled/);

  // Clicking again disables tracking, clears the highlight, and shows cached Enable state.
  installedCover.click();
  await new Promise((r) => setTimeout(r, 30));
  assert.deepEqual(configured, [{ appid: 32440, enabled: true }, { appid: 32440, enabled: false }]);
  assert.equal(installedCover.getAttribute("aria-pressed"), "false");
  assert.match(textOf(installedCover), /Enable/);

  c.w.__sra.dispose();
});

test("a page with nothing to show yet asks for the pictures it shows first", async () => {
  const c = client(), asked = [];
  c.steamUI.shortcut = async () => ({ appid: 12, name: "Game", exe: "rpcs3", launchOptions: "" });
  c.w.__sra_send = (raw) => { const { method, params } = JSON.parse(raw); if (method === "getPanel") asked.push(params); };
  for (const payload of [null, { state: "matched", provider: "rpcs3", game: { localID: "S" }, achievements: [] }]) {
    c.setCurrent({ appid: 12, payload });
    c.load(12, "getPanel");
    await new Promise((done) => setImmediate(done));
  }
  assert.deepEqual(asked.map((p) => [p.artwork, p.first]), [[false, true], [false, false]]);
});

test("window.__sra.update accepts Recomp pack subgame updates and rejects unrelated games", async () => {
  const c = client();
  c.steamUI.achievementStore = () => ({ m_mapMyAchievements: new Map(), m_mapGlobalAchievements: new Map() });
  c.w.appStore.m_mapApps.set(77, { appid: 77, app_type: 1073741824 });
  const packPage = {
    appid: 77,
    payload: { state: "noSet", provider: "recomp", game: { localID: "recomp:pack", title: "Pack", details: [] }, achievements: [] },
  };
  c.pages.set(77, packPage);
  c.setCurrent(null);

  // Pack resolves from recomp:pack -> recomp:pack--a: update must be accepted into page.payload.
  const subPayload = {
    state: "matched", provider: "recomp",
    game: { localID: "recomp:pack--a", title: "Pack A", details: [] },
    summary: { text: "1/1 (100%)", percent: 100, pointsText: "10 / 10 points" },
    achievements: [{ localID: "recomp:pack--a:1", title: "One", description: "Done", points: 10, unlocked: true, hardcore: true, badgeURL: "", icon: "trophy" }],
  };
  await c.w.__sra.update({ appid: 77, payload: subPayload });
  assert.equal(c.pages.get(77).payload.game.localID, "recomp:pack--a");

  // Unrelated game ID must still be rejected.
  const otherPayload = {
    state: "matched", provider: "recomp",
    game: { localID: "recomp:other", title: "Other", details: [] },
    achievements: [],
  };
  await c.w.__sra.update({ appid: 77, payload: otherPayload });
  assert.equal(c.pages.get(77).payload.game.localID, "recomp:pack--a");
});

test("bpmInfo guards missing achievement points against NaN", () => {
  const c = client(), { doc, makeNode } = makeDoc();
  c.w.CSS = { escape: (s) => s };
  const host = makeNode("div"), inner = makeNode("div");
  inner.className = "cqJul5CqzuU-";
  host.append(inner);
  const p = {
    state: "matched", provider: "recomp",
    game: { localID: "recomp:g", title: "Game", consoleName: "PC", details: [] },
    achievements: [{ localID: "recomp:g:1", title: "A", description: "B", unlocked: false }],
  };
  c.setCurrent({ appid: 10, bpm: true, payload: p });
  c.bpmInfo(host, p);
  assert.doesNotMatch(textOf(inner), /NaN/);
  assert.match(textOf(inner), /worth 0 points/);
});

test("recompPic unregisters controller focus and shifts focus to an adjacent tile on removal", () => {
  const c = client(), { doc } = makeDoc();
  const p = {
    state: "matched", provider: "recomp",
    game: { localID: "recomp:g", title: "Game", consoleName: "PC", details: [] },
    achievements: [],
  };
  c.setCurrent({
    appid: 10, bpm: true, payload: p,
    recomp: {
      about: {
        name: "Game",
        repoURL: "https://github.com/dev/game",
        guideURL: "https://github.com/dev/game#readme",
        pictures: [
          { url: "https://raw.githubusercontent.com/dev/game/HEAD/broken.png", caption: "Broken" },
          { url: "https://raw.githubusercontent.com/dev/game/HEAD/small.png", caption: "Small" },
        ],
        updates: [],
      },
    },
  });
  const sec = c.bpmCommunity(doc, p);
  const unregistered = [];
  const focusedNodes = [];
  const fakeTree = {
    CreateNode: () => {
      const node = { Tree: fakeTree, SetProperties(props) { this.m_Properties = props; }, BTakeFocus() { focusedNodes.push(node); } };
      return node;
    },
    RegisterNavigationItem: (node, el) => () => unregistered.push(el),
  };
  const fakeRoot = { Tree: fakeTree, m_element: { contains: () => true }, m_rgChildren: [] };
  c.w.FocusNavController = { m_rgAllContexts: [{ m_rootWindow: doc.defaultView, m_rgGamepadNavigationTrees: [{ m_Root: fakeRoot }] }] };
  const cleanups = [];
  c.registerNav(doc, sec, cleanups, {});

  const items = sec.querySelectorAll(".sra-item");
  assert.ok(items.length >= 2);
  const firstTile = items[0], secondTile = items[1];
  doc.activeElement = firstTile;

  // Trigger image error on the focused tile -> must unregister once, remove DOM node, and focus neighbor.
  firstTile.querySelector("img").dispatch("error");
  assert.equal(unregistered.filter((el) => el === firstTile).length, 1);
  assert.equal(firstTile.isConnected, false);
  assert.equal(focusedNodes[0], secondTile.sraNode);

  // Calling the panel cleanup later must not double-unregister the already removed tile.
  cleanups.forEach((fn) => fn());
  assert.equal(unregistered.filter((el) => el === firstTile).length, 1);
});

test("ps3Changed('recomp') clears RecompLauncher sessions, progress, playtime, and current.recomp", async () => {
  const c = client();
  const ov = { appid: 12, app_type: 1073741824, minutes_playtime_forever: 2, rt_last_time_played: 50 };
  const entry = { details: { nPlaytimeForever: 2, rtLastTimePlayed: 50 } };
  c.apps.set(12, ov);
  c.details.set(12, entry);
  c.steamUI.details = async () => ({ strShortcutExe: "/recomplauncher", strShortcutLaunchOptions: "--play g" });
  c.steamUI.achievementStore = () => ({ m_mapMyAchievements: new Map(), m_mapGlobalAchievements: new Map() });
  let localRows = [{ appid: 12, provider: "recomp", unlocked: 2, total: 5, minutes: 40, lastPlayed: 900 }];
  c.w.__sra_send = (raw) => {
    const { id, method } = JSON.parse(raw);
    if (method === "log") return;
    queueMicrotask(() => c.w.__sra.receive({ id, result: method === "localProgress" ? localRows : method === "getPanel" ? { state: "noSet", provider: "recomp", game: { localID: "recomp:g", title: "G", details: [] }, achievements: [] } : [] }));
  };

  await c.syncLocal([{ appid: 12, name: "G", exe: "/recomplauncher", launchOptions: "--play g" }]);
  assert.ok(c.recompGames.has(12));
  assert.ok(c.progress.has(12));
  assert.ok(c.playtimes.has(12));

  c.sessions.set(12, { local: { appid: 12 }, ps3: false, community: false, matched: true });
  c.sessions.set(99, { local: { appid: 99 }, ps3: true, community: false, matched: true });
  c.setCurrent({
    appid: 12,
    payload: { state: "matched", provider: "recomp", game: { localID: "recomp:g", title: "G", details: [] }, achievements: [] },
    recomp: { about: { name: "Stale" } },
  });

  // Switch folder to one where the game no longer exists -> stale local state must be wiped.
  localRows = [];
  await c.ps3Changed("recomp");
  assert.equal(c.sessions.has(12), false);
  assert.equal(c.sessions.has(99), true);
  assert.equal(c.progress.has(12), false);
  assert.equal(c.playtimes.has(12), false);
  assert.equal(ov.minutes_playtime_forever, 2);
  assert.equal(c.getCurrent().recomp, null);
});

test("openRA and steamBrowser reject non-https URLs in Big Picture", () => {
  const c = client();
  const opened = [];
  c.w.SteamClient.URL = { ExecuteSteamURL: (u) => opened.push(u) };
  c.setCurrent({ appid: 10, bpm: true });

  c.openRA("javascript:alert(1)");
  c.openRA("steam://run/123");
  c.openRA("http://example.com");
  c.openRA(null);
  c.steamBrowser("javascript:alert(1)");
  c.steamBrowser("file:///etc/passwd");
  assert.deepEqual(opened, []);

  c.openRA("https://retroachievements.org/game/1");
  c.steamBrowser("https://github.com/dev/game");
  assert.deepEqual(opened, [
    "steam://openurl/https://retroachievements.org/game/1",
    "steam://openurl/https://github.com/dev/game",
  ]);
});

test("future local/community providers work with isLocal, isCommunity, resetProvider, and loadForOverlay generation guards", async () => {
  const c = client();
  const futurePayload = { state: "matched", provider: "future-community", game: { localID: "fc:1", title: "Future", details: [] }, achievements: [] };
  assert.equal(c.isLocal(futurePayload), true);
  assert.equal(c.isCommunity(futurePayload), true);
  assert.equal(c.isLocal({ state: "matched", achievements: [] }), false);
  assert.equal(c.isCommunity({ state: "matched", provider: "rpcs3" }), false);
  assert.equal(c.isCommunity({ state: "matched", provider: "recomp" }), false);

  // resetProvider isolates state by provider name even for a brand-new provider.
  c.sessions.set(1, { local: { appid: 1 }, provider: "future-community", matched: true });
  c.sessions.set(2, { local: { appid: 2 }, provider: "rpcs3", ps3: true, matched: true });
  c.providerGames("future-community").add(1);
  c.progress.set(1, { unlocked: 1, total: 2, local: true });
  await c.resetProvider("future-community");
  assert.equal(c.sessions.has(1), false);
  assert.equal(c.sessions.has(2), true);
  assert.equal(c.progress.has(1), false);

  // loadForOverlay seeds normally, and drops a stale in-flight recomp panel if resetProvider('recomp') runs meanwhile.
  c.w.App = { m_CurrentUser: { strSteamID: "76561198000000000" } };
  c.apps.set(30, { appid: 30, app_type: 1073741824 });
  c.steamUI.details = async () => ({ strShortcutExe: "/recomplauncher", strShortcutLaunchOptions: "--play g" });
  c.steamUI.achievementStore = () => ({ m_mapMyAchievements: new Map(), m_mapGlobalAchievements: new Map() });
  let resolvePanel;
  c.w.__sra_send = (raw) => {
    const { id, method } = JSON.parse(raw);
    if (method === "log") return;
    if (method === "getPanel") {
      resolvePanel = () => c.w.__sra.receive({
        id,
        result: { state: "matched", provider: "recomp", game: { localID: "recomp:g", title: "G", details: [] }, achievements: [{ localID: "recomp:g:1", title: "A", description: "B", unlocked: true, points: 10, badgeURL: "", icon: "trophy" }] },
      });
    } else {
      queueMicrotask(() => c.w.__sra.receive({ id, result: [] }));
    }
  };
  const freshOverlay = c.loadForOverlay(30, "getPanel");
  await new Promise(setImmediate);
  resolvePanel();
  await freshOverlay;
  assert.equal(c.seeded.has(30), true);
  c.seeded.delete(30);

  const pendingOverlay = c.loadForOverlay(30, "getPanel");
  await new Promise(setImmediate);
  await c.resetProvider("recomp");
  resolvePanel();
  await pendingOverlay;
  assert.equal(c.seeded.has(30), false);
});

test("pollLocal works for PS3 sessions without ReferenceError and drops stale replies after resetProvider", async () => {
  const c = client();
  c.w.App = { m_CurrentUser: { strSteamID: "76561198000000000" } };
  c.apps.set(50, { appid: 50, app_type: 1073741824 });
  c.steamUI.achievementStore = () => ({ m_mapMyAchievements: new Map(), m_mapGlobalAchievements: new Map() });
  const sent = [];
  c.w.NotificationStore = {
    m_nNextTestNotificationID: 1,
    GetNotificationTargets: () => ({ 1: { strTest: "Achievement", proto: { fromObject: (o) => { sent.push(o.achievement_id); return { serializeBinary() {} }; } } } }),
    OnNotification() {},
  };
  c.w.steamUI = c.steamUI;

  const ps3Panel = {
    state: "matched",
    provider: "rpcs3",
    game: { localID: "rpcs3:BLUS12345", title: "PS3 Game", consoleName: "PlayStation 3", iconURL: "", raURL: "", details: [] },
    summary: { text: "1/2 trophies (50%)", pointsText: "", percent: 50 },
    achievements: [
      { localID: "rpcs3:NPWR01234_00:0", title: "First Trophy", description: "Earned", grade: "Bronze", badgeURL: "", unlocked: true, hardcore: false, unlockedAt: 1700000000, missable: false },
      { localID: "rpcs3:NPWR01234_00:1", title: "Second Trophy", description: "Locked", grade: "Silver", badgeURL: "", unlocked: false, hardcore: false, missable: false },
    ],
  };

  let resolvePoll;
  c.w.__sra_send = (raw) => {
    const { id, method } = JSON.parse(raw);
    if (method === "log") return;
    if (method === "localPoll") {
      resolvePoll = (update) => c.w.__sra.receive({ id, result: update });
    } else {
      queueMicrotask(() => c.w.__sra.receive({ id, result: method === "ps3TrophyIcons" ? null : [] }));
    }
  };

  // Normal PS3 poll succeeds (previously threw ReferenceError: ps3Setup is not defined) and emits trophy toast.
  const session = { local: { appid: 50, name: "PS3 Game", exe: "/usr/bin/rpcs3", launchOptions: "--no-gui /g" }, ps3: true, provider: "rpcs3", start: true, since: 1699999900 };
  const p1 = c.pollLocal(50, session);
  await new Promise(setImmediate);
  resolvePoll({ panel: ps3Panel, unlocks: ["rpcs3:NPWR01234_00:0"], restart: false });
  await p1;
  assert.equal(session.start, false);
  assert.equal(c.seeded.has(50), true);
  assert.deepEqual(sent, ["rpcs3:NPWR01234_00:0"]);

  // Stale in-flight PS3 poll is discarded if resetProvider("rpcs3") runs meanwhile.
  c.seeded.delete(50);
  const p2 = c.pollLocal(50, session);
  await new Promise(setImmediate);
  await c.resetProvider("rpcs3");
  resolvePoll({ panel: ps3Panel, unlocks: [], restart: false });
  await p2;
  assert.equal(c.seeded.has(50), false);
});

test("inject.js contains no dangling references to removed provider globals", () => {
  for (const removed of ["ps3Setup", "recompSetup", "sagaIcons"]) {
    assert.equal(new RegExp(`\\b${removed}\\b`).test(source), false, `Found dangling identifier: ${removed}`);
  }
});

test("Show in Installed lets installed shortcuts into Big Picture's Installed tab, and only there", () => {
  const c = client(new Map([["sra-show-in-installed", "1"]]));
  class Overview { constructor(appid, shortcut, installed) { Object.assign(this, { appid, shortcut, local_per_client_data: { installed } }); } BIsShortcut() { return this.shortcut; } }
  const original = Overview.prototype.BIsShortcut;
  for (const a of [new Overview(1, false, true), new Overview(2, true, true), new Overview(3, true, false)]) c.apps.set(a.appid, a);
  // As Steam builds them (docs/steam-internals.md Q19).
  const computed = (filter) => ({ derivation() { return [...c.apps.values()].filter(filter).filter((a) => !a.BIsShortcut()).map((a) => a.appid); }, trackAndCompute() { this.value = this.derivation(); } });
  const all = computed(() => true), local = computed((a) => a.local_per_client_data.installed);
  const derivations = [all.derivation, local.derivation];
  c.w.collectionStore = { [Symbol("mobx administration")]: { values_: new Map([["allGamesCollection", all], ["localGamesCollection", local]]) } };
  c.steamUI.mobxObservable = { box: (v) => ({ get: () => v, set: (n) => { v = n; } }) };
  c.syncAllGames();
  assert.deepEqual([...local.derivation()], [1, 2]);  // 3 is a RetroAchievements game without a ROM
  assert.deepEqual([...all.derivation()], [1]);       // its own switch, which is off
  assert.equal(c.apps.get(2).BIsShortcut(), true);    // everywhere else it stays a shortcut
  assert.notEqual(local.derivation, derivations[1]);
});

test("Add game… adds a file or program by hand, keeps it through a scan, and lists it once it's in Steam", async () => {
  const storage = new Map(), c = client(storage), { doc } = makeDoc();
  c.artwork.on = false;
  const added = { launch: {} }, sent = [];
  const A = c.w.SteamClient.Apps;
  A.AddShortcut = (name, bundle) => { added.bundle = bundle; return 901; };
  A.SetShortcutName = (_, v) => { added.name = v; };
  A.SetShortcutExe = (_, v) => { added.launch.exe = v; };
  A.SetShortcutStartDir = (_, v) => { added.launch.startDir = v; };
  A.SetShortcutLaunchOptions = (_, v) => { added.launch.launchOptions = v; };
  c.w.collectionStore = { userCollections: [] };
  const game = (p) => ({ path: p.path, title: "My Hack", folder: "/games", isProgram: false, consoleId: 3, consoleName: "SNES", cores: [], tracked: p.opener !== "program",
    openers: [{ id: "retroarch", name: "RetroArch" }], opener: p.opener ?? "retroarch", programName: p.program && "Other", bundle: "/Chess.app",
    shortcut: { name: "My Hack", exe: p.program ? `"${p.program}"` : '"/RetroArch"', launchOptions: `"${p.path}"`, startDir: '"/"', bundle: "/RetroArch.app" } });
  c.w.__sra_send = (raw) => {
    const { id, method, params } = JSON.parse(raw);
    if (method === "log") { if (params.level === "error") console.error("SRA ERROR:", params.message); return; }
    sent.push({ method, params });
    const result = method === "scanGames" ? { folders: [], items: [{ id: "/games/hack.sfc", title: "hack", folder: "/games", status: "ready", statusText: "Ready", emulatorChoices: [] }] }
      : method === "manualGame" ? params.path === "/gone" ? { error: "Can't find gone." } : game(params)
      : method === "chooseRomFile" ? { path: "/apps/Other" } : method === "checkLaunch" ? { tracked: false } : [];
    queueMicrotask(() => c.w.__sra.receive({ id, result }));
  };
  const settle = () => new Promise((r) => setTimeout(r, 15));
  const button = (text) => doc.body.querySelectorAll("button").find((b) => textOf(b) === text);
  const input = (name) => doc.body.querySelector(`[aria-label=${name}]`);
  const rows = () => doc.body.querySelectorAll(".sra-game").map((r) => r.game);

  c.gamesDialog(doc, null, [{ id: 3, name: "SNES" }]);
  await settle();
  assert.equal(rows().length, 1);
  button("Add game…").click();
  const path = input("Game file or program");
  assert.equal(button("Add to list").disabled, true);

  path.value = "/gone"; path.dispatch("change");
  await settle();
  assert.match(textOf(doc.body), /Can't find gone\./);
  assert.equal(button("Add to list").disabled, true);

  path.value = "/games/hack.sfc"; path.dispatch("change");
  await settle();
  assert.equal(input("Name").value, "My Hack");
  assert.match(textOf(doc.body), /Achievements show if RetroAchievements knows this game/);

  // Another program to open it with, and launch options of the user's own.
  const openWith = input("Open with");
  openWith.value = "other"; openWith.dispatch("change");
  await settle();
  assert.equal(sent.filter((s) => s.method === "manualGame").at(-1).params.program, "/apps/Other");
  assert.match(textOf(doc.body), /without achievements/);
  input("Launch options").value = '--fast "/games/hack.sfc"'; input("Launch options").dispatch("change");
  input("Name").value = "Best Hack"; input("Name").dispatch("input");
  await settle();
  button("Add to list").click();
  // It takes the place of the row the scan found for the same file, also after another scan.
  assert.deepEqual(rows().map((g) => g.title), ["Best Hack"]);

  button("Change how it starts").click();
  await settle();
  // Typed paths get quotes, a whole command doesn't, and a wrapped line is still one command.
  for (const [name, typed, want] of [["Start in", "/My Games/x", '"/My Games/x"'], ["Target", "/My Games/celeste", '"/My Games/celeste"'],
    ["Target", "/usr/bin/flatpak run org.x", "/usr/bin/flatpak run org.x"], ["Launch options", "-a\n-b", "-a -b"]]) {
    input(name).value = typed; input(name).dispatch("change");
    assert.equal(input(name).value, want);
  }
  button("Cancel").click();
  button("Change how it starts").click();
  await settle();
  assert.equal(input("Launch options").value, '--fast "/games/hack.sfc"');
  button("Save").click();
  assert.equal(rows().length, 1);

  button("Add 1 game to Steam").click();
  await settle();
  assert.deepEqual(added, { bundle: "/RetroArch.app", name: "Best Hack", launch: { exe: '"/apps/Other"', startDir: '"/"', launchOptions: '--fast "/games/hack.sfc"' } });
  assert.equal(storage.get("sra-manual-games"), "[901]");

  // A later visit: the scan can't tell what it is, and it's still listed.
  c.apps.set(901, { appid: 901, display_name: "Best Hack", app_type: 0 });
  c.gamesDialog(doc, null, []);
  await settle();
  assert.ok(rows().some((g) => g.appid === 901 && g.title === "Best Hack"));
});

// Steam's own components, as far as the script looks at them: by their source text.
const CONTROL_TEXT = {
  Toggle: "(`ToggleField`,", Dropdown: "(`DropDownField`,", Text: "childrenContainerWidth:`fixed` element?.focus", Button: "accessibilityNameOrder: childrenLayout:",
  Field: "transparentBackground: verticalAlignment: iconLocation: accessibilityId: explainerTitle:", Section: "DialogSettingsSection",
  Confirm: "strMiddleButtonText: bAlertDialog: onGamepadCancel:", Frame: "titleClassName: aria-labelledby", Focusable: '"flow-children": focusWithinClassName: onActivate:',
  showModal: "async function x(){bHideMainWindowForPopouts:!0}", Primary: "_DialogLayout Primary", Secondary: "_DialogLayout Secondary",
};
const pagesClient = (without) => {
  const shown = [], controls = Object.fromEntries(Object.entries(CONTROL_TEXT).filter(([name]) => name !== without).map(([name, text]) =>
    [name, Object.assign((el) => { if (name === "showModal") shown.push(el); }, { toString: () => text })]));
  let state = [], at = 0;
  const React = {
    createElement: (type, props, ...children) => ({ type, props: { ...props, children } }),
    useState: (v) => { const i = at++; if (!(i in state)) state[i] = v; return [state[i], (n) => { state[i] = n; }]; },
    useMemo: () => false,
    useEffect: (run) => { const i = at++; if (!(i in state)) { state[i] = true; run(); } },
  };
  const factory = { jsx: (type, props, key) => ({ type, props, key }), jsxs: (type, props, key) => ({ type, props, key }) };
  const real = { ...factory }, changes = [], library = [{ nFolderIndex: 0, strFolderPath: "/Steam", nUsedSize: 10, nAppSize: 10, vecApps: [{ nAppID: 440 }] }];
  const InstallFolder = { GetInstallFolders: async () => library };
  const c = client(new Map(), { __sra_modules: [{ React, factory, ...controls }], installFolderStore: { OnInstallFolderChanges: (i) => changes.push(i) },
    SteamClient: { Apps: {}, InstallFolder, GameSessions: { RegisterForAppLifetimeNotifications: () => null } }, collectionStore: { userCollections: [] } });
  const app = (appid, shortcut) => c.apps.set(appid, { appid, app_type: shortcut ? 1073741824 : 1, display_name: `Game ${appid}`, sort_as: "", rt_last_time_played: 7 });
  app(440, false); app(12, true); app(13, true);
  c.steamUI.shortcut = async (appid) => ({ appid, name: `Game ${appid}`, exe: "/emu", launchOptions: `"/roms/${appid}"` });
  const sent = [], answers = {};
  c.w.__sra_send = (raw) => {
    const { id, method, params } = JSON.parse(raw);
    if (method === "log") return;
    sent.push({ method, params });
    const a = answers[method];
    queueMicrotask(() => c.w.__sra.receive({ id, result: typeof a === "function" ? a(params) : a ?? [] }));
  };
  // Draws one of the script's components again and again, keeping its state.
  const draw = (type, props) => { at = 0; return type(props); };
  return { ...c, React, factory, real, controls, InstallFolder, changes, shown, sent, answers, draw, reset: () => { state = []; } };
};
const pause = () => new Promise((r) => setTimeout(r, 15));
const elementText = (e) => e == null || e === false ? "" : Array.isArray(e) ? e.map(elementText).join(" ") : typeof e === "object" ? elementText(e.props?.children) : String(e);

test("Steam's Storage page gets the games the app knows, and its own list back afterwards", async () => {
  const c = pagesClient();
  c.answers.gameStorage = [{ appid: 12, folder: 0, size: 500 }, { appid: 99, folder: 0, size: 9 }, { appid: 13, folder: 4, size: 9 }];
  assert.equal((await c.w.SteamClient.InstallFolder.GetInstallFolders())[0].vecApps.length, 1);
  await pause();
  assert.deepEqual(c.changes, [0]);  // Steam is told to ask again
  assert.deepEqual(c.sent.find((s) => s.method === "gameStorage").params.folders, [{ index: 0, path: "/Steam" }]);
  const [folder] = await c.w.SteamClient.InstallFolder.GetInstallFolders();
  // 99 isn't in Steam any more, and there is no library 4.
  assert.deepEqual([...folder.vecApps].map((a) => a.nAppID), [440, 12]);
  assert.equal(folder.vecApps[1].nUsedSize, 500);
  assert.equal(folder.vecApps[1].rtLastPlayed, 7);
  assert.equal(folder.nUsedSize, 510);
  await pause();
  assert.deepEqual(c.changes, [0]);  // the same answer isn't news

  const hooked = c.InstallFolder.GetInstallFolders;
  c.w.__sra.dispose();
  assert.notEqual(c.InstallFolder.GetInstallFolders, hooked);
  assert.equal((await c.InstallFolder.GetInstallFolders())[0].vecApps.length, 1);
  assert.equal(c.factory.jsx, c.real.jsx);
  assert.equal(c.factory.jsxs, c.real.jsxs);
  assert.deepEqual(c.changes, [0, 0]);
});

test("Big Picture's settings get a RetroAchievements page; everything else is drawn as Steam asked", () => {
  const c = pagesClient(), Steam = () => null;
  const pages = ["/settings/system", "/settings/library", "/settings/storage"].map((route) => ({ route }));
  c.steamUI.surface = () => ({ bpm: true, doc: {}, history: null });
  const settings = c.factory.jsx(Steam, { pages }, "k");
  assert.equal(settings.type, c.SettingsRouter);
  assert.equal(settings.key, "k");
  assert.equal(settings.props.type, Steam);
  assert.deepEqual([...settings.props.props.pages].map((p) => p.route), ["/settings/system", "/settings/library", "/settings/retroachievements", "/settings/storage"]);
  assert.equal(pages.length, 3);
  for (const props of [{ pages: [{ route: "/other" }] }, { pages: [...pages, { route: "/settings/retroachievements" }] }, { pages: 4 }, { apps: [12] }, { rgApps: [12] }, {}, null]) assert.equal(c.factory.jsx(Steam, props).type, Steam);
  c.steamUI.surface = () => ({ bpm: false, doc: {} });
  assert.equal(c.factory.jsx(Steam, { pages }).type, Steam);
});

test("uninstalling and moving from Storage leave Steam's games to Steam", () => {
  const c = pagesClient(), Steam = () => null;
  const uninstall = (rgApps) => c.factory.jsx(Steam, { rgApps, bConfirmPassword: false, remoteClientID: "0" });
  assert.equal(uninstall([440]).type, Steam);
  assert.deepEqual([...uninstall([440]).props.rgApps], [440]);
  const ours = uninstall([12, 13]);
  assert.equal(ours.type, c.RemoveDialog);
  assert.equal(ours.props.then, undefined);
  const both = uninstall([440, 12]);
  assert.deepEqual([...both.props.appids], [12]);
  both.props.then();
  assert.equal(c.shown[0].type, Steam);  // and then Steam asks about its own
  assert.deepEqual([...c.shown[0].props.rgApps], [440]);

  const move = (apps) => c.factory.jsx(Steam, { apps, toFolder: 1 });
  assert.deepEqual([...move([440, 12]).props.apps], [440]);
  assert.equal(move([12]).type, c.controls.Confirm);
  assert.equal(move([440]).props.apps.length, 1);
});

test("Remove asks first: the shortcut only, or exactly the files it shows", async () => {
  const c = pagesClient(), removed = [];
  c.w.SteamClient.Apps.RemoveShortcut = (id) => { removed.push(id); c.apps.delete(id); };
  const files = [{ path: "/roms/a.bin", size: 2048, isFolder: false }, { path: "/roms/a.cue", size: 0, isFolder: false }];
  c.answers.gameFiles = ({ appid }) => appid === 12 ? { files, trash: "Trash" } : { files: [{ path: "/roms/b", size: 5, isFolder: true }], trash: "Trash", kept: "This game is a folder." };
  const props = { appids: [12, 13] };
  assert.equal(c.draw(c.RemoveDialog, props).props.bMiddleDisabled, true);  // not before the files are known
  await pause();
  let dialog = c.draw(c.RemoveDialog, props);
  const text = elementText(dialog);
  for (const part of ["/roms/a.bin", "/roms/a.cue", "2 KB", "This game is a folder."]) assert.ok(text.includes(part), part);
  assert.ok(!text.includes("/roms/b"));
  assert.equal(c.sent.some((s) => s.method === "deleteGameFiles"), false);

  c.answers.deleteGameFiles = { noTrash: false };
  dialog.props.onMiddleButton();
  await pause();
  const deletes = c.sent.filter((s) => s.method === "deleteGameFiles");
  assert.equal(deletes.length, 1);
  assert.deepEqual([deletes[0].params.appid, deletes[0].params.paths, deletes[0].params.forever], [12, ["/roms/a.bin", "/roms/a.cue"], false]);
  assert.deepEqual(removed, [12]);  // the one whose files stay isn't touched

  c.reset();
  c.draw(c.RemoveDialog, { appids: [13] });
  await pause();
  dialog = c.draw(c.RemoveDialog, { appids: [13] });
  assert.equal(dialog.props.bMiddleDisabled, true);
  dialog.props.onOK();
  await pause();
  assert.deepEqual(removed, [12, 13]);
  assert.equal(c.sent.filter((s) => s.method === "deleteGameFiles").length, 1);
});

test("files that can't go to the Trash are only deleted for good after a second yes", async () => {
  const c = pagesClient(), removed = [];
  c.w.SteamClient.Apps.RemoveShortcut = (id) => { removed.push(id); c.apps.delete(id); };
  c.answers.gameFiles = { files: [{ path: "/sd/a.iso", size: 5, isFolder: false }], trash: "Trash" };
  c.answers.deleteGameFiles = ({ forever }) => forever ? { noTrash: false } : { error: "a.iso couldn't go to the Trash.", noTrash: true };
  const start = async () => {
    c.reset();
    c.draw(c.RemoveDialog, { appids: [12] });
    await pause();
    c.draw(c.RemoveDialog, { appids: [12] }).props.onMiddleButton();
    await pause();
    return c.shown.at(-1).props;
  };
  (await start()).onCancel();
  await pause();
  assert.deepEqual(c.sent.filter((s) => s.method === "deleteGameFiles").map((s) => s.params.forever), [false]);
  assert.deepEqual(removed, []);  // it stays in Steam too, and a message says why
  assert.match(c.shown.at(-1).props.strDescription, /couldn't go to the Trash/);

  (await start()).onOK();
  await pause();
  assert.deepEqual(c.sent.filter((s) => s.method === "deleteGameFiles").map((s) => s.params.forever), [false, false, true]);
  assert.deepEqual(removed, [12]);
});

test("deleting for good never takes a file that wasn't shown, and every file is shown", async () => {
  const c = pagesClient(), removed = [], all = Array.from({ length: 12 }, (_, i) => ({ path: `/sd/track ${i}.bin`, size: 1, isFolder: false }));
  c.w.SteamClient.Apps.RemoveShortcut = (id) => { removed.push(id); c.apps.delete(id); };
  let files = all;
  c.answers.gameFiles = () => ({ files, trash: "Trash" });
  c.answers.deleteGameFiles = ({ forever }) => forever ? { noTrash: false } : { error: "track 1.bin couldn't go to the Trash.", noTrash: true };
  const start = async () => {
    files = all;
    c.reset();
    c.draw(c.RemoveDialog, { appids: [12] });
    await pause();
    const dialog = c.draw(c.RemoveDialog, { appids: [12] }), shown = JSON.stringify(dialog);
    for (const f of all) assert.ok(shown.includes(f.path), f.path);
    dialog.props.onMiddleButton();
    await pause();
    return c.shown.at(-1).props;
  };
  const forGood = () => c.sent.filter((s) => s.method === "deleteGameFiles" && s.params.forever);
  const other = await start();
  files = [{ path: "/sd/unrelated.iso", size: 1, isFolder: false }];
  other.onOK();
  await pause();
  assert.equal(forGood().length, 0);
  assert.deepEqual(removed, []);

  const rest = await start();
  files = all.slice(1);  // the first one did reach the Trash
  rest.onOK();
  await pause();
  assert.deepEqual(forGood()[0].params.paths, files.map((f) => f.path));
  assert.deepEqual(removed, [12]);
});

test("a game added in Big Picture and removed again can be added again", async () => {
  const c = pagesClient();
  c.answers.scanGames = { items: [], folders: [] };
  c.couch.added.push({ appid: 12, name: "Game 12", exe: "/emu", launchOptions: "" }, { appid: 50, name: "New", exe: "/emu", launchOptions: "" });
  await c.scanForCouch();
  c.apps.delete(12);
  await c.scanForCouch();
  const scans = c.sent.filter((s) => s.method === "scanGames").map((s) => s.params.shortcuts.map((x) => x.appid).sort((a, b) => a - b));
  assert.deepEqual(scans, [[12, 13, 50], [13, 50]]);  // 50: Steam hasn't listed it yet
});

test("a change while Storage is being read is read again, not lost", async () => {
  const c = pagesClient();
  let size = 500;
  c.answers.gameStorage = () => [{ appid: 12, folder: 0, size }];
  await c.InstallFolder.GetInstallFolders();
  c.storageChanged();                      // while the first answer is on its way
  size = 0;
  await pause();
  await c.InstallFolder.GetInstallFolders();
  await pause();
  assert.equal(c.sent.filter((s) => s.method === "gameStorage").length, 2);
});

test("in Game Mode, where the Trash can't be emptied, deleting asks which of the two it should be", async () => {
  const c = pagesClient(), removed = [];
  c.w.__sra_modules.push({ config: function G(t) { return console.assert(!t, `SteamUIConfig expected but does not exist`), { IN_GAMESCOPE: true }; } });
  c.React.useMemo = (make) => make();
  c.w.SteamClient.Apps.RemoveShortcut = (id) => { removed.push(id); c.apps.delete(id); };
  c.answers.gameFiles = { files: [{ path: "/sd/a.iso", size: 5, isFolder: false }], trash: "Trash" };
  c.answers.deleteGameFiles = { noTrash: false };
  const deletes = () => c.sent.filter((s) => s.method === "deleteGameFiles").map((s) => s.params.forever);
  const choose = async (button, appid) => {
    c.reset();
    c.draw(c.RemoveDialog, { appids: [appid] });
    await pause();
    c.draw(c.RemoveDialog, { appids: [appid] }).props.onMiddleButton();
    c.shown.at(-1).props[button]();
    await pause();
  };
  await choose("onCancel", 12);
  assert.deepEqual([deletes(), removed], [[], []]);
  await choose("onOK", 12);
  assert.deepEqual([deletes(), removed], [[false], [12]]);
  await choose("onMiddleButton", 13);
  assert.deepEqual([deletes(), removed], [[false, true], [12, 13]]);
});

test("an open settings page is left when the app restarts: it belongs to the old script", () => {
  for (const [pathname, left] of [["/settings/retroachievements", ["/library/home"]], ["/library/app/12", []]]) {
    const c = pagesClient(), went = [];
    c.w.SteamUIStore.Navigate = (path) => went.push(path);
    c.steamUI.surface = () => ({ bpm: true, doc: null, history: { location: { pathname } } });
    c.steamUI.doc = () => null;
    c.w.__sra.dispose();
    assert.deepEqual(went, left);
  }
});

test("without one of Steam's controls there are no pages, and nothing of Steam's is touched", () => {
  const c = pagesClient("Dropdown");
  assert.equal(c.steamControls(), null);
  assert.equal(c.factory.jsx, c.real.jsx);
  assert.equal(c.InstallFolder.GetInstallFolders.sraOriginal, undefined);
});

// Steam's feed for one app: a MobX object whose days are a computed.
const friendsClient = (dayTimes, more = false) => {
  const c = pagesClient(), me = { GetAccountID: () => 1 };
  const makeFeed = () => {
    const days = dayTimes.map((t) => ({ events: [{ rtEventTime: t, theirs: true }], GetLatestEventTime: () => t, BHasEvents: () => true }));
    const computed = { derivation: () => days, trackAndCompute() { this.value = this.derivation(); } }, admin = Symbol("mobx administration");
    return { [admin]: { values_: new Map([["appActivityByDay", computed]]) }, computed, days, m_bNoMoreHistoryAvailable: !more };
  };
  const feeds = { 0: makeFeed(), 440: makeFeed() };
  const store = { GetAppActivity: (appid) => feeds[appid] };
  return { c, me, feeds, store, makeFeed };
};
test("what the user unlocks is added to the Friends tab's days, and never to Steam's own feed", async () => {
  const now = Math.floor(Date.now() / 1000), noon = (ago) => { const d = new Date(now * 1000 - ago * 86400000); d.setHours(12, 0, 0, 0); return d.getTime() / 1000; };
  const { c, me, feeds, store, makeFeed } = friendsClient([noon(1), noon(5)], true);
  c.w.friendStore = { currentUserSteamID: me };
  c.w.appActivityStore = store;
  c.steamUI.observable = () => ({ box: (v) => ({ get: () => v, set: (n) => { v = n; } }) });
  c.hookFriends();
  const redraw = () => { for (const run of [...c.timers]) { c.timers.delete(run); run(); } };
  const row = (id, at) => ({ id, title: `T${id}`, description: "D", points: 5, badgeURL: `/${id}.png`, unlocked: !!at, unlockedAt: at || undefined, rarity: 4 });
  const game = { state: "matched", achievements: [row(1, noon(1) + 60), row(2, noon(1) + 120), row(3, noon(3)), row(4, noon(30)), row(5, 0)] };
  c.noteUnlocks(12, game);
  redraw();
  const read = (feed = store.GetAppActivity(0)) => feed.computed.derivation();
  assert.equal(read().map((d) => d.events.map((e) => e.theirs ? "Steam" : e.achievements.map((a) => a.strID).join("+")).join()).join(" | "), "2+1,Steam | 3 | Steam",
    "a day of both, a day of ours, and nothing from before what Steam has loaded");
  assert.equal(feeds[0].days[0].events.length, 1, "Steam saves its own days: they stay as they are");
  assert.equal(store.GetAppActivity(440).computed.derivation(), feeds[440].days, "a game's own feed isn't touched");
  feeds[0].m_bNoMoreHistoryAvailable = true;
  assert.equal(read().at(-1).events[0].achievements[0].strID, "4");

  // Steam makes a new feed when a lot has happened.
  feeds[0] = makeFeed();
  assert.equal(read().length, 3);

  // A sync knows less than the game's page: no pictures of a local game, no subsets.
  c.noteUnlocks(12, { state: "matched", provider: "rpcs3", achievements: [{ ...row(1, noon(1) + 60), badgeURL: "" }] }, true);
  assert.equal(c.unlocks.get(12).size, 4);
  assert.equal(c.unlocks.get(12).get("1").strImage, "/1.png");

  // Hidden or removed in Steam: gone at once, without a sync.
  let hidden = true;
  c.w.collectionStore.BIsHidden = (id) => hidden && id === 12;
  assert.ok(read().every((d) => d.events.every((e) => e.theirs)));
  hidden = false;
  const app = c.apps.get(12);
  c.apps.delete(12);
  assert.ok(read().every((d) => d.events.every((e) => e.theirs)));
  c.apps.set(12, app);
  assert.equal(read().length, 3);

  c.noteUnlocks(12, { state: "matched", achievements: [row(6, noon(400))] }, true);
  assert.equal(c.unlocks.get(12).size, 4, "older than a year");

  c.setActivity("friends", false);
  redraw();
  assert.ok(read().every((d) => d.events.every((e) => e.theirs)));
  c.setActivity("friends", true);
  redraw();
  const last = feeds[0].computed;
  assert.equal(last.derivation().length, 3);
  c.w.__sra.dispose();
  assert.equal(last.derivation(), feeds[0].days);
  assert.equal(store.GetAppActivity.sraOriginal, undefined);
});
test("the Friends tab gets ours when it's already open, and a feed Steam changed doesn't get in the way of closing", () => {
  const { c, me, feeds, store } = friendsClient([1]);
  c.w.friendStore = { currentUserSteamID: me };
  c.w.appActivityStore = Object.assign(store, { m_mapAppActivity: new Map([[0, feeds[0]]]) });
  c.steamUI.observable = () => ({ box: (v) => ({ get: () => v, set: (n) => { v = n; } }) });
  c.hookFriends();
  assert.ok(feeds[0].computed.derivation.sraOriginal);
  feeds[0] = {};
  store.GetAppActivity(0);
  c.w.__sra_send = () => {};
  const waiting = assert.rejects(c.call("settings"), /Disconnected/);
  c.w.__sra.dispose();
  assert.equal(store.GetAppActivity.sraOriginal, undefined);
  return waiting;
});
test("signing out takes the account's unlocks out of the Friends tab, and a game's pictures are asked for again", async () => {
  const c = pagesClient(), row = { id: 1, title: "T", description: "", points: 5, badgeURL: "/1.png", unlocked: true, unlockedAt: Math.floor(Date.now() / 1000) - 60 };
  c.noteUnlocks(12, { state: "matched", achievements: [row] });
  c.noteUnlocks(13, { state: "matched", provider: "rpcs3", achievements: [{ ...row, id: undefined, localID: "rpcs3:1" }] });
  c.progress.set(13, { local: true });
  c.signedInChanged();
  assert.deepEqual([...c.unlocks.keys()], [13]);
  const Row = { type: () => null }, event = () => ({ sra: 12, appid: 0, achievements: [] });
  c.reset();
  c.draw(c.FriendRow, { type: Row, props: { event: event() } });
  await pause();
  c.reset();
  c.draw(c.FriendRow, { type: Row, props: { event: event() } });
  await pause();
  assert.equal(c.sent.filter((m) => m.method === "getPanel").length, 2, "the first answer had nothing");
});
test("Steam's own row draws the event, with the game put back in", () => {
  const { c } = friendsClient([]), opened = [];
  c.w.SteamUIStore.Navigate = (path) => opened.push(path);
  c.steamAchievements.set(12, {});
  c.React.cloneElement = (e, props) => ({ ...e, props: { ...e.props, ...props } });
  const Tiles = { type: ({ event }) => ({ type: "grid", props: { children: [{ type: "tile", props: { appid: event.appid } }, { type: "more", props: { nRemaining: 3, onActivate: () => opened.push("web") } }] } }) };
  const Row = { type: ({ event }) => ({ type: "row", props: { children: [{ type: "head", props: { event, children: [" earned achievements in ", { type: "name", props: { appid: event.appid } }] } },
    { type: Tiles, props: { event, maxshown: 7 } }] } }) };
  const event = { sra: 12, appid: 0, achievements: [] }, made = c.factory.jsx(Row, { event, rollup: true }, "k");
  assert.equal(made.type, c.FriendRow);
  assert.equal(c.factory.jsx("menu", { event, rollup: true, bInAppDetails: false }).type, "menu", "its context menu stays Steam's");
  assert.equal(c.factory.jsx(Row, { event: { appid: 440 }, rollup: true }).type, Row, "and so do everyone else's rows");
  const row = c.draw(made.type, made.props), [head, tiles] = row.props.children;
  assert.equal(elementText(head).trim().replace(/ +/g, " "), "earned achievements in Game 12");
  const grid = tiles.type(tiles.props);
  assert.equal(grid.props.children[0].props.appid, 12);
  grid.props.children[1].props.onActivate();
  assert.deepEqual(opened, ["/library/app/12/achievements/my/individual"]);
});
