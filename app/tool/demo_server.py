"""A stand-in Grooly server for testing the app without a real library.

    python tool/demo_server.py [--port 1980] [--slow KB_PER_SECOND]

Sign in with user "demo", password "demo". Needs only Python 3.10 or later.
It answers like ../server and makes its songs by itself: quiet notes, no
recorded music. Never expose it to the internet.

While it runs, these addresses change how it behaves:
    /demo/slow?kb=200    limits file speed (0 removes the limit)
    /demo/cut?after=2000 drops each file connection after that many KB (0 stops)
    /demo/lyrics?hang=1  makes lyrics slow (0 stops)
    /demo/online?on=0    stops looking for lyrics online
    /demo/owner?on=0     makes the account an ordinary one
    /demo/mixes?on=1     lists the server makes: 1 groups of the library, 2 mixes from plays too
    /demo/scans          how many scans have run
    /demo/log            what the app asked for, and the plays it reported
"""
import argparse, json, math, re, secrets, struct, threading, time, zlib
from array import array
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlparse

HERE = Path(__file__).parent
RATE = 22050
OPTS = {"slow": 0, "cut": 0, "hang": 0, "online": 1, "owner": 1, "mixes": 0}
LOG, PLAYS, LIKED, TOKENS = [], [], set(), set()
PUNJABI = ["ਅੱਜ ਮੌਸਮ ਬਹੁਤ ਸੋਹਣਾ ਹੈ", "ਮੇਰਾ ਭਰਾ ਕੱਲ੍ਹ ਪਿੰਡ ਜਾਵੇਗਾ", "ਮੈਂ ਘਰ ਬੈਠ ਕੇ ਚਾਹ ਪੀਵਾਂਗਾ", "ਤੂੰ ਕਦੋਂ ਆਵੇਂਗੀ, ਦੱਸ ਮੈਨੂੰ",
           "ਰੇਡੀਓ ਤੇ ਪੁਰਾਣਾ ਗੀਤ ਵੱਜਦਾ ਹੈ", "Daily ਦਾ routine ਆ", "ਸਾਡੇ ਖੇਤਾਂ ਵਿੱਚ ਹਵਾ ਚੱਲਦੀ ਹੈ", "ਰਾਤ ਨੂੰ ਤਾਰੇ ਗਿਣਦੇ ਹਾਂ", "ਸਵੇਰੇ ਫਿਰ ਕੰਮ ਤੇ ਜਾਣਾ ਹੈ"]
URDU = ["دریا کے پار ایک گھر ہے", "ہوا میرا نام لیتی ہے", "رات بھر چراغ جلتا ہے"]
# Typed by a person: one more line than the original, at slightly other times.
URDU_LETTERS = [(200, "(Intro)"), (1300, "Darya ke paar ek ghar hai"), (8800, "Hawa mera naam leti hai"), (17200, "Raat bhar charaagh jalta hai")]
SCAN = {"running": False, "done": 0, "all": 0, "count": 0}


def scan():
    """The first scan finds a new album. Later ones find nothing new."""
    new = SCAN["count"] == 1
    time.sleep(1.5)
    for i in range(5 if new else 0):
        SCAN.update(done=i, all=4)
        time.sleep(1)
    if new:
        old = next(iter(ALB.values()))
        ALB["900"] = old | {"id": "900", "name": "Fresh Paint", "songs": 2, "_added": 99}
        for n, s in enumerate(of_album(old["id"])[:2]):
            SONGS[f"90{n + 1}"] = s | {"id": f"90{n + 1}", "title": f"Fresh Paint {n + 1}", "album": "Fresh Paint", "albumId": "900",
                                       "path": f"/music/{old['artist']}/Fresh Paint/{n + 1:02d} Fresh Paint {n + 1}.wav"}
    SCAN.update(running=False, done=0, all=0)


