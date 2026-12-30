"""A pretend Google Cast speaker for the tests. It fetches songs the way a real one does.

Needs `pip install protobuf`, so the app's own message code is checked against Google's.
Its certificate is made with openssl at each start and thrown away.
Commands on standard input: finish, pause, drop (the line), away, back, end (the app), state.
"""
import argparse, json, os, shutil, socket, ssl, struct, subprocess, sys, tempfile, threading, time, urllib.error, urllib.request
from pathlib import Path
from google.protobuf import descriptor_pb2, descriptor_pool, message_factory

f = descriptor_pb2.FileDescriptorProto(name="cast.proto", package="cast", syntax="proto2")
m = f.message_type.add(name="CastMessage")
for number, name, kind, label in [(1, "protocol_version", 5, 2), (2, "source_id", 9, 2), (3, "destination_id", 9, 2),
                                  (4, "namespace", 9, 2), (5, "payload_type", 5, 2), (6, "payload_utf8", 9, 1),
                                  (7, "payload_binary", 12, 1)]:
    m.field.add(name=name, number=number, type=kind, label=label)
pool = descriptor_pool.DescriptorPool()
pool.Add(f)
Message = message_factory.GetMessageClass(pool.FindMessageTypeByName("cast.CastMessage"))
NS = "urn:x-cast:com.google.cast."

lock = threading.RLock()
lines, S = {}, {"app": None, "level": .4, "media": None, "loads": [], "away": False, "session": 0, "stops": 0, "bad": [], "volumes": 0}


def say(*a): print(*a, flush=True)


def send(c, space, body, to="*", source="receiver-0"):
    b = Message(protocol_version=0, source_id=source, destination_id=to, namespace=NS + space, payload_type=0,
                payload_utf8=json.dumps(body)).SerializeToString()
    try:
        # In two pieces, because networks cut where they like.
        with lock:
            c.sendall(struct.pack(">I", len(b)) + b[:7])
            c.sendall(b[7:])
    except OSError: lines.pop(c, None)


def receiver(rid=0):
    apps = [{"appId": "CC1AD845", "sessionId": S["app"], "transportId": "web-" + S["app"], "displayName": "Default Media Receiver"}] if S["app"] else []
    return {"type": "RECEIVER_STATUS", "requestId": rid, "status": {"applications": apps, "volume": {"level": S["level"], "muted": False, "controlType": "attenuation"}}}


def place(M): return M["at"] + (time.time() - M["since"] if M["state"] == "PLAYING" else 0)


def media(rid=0):
    M = S["media"]
    if not M: return {"type": "MEDIA_STATUS", "requestId": rid, "status": []}
    s = {"mediaSessionId": M["id"], "playbackRate": 1, "playerState": M["state"], "currentTime": place(M), "media": {"contentId": M["url"], "duration": M["length"]}}
    if M["state"] == "IDLE": s["idleReason"] = M["why"]
    return {"type": "MEDIA_STATUS", "requestId": rid, "status": [s]}


def tell(space, body):
    for c in list(lines): send(c, space, body, source="receiver-0" if space == "receiver" else "web-" + str(S["app"]))


def fetch(url, asked=None):
    q = urllib.request.Request(url, headers={"Range": asked} if asked else {})
    with urllib.request.urlopen(q, timeout=10) as r: return r.status, r.headers, r.read()  # Names in any case


def load(c, b, who):
    a, n = b["media"], len(S["loads"]) + 1
    note = {"title": a["metadata"]["title"], "type": a["contentType"], "from": b["currentTime"]}
    S["loads"].append(note)
    if S["media"] and S["media"]["state"] != "IDLE":
        S["media"].update(at=place(S["media"]), state="IDLE", why="INTERRUPTED")
        tell("media", media())
    back = lambda body: send(c, "media", body, who, "web-" + S["app"])
    try:
        status, h, all_ = fetch(a["contentId"])
        note.update(status=status, size=len(all_), served=h.get("Content-Type"), open=h.get("Access-Control-Allow-Origin"))
        s2, h2, part = fetch(a["contentId"], "bytes=100-299")
        note["range"] = s2 == 206 and part == all_[100:300] and h2.get("Content-Range") == f"bytes 100-299/{len(all_)}"
        try: note["cover"] = len(fetch(a["metadata"]["images"][0]["url"])[2])
        except urllib.error.HTTPError: note["cover"] = 0
        if all_[:4] != b"RIFF": raise ValueError("not music")
    except (urllib.error.URLError, OSError, ValueError) as e:
        note["error"] = str(e)
        return back({"type": "LOAD_FAILED", "requestId": b["requestId"]})
    if n != len(S["loads"]): return back({"type": "LOAD_CANCELLED", "requestId": b["requestId"]})
    S["media"] = {"id": n, "state": "PLAYING", "at": b["currentTime"], "since": time.time(), "url": a["contentId"], "length": a.get("duration", 180) + .5}
    back(media(b["requestId"]))
    tell("media", media())


