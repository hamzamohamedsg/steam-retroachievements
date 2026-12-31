#!/usr/bin/env python3
"""Works out which of Microsoft's achievement pictures belongs to which Xbox 360 achievement.

  xbox-pictures.py <games.txt> <work folder> <out.json>
  xbox-pictures.py --swift <out.json>... <achievements.toml>...    makes Sources/RACore/XboxPicturesData.swift of them

An achievements.toml is the list some recomp projects publish, with the numbers in it. It's used for games no out.json has.

Microsoft's image server still has the pictures, but only by number. VGTimes shows each achievement's name beside its picture,
so the two copies of a picture are compared, and a number is kept only when one is clearly the closest.
games.txt has a line for each game: <title ID>|<title>[|<VGTimes address part>]. Needs ffmpeg. Answers are kept in the work folder.
"""
import base64, concurrent.futures as cf, html, http.client, json, os, re, struct, subprocess, sys, textwrap, threading, time, unicodedata

local = threading.local()
AGENT = {"User-Agent": "Mozilla/5.0 (compatible; achievement-picture-matcher)"}


def get(host, path, https):
    """(status, body); tries twice, so a dropped connection isn't taken for a missing picture."""
    pool = local.__dict__.setdefault("pool", {})
    for attempt in range(3):
        c = pool.get(host)
        try:
            if c is None:
                c = pool[host] = (http.client.HTTPSConnection if https else http.client.HTTPConnection)(host, timeout=15)
            c.request("GET", path, headers=AGENT)
            r = c.getresponse()
            body = r.read()
            if r.status in (429, 503) and attempt < 2:
                time.sleep(5)
                continue
            return r.status, body
        except (OSError, http.client.HTTPException):
            pool.pop(host, None)
            if attempt == 2:
                raise


def cached(path, make):
    if os.path.exists(path):
        with open(path, "rb") as f:
            return f.read()
    data = make()
    with open(path + ".part", "wb") as f:
        f.write(data)
    os.replace(path + ".part", path)
    return data


def slug(title):
    return re.sub(r"[^a-z0-9]+", "-", title.lower().replace("&", "and").replace("'", "").replace("’", "")).strip("-")


def listed(part, folder):
    """[(name, picture address)] from the game's page, [] when it has none for the Xbox 360."""
    def page():
        status, body = get("vgtimes.com", f"/games/{part}/achievements-and-trophies/xbox-360/", True)
        if status in (301, 302):  # a game with one platform has just the one page
            status, body = get("vgtimes.com", f"/games/{part}/achievements-and-trophies/", True)
        return body if status == 200 else b""
    text = cached(f"{folder}/page.html", page).decode("utf-8", "replace")
    out = []
    for block in text.split('<div class="ach_one')[1:]:
        src = re.search(r'src="https://files\.vgtimes\.com(/achievements/[^"]+)"', block)
        name = re.search(r'<div class="title">\s*(.*?)\s*</div>', block, re.S)
        if src and name and " for Xbox 360" in block:
            out.append((html.unescape(re.sub(r"<[^>]+>", "", name[1])).strip(), src[1]))
    return out


def pictures(title_id, needed, folder):
    """{number: file} of Microsoft's pictures. They sit in runs, so every tenth number is tried and each find is followed both ways."""
    done = f"{folder}/numbers.json"
    if os.path.exists(done):
        return json.load(open(done))
    found, tried = [], set()

    def have(n):
        if n < 1 or n in tried:
            return n in found
        tried.add(n)
        status, body = get("image.xboxlive.com", f"/global/t.{title_id.lower()}/ach/0/{n:x}", False)
        if status == 200 and body[:4] in (b"\x89PNG", b"\xff\xd8\xff\xe0"):
            with open(f"{folder}/ms-{n}", "wb") as f:
                f.write(body)
            found.append(n)
        return n in found

    for start in range(1, 700, 10):
        if have(start):
            for step in (-1, 1):
                n = start + step
                while have(n):
                    n += step
        if len(found) >= needed + 40 or (found and start > max(found) + 120):
            break
    with open(done, "w") as f:
        json.dump(sorted(found), f)
    return sorted(found)


def pixels(path):
    out = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", path, "-vf", "scale=24:24:flags=area", "-frames:v", "1",
                          "-pix_fmt", "rgba", "-f", "rawvideo", "-"], capture_output=True).stdout
    return out if len(out) == 24 * 24 * 4 else None


def distance(ms, other):
    """Average difference per colour (0-255) where Microsoft's picture isn't see-through."""
    total = count = 0
    for i in range(0, len(ms), 4):
        if ms[i + 3] > 200:
            total += abs(ms[i] - other[i]) + abs(ms[i + 1] - other[i + 1]) + abs(ms[i + 2] - other[i + 2])
            count += 3
    return total / count if count else 255