# (title, artist, year, cover, disc count, song titles). All invented.
ALBUMS = [
    ("Low Tide", "Mara Voss", 2024, "sea", 1, ["Harbour Lights", "Salt", "Low Tide", "The Long Pier", "Gulls", "Undertow"]),
    ("Night Drive", "Neon Harbour", 2023, "drive", 1, ["Exit 14", "Night Drive", "Tail Lights", "Overpass", "Four in the Morning"]),
    ("Ember Season", "The Quiet Kilns", 2022, "ember", 1, ["Ember Season", "Clay", "Slow Fire", "Ash Wednesday Blues"]),
    ("Dune Letters", "Sol Adeyemi", 2021, "dune", 1, ["First Letter", "Caravan Clock", "Glass Sand", "Oasis FM"]),
    ("Understory", "Fern & Hollow", 2025, "forest", 1, ["Moss", "Understory", "Canopy", "Owl Hours", "Rootwork"]),
    ("Meadow Static", "Fern & Hollow", 2020, "meadow", 1, ["Meadow Static", "Clover", "Bees in the Radio"]),
    ("Half Moon Hotel", "Mara Voss", 2019, "moon", 1, ["Check-in", "Half Moon Hotel", "Room 9", "Checkout"]),
    ("Northface", "Ilse Brandt", 2018, "mount", 2, ["Basecamp", "Ridge", "Thin Air", "Summit", "Descent", "Valley Again"]),
    ("Rain Tape", "Neon Harbour", 2024, "rain", 1, ["Drizzle", "Rain Tape", "Umbrella Shop", "Gutter Song"]),
    ("Red Room Sessions", "Sol Adeyemi", 2017, "red", 1, ["Take One", "Take Two", "Red Room"]),
    ("Silk & Wire", "Ilse Brandt", 2023, "silk", 1, ["Silk", "Wire", "Loom"]),
    ("Star Atlas for People Who Get Lost on the Way Home from Work", "The Quiet Kilns", 2025, "star", 1,
     ["A Song with a Very Long Title That Will Not Fit on One Line of Any Phone", "Orion", "Pole Star"]),
    ("Deep Blue Nothing", "Mara Voss", 2016, "deep", 1, ["Deep Blue Nothing", "Pressure", "Anglerfish"]),
    ("White Album Test", "Ilse Brandt", 2015, "WHITE", 1, ["Blank Page", "Paper"]),
    ("Grey Scale", "Neon Harbour", 2014, "GREY", 1, ["Charcoal", "Fog"]),
    ("बारिश की धुन", "मीरा और दोस्त", 2022, "NONE", 1, ["पहली बूंद", "बादल", "खिड़की"]),
]

LYRICS = [
    "The harbour lights are coming on", "One by one along the wall", "I count the boats that made it home",
    "And one that never left at all", "", "Low tide, low tide", "Everything the water hides",
    "Comes up shining on the sand", "Low tide, low tide", "Take your time and take my hand", "",
    "The radio is only static", "The kettle sings a note too high", "We never said what we were after",
    "We only watched the boats go by",
]


def build():
    albums, songs, artists = {}, {}, {}
    for n, (title, artist, year, art, discs, names) in enumerate(ALBUMS):
        who = artists.setdefault(artist, {"id": str(11 + len(artists)), "name": artist, "songs": 0, "cover": str(101 + n),
                                          "picture": 0, "_art": {"Mara Voss": "p2", "Sol Adeyemi": "p3"}.get(artist)})
        who["picture"], who["songs"] = int(bool(who["_art"])), who["songs"] + len(names)
        a = albums[str(101 + n)] = {"id": str(101 + n), "name": title, "artist": artist, "artistId": who["id"], "year": year,
                                    "songs": len(names), "_art": art, "_added": n}
        per = math.ceil(len(names) / discs)
        for i, name in enumerate(names):
            id = str(1001 + len(songs))
            songs[id] = {
                "id": id, "title": name, "album": title, "albumId": a["id"], "artist": artist, "artistId": who["id"],
                "ms": 1000 * (14 if name in ("Salt", "Wire") else 95 + (n * 37 + i * 53) % 170), "kbps": 352, "disc": i // per + 1, "no": i % per + 1,
                "path": f"/music/{artist}/{title}/{i + 1:02d} {name}.{'flac' if name == 'Paper' else 'wav'}", "playable": True,
            }
    return albums, songs, {a["id"]: a for a in artists.values()}


