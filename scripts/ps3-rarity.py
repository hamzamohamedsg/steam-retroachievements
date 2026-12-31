#!/usr/bin/env python3
"""Makes Sources/RACore/RPCS3RarityData.swift: about how many percent of players have each PS3 trophy.

    python3 -I scripts/ps3-rarity.py <folder with achievements.csv, games.csv and history.csv>

The files are the PlayStation part of "Gaming Profiles 2025" (CC0):
https://www.kaggle.com/datasets/artyomkruglov/gaming-profiles-2025-steam-playstation-xbox
Its 5,000 players are keener than most. So someone with many trophies counts for less, and the shares are then corrected with
the line that fits Sony's own numbers best: 484 trophies of 11 PS4 and PS5 games. No PS3 game's own numbers were at hand.
On a game left out of the fit, half the trophies are within 6 points of Sony's number and one in ten is over 17 off (over 22
with only 20 players).
"""
import base64, collections, csv, math, os, re, struct, sys, unicodedata

INTERCEPT, SLOPE = -1.235, 0.965
MIN_PLAYERS = 12  # who'd all count the same, usually about 20 real ones: with fewer, chance decides too much
UNKNOWN = 255


def fingerprint(name):
    """The same as RPCS3Rarity.fingerprint: FNV-1a of the letters and digits."""
    h = 0x811C9DC5
    for c in unicodedata.normalize("NFC", name):
        if c.isascii() and c.isalnum() or 0xC0 <= ord(c) < 0x2000 or 0x3040 <= ord(c):
            for b in (c.lower() if c.isascii() else c).encode():
                h = (h ^ b) * 0x01000193 & 0xFFFFFFFF
    return h


folder = sys.argv[1]
table = lambda name: csv.DictReader(open(os.path.join(folder, name), encoding="utf8"))
ps3 = {r["gameid"]: r["title"] for r in table("games.csv") if r["platform"] == "PS3"}
sets, titles = collections.defaultdict(list), {}
for r in table("achievements.csv"):
    if r["gameid"] in ps3:
        sets[r["gameid"]].append(r["achievementid"])
        titles[r["achievementid"]] = fingerprint(r["title"])

# A game sold in several regions has the same trophies more than once: count its players together.
merged = {game: tuple(sorted(titles[t] for t in trophies)) for game, trophies in sets.items()}
earned = collections.defaultdict(list)
with open(os.path.join(folder, "history.csv"), encoding="utf8") as file:
    next(file)
    for line in file:
        player, trophy, _ = line.split(",", 2)
        earned[player].append(trophy)
players, owners, squares, holders = (collections.Counter() for _ in range(4))
for trophies in earned.values():
    weight = 1 / max(len(set(trophies)), 1000)
    have = {(merged[g], titles[t]) for t in trophies if (g := t.split("_")[0]) in ps3 and t in titles}
    for key in have:
        holders[key] += weight
    for key in {key for key, _ in have}:
        players[key] += 1
        owners[key] += weight
        squares[key] += weight ** 2

enough = lambda key: players[key] > 0 and owners[key] ** 2 / squares[key] >= MIN_PLAYERS
# Two trophies with one name can't be told apart.
unique_names = lambda key: [t for t, times in collections.Counter(key).items() if times == 1 and t != fingerprint("")]
names = collections.defaultdict(set)
for game, key in merged.items():
    names[key].add(re.sub(r"\(JP\)|\W", "", ps3[game]).lower())
out, games, count, listed = b"", 0, 0, set()
for key, n in sorted(players.items(), key=lambda x: (-x[1], x[0])):
    if not enough(key):
        continue
    unique = unique_names(key)
    listed |= names[key]
    average = owners[key] / n
    out += struct.pack("<H", len(unique))
    for t in unique:
        share = (holders[key, t] + average / 2) / (owners[key] + average)
        percent = 100 / (1 + math.exp(-INTERCEPT - SLOPE * math.log(share / (1 - share))))
        out += struct.pack("<IB", t, round(percent))
    games += 1
    count += len(unique)
# The others are in it without percentages, or this year's sports game would find last year's, which has the same trophies.
# Not another edition of a listed game: that one's numbers are right for it.
others = sorted(key for key in set(merged.values()) if not enough(key) and not names[key] & listed)
for key in others:
    out += struct.pack("<H", len(unique_names(key))) + b"".join(struct.pack("<IB", t, UNKNOWN) for t in unique_names(key))

text = base64.encodebytes(out).decode().rstrip()
path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../Sources/RACore/RPCS3RarityData.swift")
with open(path, "w", encoding="utf8") as file:
    file.write(f'// Made by scripts/ps3-rarity.py: {count} trophies of {games} PS3 games, and the names of {len(others)} more. Don\'t edit.\nextension RPCS3Rarity {{\n    static let data = """\n')
    file.write("\n".join("        " + line for line in text.split("\n")) + '\n        """\n}\n')
print(f"{games} games, {count} trophies, {len(others)} games without percentages, {len(out)} bytes")