def game(line, work):
    parts = line.split("|")
    title_id, title = parts[0].upper(), parts[1]
    folder = f"{work}/{title_id}"
    os.makedirs(folder, exist_ok=True)
    names = listed(parts[2] if len(parts) > 2 else slug(title), folder)
    if not names:
        return title_id, title, 0, 0, {}
    numbers = pictures(title_id, len(names), folder)
    if not numbers:
        return title_id, title, len(names), 0, {}
    ms = {n: p for n in numbers if (p := pixels(f"{folder}/ms-{n}"))}
    mine = {}
    for i, (name, src) in enumerate(names):
        path = f"{folder}/vg-{i}.jpg"
        cached(path, lambda: (lambda r: r[1] if r[0] == 200 else b"")(get("files.vgtimes.com", src, True)))
        # Two achievements with one name can't be told apart by it.
        if sum(x[0] == name for x in names) == 1 and (p := pixels(path)):
            mine[name] = p
    sure = {}
    # First only the unmistakable. Then the rest among the numbers left over: pictures that differ in one letter, for example.
    for factor, extra in ((1.5, 2), (1.15, 0.3)):
        left = [n for n in ms if n not in sure.values()]
        for name in [x for x in mine if x not in sure]:
            near = sorted((distance(ms[n], mine[name]), n) for n in left)
            if not near:
                break
            best, n = near[0]
            # The next one may be the same picture under another number, which is as good.
            rival = next((d for d, m in near[1:] if distance(ms[n], ms[m]) > 0.5), 255)
            if best < 16 and rival > best * factor + extra:
                sure[name] = n
        # A number two names claim belongs to neither, unless the first pass was already certain of it.
        claims = list(sure.values())
        sure = {k: n for k, n in sure.items() if claims.count(n) == 1}
    return title_id, title, len(names), len(numbers), sure


def fingerprint(name):
    """The same as RPCS3Rarity.fingerprint: FNV-1a of the letters and digits."""
    h = 0x811C9DC5
    for c in unicodedata.normalize("NFC", name):
        if c.isascii() and c.isalnum() or 0xC0 <= ord(c) < 0x2000 or 0x3040 <= ord(c):
            for b in (c.lower() if c.isascii() else c).encode():
                h = (h ^ b) * 0x01000193 & 0xFFFFFFFF
    return h


def published(path):
    """(title ID, game) of a project's achievements.toml, or None without a title ID."""
    text = open(path, encoding="utf-8").read()
    title_id = re.search(r"^# Title ID:\s*([0-9A-Fa-f]{8})\s*$", text, re.M)
    names = {}
    for block in text.split("[[achievements]]")[1:]:
        name, number = re.search(r'^label\s*=\s*(".*")\s*$', block, re.M), re.search(r"^image_id\s*=\s*(\d+)\s*$", block, re.M)
        if name and number:
            names.setdefault(json.loads(name[1]), set()).add(int(number[1]))
    pictures = {name: min(ns) for name, ns in names.items() if len(ns) == 1}
    return title_id and (title_id[1].upper(), {"title": "", "pictures": pictures})


def swift(sources):
    games = {}
    for source in sorted(sources, key=lambda x: x.endswith(".toml")):
        found = [published(source)] if source.endswith(".toml") else json.load(open(source, encoding="utf-8")).items()
        for title_id, game in filter(None, found):
            games.setdefault(title_id, game)
    data = b""
    for title_id, game in sorted(games.items()):
        numbers = {}
        for name, n in game["pictures"].items():
            numbers.setdefault(fingerprint(name), set()).add(n)
        numbers = {f: min(ns) for f, ns in numbers.items() if len(ns) == 1}
        data += struct.pack("<IIH", int(title_id, 16), fingerprint(game["title"]), len(numbers))
        data += b"".join(struct.pack("<IH", f, n) for f, n in sorted(numbers.items()))
    lines = textwrap.indent("\n".join(textwrap.wrap(base64.b64encode(data).decode(), 120)), " " * 8)
    target = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../Sources/RACore/XboxPicturesData.swift")
    with open(target, "w", encoding="utf-8") as f:
        f.write(f"// Made by scripts/xbox-pictures.py: the picture numbers of {sum(len(g['pictures']) for g in games.values())} achievements "
                f"of {len(games)} Xbox 360 games. Don't edit.\n"
                f"extension XboxPictures {{\n    static let data = \"\"\"\n{lines}\n        \"\"\"\n}}\n")


def main():
    if sys.argv[1] == "--swift":
        return swift(sys.argv[2:])
    games, work, out = sys.argv[1:]
    lines = [x.strip() for x in open(games, encoding="utf-8") if x.strip() and not x.startswith("#")]
    result = {}
    with cf.ThreadPoolExecutor(6) as pool:
        for job in cf.as_completed([pool.submit(game, x, work) for x in lines]):
            try:
                title_id, title, names, numbers, sure = job.result()
            except Exception as e:
                print("failed", repr(e), flush=True)
                continue
            print(f"{title_id} {title}: {names} names, {numbers} pictures, {len(sure)} matched", flush=True)
            if len(sure) >= 3:
                result[title_id] = {"title": title, "pictures": sure}
    with open(out, "w", encoding="utf-8") as f:
        json.dump(result, f, ensure_ascii=False, indent=1, sort_keys=True)


main()