ALB, SONGS, ART = build()
_s = list(SONGS)
LISTS = {"1": {"name": "Sunday morning", "pinned": False, "items": []}, "2": {"name": "Late drive home", "pinned": True, "items": []}}
_count = [2]


def number():
    _count[0] += 1
    return str(_count[0])


def fill(p, songs): p["items"] += [{"id": number(), "song": s} for s in songs]


fill(LISTS["1"], [_s[i] for i in (0, 7, 12, 16, 21, 3)])
fill(LISTS["2"], _s[6:11])


def of_album(id): return [s for s in SONGS.values() if s["albumId"] == id]
def show(x, kind): return {k: v for k, v in x.items() if k[0] != "_"} | {"liked": (kind, x["id"]) in LIKED}
def songs(l): return [show(s, "songs") for s in l]
def albums(l): return [show(a, "albums") for a in l]
def artists(l): return [show(a, "artists") for a in l]


def png(shade):
    size = 128
    rows = b"".join(b"\0" + bytes(max(0, min(255, shade(x, y))) for x in range(size) for _ in range(3)) for y in range(size))
    def part(tag, data): return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))
    return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(rows)) + part(b"IEND", b"")


PICTURES = {"WHITE": png(lambda x, y: 250), "GREY": png(lambda x, y: 40 + x + y // 2)}
PICTURES = {"WHITE": png(lambda x, y: 250), "GREY": png(lambda x, y: 40 + x + y // 2)}
_phrases, _lock = {}, threading.Lock()


def sound(s):
    """A WAV file: an eight-second phrase, different for each album, repeated."""
    if s["path"].endswith(".flac"):
        return b"this is not music" * 4000
    key = (s["albumId"], s["disc"], s["no"])
    with _lock:
        if key not in _phrases:
            root = 146.8 * 2 ** (int(s["albumId"]) * 5 % 8 / 12)
            steps = [0, 7, 12, 16, 14, 12, 7, 4]
            steps = steps[s["no"] % 8:] + steps[:s["no"] % 8]
            out = array("h")
            for step in steps:
                f = 2 * math.pi * root * 2 ** (step / 12) / RATE
                for i in range(RATE):
                    env = min(1, i / 400) * math.exp(-2.4 * i / RATE) * min(1, (RATE - i) / 400)
                    out.append(int(7000 * env * (math.sin(f * i) + .35 * math.sin(2 * f * i))))
            _phrases[key] = out.tobytes()
        phrase = _phrases[key]
    size = s["ms"] // 1000 * RATE * 2
    data = (phrase * (size // len(phrase) + 1))[:size]
    return b"RIFF" + struct.pack("<I", 36 + size) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, RATE, RATE * 2, 2, 16) + b"data" + struct.pack("<I", size) + data


def stamp(ms, marks="[]"): return f"{marks[0]}{ms // 60000:02d}:{ms // 1000 % 60:02d}.{ms % 1000 // 10:02d}{marks[1]}"


def words(s):
    """What the files themselves hold for a song, and whether it is timed."""
    if s["title"] == "Clay":
        return "\n".join(stamp(1000 + i * 3000) + x for i, x in enumerate(PUNJABI * 2)), True
    n = list(SONGS).index(s["id"])
    if n % 5 == 3: return "", False
    if n % 5 == 2: return "\n".join(LYRICS), False
    out = []
    for i, line in enumerate(LYRICS * 3):
        at = 3000 + i * 4200
        if n % 5 == 0: line = " ".join(stamp(at + k * 420, "<>") + w for k, w in enumerate(line.split()))
        out.append(stamp(at) + line)
    return "\n".join(out), True


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass

    def send(self, data, status=200, kind="application/json", extra=None):
        body = data if isinstance(data, bytes) else json.dumps(data).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        for k, v in (extra or {}).items(): self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def no(self, status, why): self.send({"error": why}, status)

    def do_GET(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        url = urlparse(self.path)
        path, q = unquote(url.path), {k: v[0] for k, v in parse_qs(url.query).items()}
        LOG.append(f"{time.strftime('%H:%M:%S')} {self.command} {path} {self.headers.get('Range') or ''}".strip())
        try:
            if path.startswith("/demo/"): return self.control(path[6:], q)
            if not path.startswith("/api/v1/"): return self.no(404, "There is nothing here.")
            self.answer(self.command, path[8:].split("/"), q, json.loads(raw) if raw else {})
        except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
            self.close_connection = True

    do_POST = do_PUT = do_DELETE = do_GET

    def control(self, what, q):
        if what == "scans": return self.send(SCAN)
        if what == "log": return self.send({"requests": LOG[-200:], "plays": PLAYS})
        key, name = {"slow": ("slow", "kb"), "cut": ("cut", "after"), "lyrics": ("hang", "hang"), "online": ("online", "on"), "owner": ("owner", "on"), "mixes": ("mixes", "on")}[what]
        OPTS[key] = int(q[name])
        self.send(OPTS)

    def enter(self):
        TOKENS.add(token := secrets.token_hex(8))
        self.send({"token": token, "user": self.user()})

    def user(self): return {"id": "1", "name": "demo", "role": "owner" if OPTS["owner"] else "member"}

    def answer(self, method, path, q, body):
        token = (self.headers.get("Authorization") or "").removeprefix("Bearer ")
        known = token in TOKENS
        match method, *path:
            case "GET", "hello": return self.send({"app": "Grooly", "id": "demo-server", "setup": False, "user": self.user() if known else None})
            case "POST", "signin": return self.enter() if (body.get("name"), body.get("password")) == ("demo", "demo") else self.no(401, "The name or password is not right.")
            case "POST", "pair", "use": return self.enter() if body.get("code") == "abc123" else self.no(403, "This code has been used or is too old. Show a new one.")
        if not known: return self.no(401, "Sign in first.")
        skip, limit = int(q.get("skip", 0)), int(q.get("limit", 50))
        by = q.get("by", "")
        match method, *path:
            case "POST", "signout": TOKENS.discard(token)
            case "GET", "qualities": return self.send(["original"])
            case "GET", "autos":
                made = [("mix1", "Mix 1", "Mara Voss, Ilse Brandt and more")] * (OPTS["mixes"] > 1)
                made += [("lang:English", "English", "34 songs in your library"), ("genre:Dance", "Dance", "28 songs in your library"),
                         ("decade:2010", "2010s", "25 songs in your library")] * (OPTS["mixes"] > 0)
                return self.send([{"key": k, "title": t, "sub": s, "count": 30, "covers": [str(101 + (n * 3 + i) % len(ALB)) for i in range(4)]}
                                  for n, (k, t, s) in enumerate(made)])
            case "GET", "requests": return self.send([])
            case "GET", "requests", "mine": return self.send([])
            case "POST", "requests", "look": return self.look(body["text"])
            case "GET", "requests", "picture": return self.picture(q["u"])
            case "GET", "history": return self.send([{"id": str(i), "at": 0, "song": s} for i, s in enumerate(songs(SONGS[_s[n]] for n in (0, 1, 15, 21)))])
            case "GET", "songs":
                l = [s for s in SONGS.values() if ("songs", s["id"]) in LIKED] if by == "liked" else list(SONGS.values())[5:12]
                if by == "plays": l = [s | {"plays": 9 - i} for i, s in enumerate(l)]
                return self.send(songs(l[skip:skip + limit]))
            case "GET", ("albums" | "artists") as kind:
                l = list((ALB if kind == "albums" else ART).values())
                l.sort(key=(lambda x: -x["_added"]) if by == "new" else (lambda x: -x["year"]) if by == "year" else (lambda x: x["name"].lower()))
                return self.send([show(x, kind) for x in l[skip:skip + limit]])
            case ("PUT" | "DELETE"), ("songs" | "albums" | "artists") as kind, id, "like":
                (LIKED.add if method == "PUT" else LIKED.discard)((kind, id))
            case "GET", "albums", id if id in ALB: return self.send({"album": show(ALB[id], "albums"), "songs": songs(of_album(id))})
            case "GET", "artists", id if id in ART:
                theirs = [a for a in ALB.values() if a["artistId"] == id]
                return self.send(show(ART[id], "artists") | {"top": songs([s for s in SONGS.values() if s["artistId"] == id][:limit]),
                                                             "albums": albums(theirs), "appears": [], "near": artists(a for a in ART.values() if a["id"] != id), "photo": ""})
            case "GET", "albums", id, "cover" if id in ALB: return self.picture(ALB[id]["_art"])
            case "GET", "artists", id, "picture" if id in ART: return self.picture(ART[id]["_art"])
            case "GET", "songs", id, "audio" if id in SONGS: return self.file(SONGS[id])
            case "GET", "songs", id, "lyrics" if id in SONGS: return self.lyrics(SONGS[id])
            case "GET", "browse": return self.send(self.browse(q.get("path", "").rstrip("/"), "deep" in q))
            case "GET", "search":
                w = q["q"].lower().split()
                hit = lambda *s: all(x in " ".join(s).lower() for x in w)
                return self.send({"songs": songs([s for s in SONGS.values() if hit(s["title"], s["album"], s["artist"])][:limit]),
                                  "albums": albums([a for a in ALB.values() if hit(a["name"], a["artist"])][:limit]),
                                  "artists": artists([a for a in ART.values() if hit(a["name"])][:limit]), "instead": ""})
            case "POST", "levels": pass
            case "POST", "plays":
                if body.get("song") not in SONGS: return self.no(404, "This song is not here any more.")
                PLAYS.append(body | {"title": SONGS[body["song"]]["title"]})
            case _, "playlists", *rest: return self.playlists(method, rest, body)
            case _, ("server" | "scan") as what:
                if not OPTS["owner"]: return self.no(403, "Only the owner of the server can do this.")
                if what == "server": return self.send({"totals": {"songs": len(SONGS), "albums": len(ALB)}})
                if method == "POST" and not SCAN["running"]:
                    SCAN.update(running=True, count=SCAN["count"] + 1)
                    threading.Thread(target=scan, daemon=True).start()
                return self.send({k: SCAN[k] for k in ("running", "done", "all")})
            case _: return self.no(404, "There is nothing here.")
        self.send({})

    def playlists(self, method, path, body):
        def row(id):
            p = LISTS[id]
            return {"id": id, "name": p["name"], "pinned": p["pinned"], "songs": len(p["items"]),
                    "covers": list(dict.fromkeys(SONGS[i["song"]]["albumId"] for i in p["items"]))[:4]}
        if not path:
            if method == "GET": return self.send([row(i) for i in reversed(LISTS)])
            if len(body["name"]) > 100: return self.no(400, "Give the playlist a name of up to 100 letters.")
            LISTS[id := number()] = {"name": body["name"], "pinned": False, "items": []}
            return self.send(row(id))
        id, *what = path
        if id not in LISTS: return self.no(404, "This playlist is not here any more.")
        items = LISTS[id]["items"]
        match method, *what:
            case "GET", : return self.send({"playlist": row(id), "items": [{"id": i["id"], "song": show(SONGS[i["song"]], "songs")} for i in items]})
            case "PUT", : LISTS[id].update(body)
            case "DELETE", : del LISTS[id]
            case "POST", "songs": fill(LISTS[id], body["songs"])
            case "DELETE", "items", item: items[:] = [i for i in items if i["id"] != item]
            case "POST", "move":
                it = next(i for i in items if i["id"] == body["item"])
                items.remove(it)
                items.insert(next((n for n, i in enumerate(items) if i["id"] == body["before"]), len(items)), it)
        self.send({})

    def browse(self, want, deep):
        want, subs = want or "/music", {}
        inside = [s for s in SONGS.values() if s["path"].startswith(want + "/")]
        if deep: return {"folders": [], "songs": songs(inside)}
        for s in inside:
            name, *more = s["path"][len(want) + 1:].split("/")
            if more: subs[name] = subs.get(name, 0) + 1
        return {"folders": [{"name": n, "path": f"{want}/{n}", "songs": c} for n, c in sorted(subs.items())],
                "songs": songs(s for s in inside if "/" not in s["path"][len(want) + 1:])}

    def lyrics(self, s):
        if OPTS["hang"]: time.sleep(5)
        text, timed = words(s)
        letters, music = "", s["title"] == "Pole Star"
        if s["title"] == "Orion":
            text, timed = "\n".join(stamp(1000 + i * 8000) + x for i, x in enumerate(URDU)), True
            letters = "\n".join(stamp(at) + x for at, x in URDU_LETTERS)
        if music: text, timed = "", False
        online = bool(OPTS["online"])
        if not text and not music and online:
            time.sleep(1.5)
            if s["title"] != "Tail Lights": text, timed = "\n".join(stamp(1000 + i * 4000) + x for i, x in enumerate(LYRICS)), True
        self.send({"text": text, "timed": timed, "letters": letters, "music": music, "online": online})

    def look(self, text):
        """An artist with albums, one of those albums, or a link that cannot be read."""
        art = [a["_art"] for a in ALB.values() if a["_art"] not in ("", "NONE", None)]
        need = lambda *l: [{"title": t, "artist": "The Lanterns", "ms": 200000, "song": "0", "state": "need", "found": []} for t in l]
        out = {"link": text, "many": True, "notes": [], "by": "", "releases": []}
        if "@thelanterns" in text:
            made = [("Night Boats", "Album", "2024"), ("A Rather Long Name for an Album", "Album", "2019"), ("Harbour", "Album", ""), ("Tide", "Single", "2025"), ("Four Lamps", "EP", "2018")]
            return self.send(out | {"kind": "artist", "name": "The Lanterns", "source": "YouTube Music artist", "picture": art[0],
                                    "songs": need(*(f"Lantern song {i}" for i in range(1, 8))),
                                    "releases": [{"title": t, "kind": k, "year": y, "picture": art[i % len(art)], "link": f"https://music.youtube.com/browse/{i}"} for i, (t, k, y) in enumerate(made)]})
        if "/browse/0" in text:
            return self.send(out | {"kind": "album", "name": "Night Boats", "by": "The Lanterns", "source": "YouTube Music album", "picture": art[0], "songs": need("Cast Off", "Low Water")})
        self.no(400, "This link cannot be read. Grooly reads YouTube, YouTube Music and Spotify links to songs, albums, artists and playlists.")

    def picture(self, art):
        week = {"Cache-Control": "max-age=604800"}
        if art in PICTURES: return self.send(PICTURES[art], kind="image/png", extra=week)
        if art and art != "NONE": return self.send((HERE / "demo_covers" / f"{art}.jpg").read_bytes(), kind="image/jpeg", extra=week)
        self.no(404, "There is no picture.")

    def file(self, s):
        data = sound(s)
        tag, total, start, end = f'"{s["id"]}-{len(data)}"', len(data), 0, len(data) - 1
        part = re.fullmatch(r"bytes=(\d*)-(\d*)", self.headers.get("Range") or "")
        if part and self.headers.get("If-Range", tag) == tag:
            if part[1]: start, end = int(part[1]), int(part[2] or end)
            else: start = total - int(part[2])
            if start >= total: return self.send(b"", 416, extra={"Content-Range": f"bytes */{total}"})
        end = min(end, total - 1)
        self.send_response(206 if part else 200)
        self.send_header("Content-Type", "audio/x-wav" if s["path"].endswith("wav") else "audio/flac")
        self.send_header("Content-Length", str(end - start + 1))
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("ETag", tag)
        self.send_header("Last-Modified", "Mon, 01 Jun 2026 10:00:00 GMT")
        if part: self.send_header("Content-Range", f"bytes {start}-{end}/{total}")
        self.end_headers()
        step, sent = 32768, 0
        for i in range(start, end + 1, step):
            chunk = data[i:min(i + step, end + 1)]
            self.wfile.write(chunk)
            sent += len(chunk)
            if OPTS["cut"] and sent > OPTS["cut"] * 1024:
                self.close_connection = True
                self.connection.close()
                return
            if OPTS["slow"]: time.sleep(len(chunk) / 1024 / OPTS["slow"])


if __name__ == "__main__":
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("--port", type=int, default=1980)
    a.add_argument("--slow", type=int, default=0)
    a.add_argument("--host", default="127.0.0.1", help="use 0.0.0.0 to reach it from a phone on your Wi-Fi")
    o = a.parse_args()
    OPTS.update(slow=o.slow)
    print(f"Demo server on http://{o.host}:{o.port} (user demo, password demo)", flush=True)
    ThreadingHTTPServer((o.host, o.port), Handler).serve_forever()
