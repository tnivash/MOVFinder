#!/usr/bin/env python3
"""A simulated Chromecast for testing BeamDeck without a TV.

Speaks the length-prefixed protobuf Cast v2 protocol over TLS with a throwaway
self-signed certificate, and fetches part of whatever media it is told to load.
"""
import json, os, socket, ssl, struct, subprocess, sys, tempfile, threading, time, urllib.request

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8009


def log(*parts):
    print(*parts, flush=True)


def varint(n):
    out = b""
    while n >= 0x80:
        out += bytes([n & 0x7F | 0x80])
        n >>= 7
    return out + bytes([n])


def read_varint(data, i):
    shift = result = 0
    while True:
        byte = data[i]
        i += 1
        result |= (byte & 0x7F) << shift
        if byte < 0x80:
            return result, i
        shift += 7


def decode(data):
    fields, i = {}, 0
    while i < len(data):
        key, i = read_varint(data, i)
        if key & 7 == 0:
            _, i = read_varint(data, i)
        else:
            length, i = read_varint(data, i)
            fields[key >> 3] = data[i:i + length].decode()
            i += length
    return fields


def encode(source, destination, namespace, payload):
    def string(field, value):
        raw = value.encode()
        return varint(field << 3 | 2) + varint(len(raw)) + raw
    body = (b"\x08\x00" + string(2, source) + string(3, destination) + string(4, namespace)
            + b"\x28\x00" + string(6, json.dumps(payload)))
    return struct.pack(">I", len(body)) + body


def fetch(url):
    try:
        request = urllib.request.Request(url, headers={"Range": "bytes=0-1023"})
        with urllib.request.urlopen(request, timeout=5) as r:
            log("FETCHED", r.status, len(r.read(1024)), r.headers.get("Content-Type"))
            return True
    except Exception as error:
        log("FETCH-FAILED", error)
        return False


class Receiver:
    def __init__(self):
        self.app = False
        self.volume = 0.5
        self.media = None
        self.position = 0.0
        self.since = None
        self.player = "IDLE"
        self.failed = False

    def now(self):
        return self.position + (time.time() - self.since if self.since else 0)

    def receiver_status(self, rid):
        apps = [{"appId": "CC1AD845", "transportId": "web-1", "sessionId": "s1"}] if self.app else []
        return {"type": "RECEIVER_STATUS", "requestId": rid,
                "status": {"applications": apps, "volume": {"level": self.volume}}}

    def media_status(self, rid):
        status = []
        if self.media:
            status = [{"mediaSessionId": 7, "playerState": self.player, "currentTime": self.now(),
                       "media": {"duration": 600.0}}]
            if self.failed:
                status[0]["idleReason"] = "ERROR"
        return {"type": "MEDIA_STATUS", "requestId": rid, "status": status}

    def handle(self, namespace, m):
        kind, rid = m["type"], m.get("requestId", 0)
        space = namespace.rsplit(".", 1)[-1]
        if space == "heartbeat":
            return {"type": "PONG"} if kind == "PING" else None
        if space == "connection":
            return None
        if kind != "GET_STATUS":
            log("ACTION", kind)
        if space == "receiver":
            if kind == "LAUNCH":
                self.app = True
            if kind == "SET_VOLUME":
                self.volume = m["volume"]["level"]
            return self.receiver_status(rid)
        if kind == "LOAD":
            self.media = m["media"]
            log("LOAD", self.media["contentId"], self.media["contentType"], self.media["streamType"])
            self.failed = not fetch(self.media["contentId"])
            for track in self.media.get("tracks", []):
                log("SUBTITLES", track["trackContentId"], m.get("activeTrackIds"))
                fetch(track["trackContentId"])
            self.position, self.since, self.player = 0.0, time.time(), "PLAYING"
            if self.failed:
                self.since, self.player = None, "IDLE"
        elif kind == "GET_STATUS" and "mediaSessionId" not in m:
            pass
        elif m.get("mediaSessionId") != 7 or not self.media:
            return {"type": "INVALID_REQUEST", "requestId": rid}
        elif kind == "PAUSE":
            self.position, self.since, self.player = self.now(), None, "PAUSED"
        elif kind == "PLAY":
            self.since, self.player = time.time(), "PLAYING"
        elif kind == "SEEK":
            self.position = m["currentTime"]
            self.since = time.time() if self.since else None
        elif kind == "STOP":
            reply = {"type": "MEDIA_STATUS", "requestId": rid, "status": [
                {"mediaSessionId": 7, "playerState": "IDLE", "idleReason": "CANCELLED", "currentTime": 0}]}
            self.media, self.since, self.player, self.position = None, None, "IDLE", 0.0
            return reply
        return self.media_status(rid)


receiver = Receiver()
# Set DROP_AFTER=PLAY to close the connection once after that command, like a sleeping phone.
drop_after = os.environ.get("DROP_AFTER")


def serve(connection):
    def exactly(n):
        data = b""
        while len(data) < n:
            chunk = connection.recv(n - len(data))
            if not chunk:
                raise EOFError
            data += chunk
        return data

    global drop_after
    log("CONNECTED")
    try:
        while True:
            fields = decode(exactly(struct.unpack(">I", exactly(4))[0]))
            reply = receiver.handle(fields[4], json.loads(fields[6]))
            if reply:
                connection.sendall(encode(fields[3], fields[2], fields[4], reply))
            if drop_after and json.loads(fields[6])["type"] == drop_after:
                drop_after = None
                time.sleep(0.2)
                log("DROPPING")
                connection.shutdown(socket.SHUT_RDWR)
                connection.close()
                return
    except (EOFError, OSError):
        log("DISCONNECTED")


with tempfile.TemporaryDirectory() as tmp:
    cert, key = os.path.join(tmp, "cert.pem"), os.path.join(tmp, "key.pem")
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                    "-subj", "/CN=fake-cast", "-keyout", key, "-out", cert],
                   check=True, capture_output=True)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(cert, key)

server = socket.socket()
server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
server.bind(("0.0.0.0", PORT))
server.listen()
log("Simulated Chromecast on port %d" % PORT)
while True:
    raw, _ = server.accept()
    try:
        secured = context.wrap_socket(raw, server_side=True)
    except (ssl.SSLError, OSError) as error:
        log("TLS-FAILED", error)
        continue
    threading.Thread(target=serve, args=(secured,), daemon=True).start()