def hear(c, x):
    b, who, space, rid = json.loads(x.payload_utf8), x.source_id, x.namespace.removeprefix(NS), 0
    rid, kind, M = b.get("requestId", 0), b["type"], S["media"]
    if space == "tp.heartbeat" and kind == "PING": send(c, space, {"type": "PONG"}, who)
    elif space == "tp.connection": lines[c].add(x.destination_id)
    elif x.destination_id not in lines[c]: S["bad"].append(f"{kind} before CONNECT")
    elif space == "receiver":
        if kind == "LAUNCH":
            time.sleep(.4)
            S["session"] += 1; S["app"] = f"s{S['session']}"; S["media"] = None
        elif kind == "STOP": S["app"] = S["media"] = None; S["stops"] += 1
        elif kind == "SET_VOLUME": S["level"] = round(b["volume"]["level"], 3); S["volumes"] += 1
        send(c, space, receiver(rid), who)
        if kind != "GET_STATUS": tell("receiver", receiver())
    elif space == "media":
        if kind == "LOAD": return threading.Thread(target=load, args=(c, b, who), daemon=True).start()
        if kind != "GET_STATUS":
            if not M or b["mediaSessionId"] != M["id"] or M["state"] == "IDLE":
                return send(c, space, {"type": "INVALID_PLAYER_STATE", "requestId": rid}, who, x.destination_id)
            at = place(M)
            if kind == "SEEK": at = b["currentTime"]
            state = {"PLAY": "PLAYING", "PAUSE": "PAUSED", "STOP": "IDLE"}.get(kind, M["state"])
            M.update(at=at, since=time.time(), state=state, why="CANCELLED")
        send(c, space, media(rid), who, x.destination_id)
        if kind != "GET_STATUS": tell("media", media())


def serve(c):
    def exact(n):
        out = b""
        while len(out) < n:
            d = c.recv(n - len(out))
            if not d: raise OSError
            out += d
        return out
    try:
        while True: hear(c, Message.FromString(exact(struct.unpack(">I", exact(4))[0])))
    except (OSError, ValueError): lines.pop(c, None)
    except KeyError: pass


def commands():
    for w in sys.stdin:
        w, M = w.strip(), S["media"]
        if w == "finish": M.update(at=M["length"], state="IDLE", why="FINISHED"); tell("media", media())
        elif w == "pause": M.update(at=place(M), state="PAUSED"); tell("media", media())
        elif w in ("drop", "away"):
            S["away"] = w == "away"
            for c in list(lines):
                try: c.shutdown(socket.SHUT_RDWR)
                except OSError: pass
                c.close()
            lines.clear()
        elif w == "back": S["away"] = False
        elif w == "end": S["app"] = S["media"] = None; tell("receiver", receiver())
        say("STATE " + json.dumps({k: v for k, v in S.items() if k != "media"} | {"media": M and M | {"now": place(M)}, "lines": len(lines)}))


p = argparse.ArgumentParser(); p.add_argument("--port", type=int, required=True)
port = p.parse_args().port
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
with tempfile.TemporaryDirectory() as d:
    # Git for Windows brings openssl along, but not always on the PATH.
    tool = shutil.which("openssl") or r"C:\Program Files\Git\usr\bin\openssl.exe"
    subprocess.run([tool, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=speaker",
                    "-keyout", "key.pem", "-out", "cert.pem"], cwd=d, check=True, capture_output=True, env=os.environ | {"MSYS_NO_PATHCONV": "1"})
    ctx.load_cert_chain(Path(d) / "cert.pem", Path(d) / "key.pem")
s = socket.create_server(("127.0.0.1", port))
threading.Thread(target=commands, daemon=True).start()
say("READY")
while True:
    c, _ = s.accept()
    if S["away"]: c.close(); continue
    try: c = ctx.wrap_socket(c, server_side=True)
    except OSError: continue
    lines[c] = set()
    threading.Thread(target=serve, args=(c,), daemon=True).start()
