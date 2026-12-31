// Run with node --test Tests/SteamUI/inject.test.mjs. No Steam instance or account is used.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { runInNewContext } from "node:vm";

const source = readFileSync(new URL("../../steam/inject.js", import.meta.url), "utf8");
// Expose private functions inside this isolated copy, without adding a test API to the client.
const script = source.replace(/\}\)\(\);\s*$/, "window.test = { applyPlaytime, playtimes, progress, syncPlaytimes, signedInChanged, steamUI, call, library, artwork, autoArt, firmwareIcons, sameLibRow, overlay, dressIcons, hasTrophies, describe, trophyCSS };\n})();");

function client(storage = new Map()) {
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
    { title: "Hidden trophy", description: "Earn this trophy to reveal its details.", grade: "Bronze", unlocked: false, badgeURL: "" },
    ...Array.from({ length: 6 }, () => ({ title: "Trophy Hunter", description: "", grade: "Gold", unlocked: false, badgeURL: "" }))] });
  const off = client(), as = await off.dressIcons(panel());
  assert.equal(as.summary.text, "1/8 trophies (12%)");
  assert.equal(as.achievements[1].title, "Hidden trophy");
  assert.ok(off.hasTrophies(as) && off.trophyCSS().includes("#platinum"));

  const on = client(new Map([["sra-ps3-steam-style", "1"]])), p = await on.dressIcons(panel());
  assert.equal(p.summary.text, "1/8 achievements (13%)");  // as Steam rounds it on its own page
  assert.equal(p.notice, "1 of this game's 2 achievement sets can't be read, so its achievements aren't shown.");
  assert.equal(p.achievements[0].rarityText, "About 4% of players have this achievement (estimate)");
  assert.equal(p.achievements[0].description, "Obtained all trophies.");  // the game's own words stay
  assert.equal(p.achievements[1].title, "Hidden achievement");
  assert.equal(p.achievements[1].description, "Earn this achievement to reveal its details.");
  assert.equal(p.achievements[2].title, "Trophy Hunter");
  assert.equal(on.describe(p.achievements[0]), "Obtained all trophies.");  // and no points
  assert.ok(!on.hasTrophies(p) && on.trophyCSS() === "");
});
