#!/usr/bin/env python3
"""A simulated DLNA media renderer for testing BeamDeck without a TV.

It answers SSDP searches, serves a device description, accepts AVTransport and
RenderingControl actions, and fetches part of whatever media it is told to play.
"""
import html, re, socket, struct, subprocess, sys, threading, time, urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 49152
state = {"transport": "NO_MEDIA_PRESENT", "uri": "", "position": 0.0, "since": None, "volume": 50}


def lan_ip():
    # Prefer the Wi-Fi interface so a VPN tunnel is not advertised.
    wifi = subprocess.run(["ipconfig", "getifaddr", "en0"], capture_output=True, text=True).stdout.strip()
    if wifi:
        return wifi
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("192.168.255.255", 9))
        return s.getsockname()[0]
    except OSError:
        return "127.0.0.1"
    finally:
        s.close()


def position():
    return state["position"] + (time.time() - state["since"] if state["since"] else 0)


def clock(seconds):
    s = int(seconds)
    return "%d:%02d:%02d" % (s // 3600, s // 60 % 60, s % 60)


def log(*parts):
    print(*parts, flush=True)


DESCRIPTION = """<?xml version="1.0"?>
<root xmlns="urn:schemas-upnp-org:device-1-0"><device>
<deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
<friendlyName>Simulated DLNA TV</friendlyName><modelName>FakeRenderer</modelName>
<UDN>uuid:beamdeck-fake-dlna</UDN><serviceList>
<service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType><controlURL>/avt</controlURL></service>
<service><serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType><controlURL>/rc</controlURL></service>
</serviceList></device></root>"""


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, body, code=200):
        data = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", 'text/xml; charset="utf-8"')
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/description.xml":
            return self.reply(DESCRIPTION)
        self.reply("", 404)

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0))).decode()
        service, action = self.headers.get("SOAPACTION", "#").strip('"').split("#")

        def arg(name):
            m = re.search("<%s>(.*?)</%s>" % (name, name), body, re.S)
            return html.unescape(m.group(1)) if m else ""

        values = {}
        if action == "SetAVTransportURI":
            state.update(transport="STOPPED", uri=arg("CurrentURI"), position=0.0, since=None)
            log("LOAD", state["uri"])
            try:
                request = urllib.request.Request(state["uri"], headers={"Range": "bytes=0-1023"})
                with urllib.request.urlopen(request, timeout=5) as r:
                    log("FETCHED", r.status, len(r.read(1024)), r.headers.get("Content-Type"))
            except Exception as error:
                log("FETCH-FAILED", error)
        elif action == "Play":
            state.update(transport="PLAYING", since=time.time())
        elif action == "Pause":
            state.update(position=position(), since=None, transport="PAUSED_PLAYBACK")
        elif action == "Stop":
            state.update(position=0.0, since=None, transport="STOPPED")
        elif action == "Seek":
            h, m, s = arg("Target").split(":")
            state["position"] = int(h) * 3600 + int(m) * 60 + int(s)
            if state["since"]:
                state["since"] = time.time()
        elif action == "GetTransportInfo":
            values = {"CurrentTransportState": state["transport"]}
        elif action == "GetPositionInfo":
            values = {"RelTime": clock(position()), "TrackDuration": "0:10:00"}
        elif action == "SetVolume":
            state["volume"] = int(arg("DesiredVolume"))
        elif action == "GetVolume":
            values = {"CurrentVolume": state["volume"]}
        if not action.startswith("Get"):
            log("ACTION", action)
        inner = "".join("<%s>%s</%s>" % (k, v, k) for k, v in values.items())
        self.reply('<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>'
                   '<u:%sResponse xmlns:u="%s">%s</u:%sResponse></s:Body></s:Envelope>'
                   % (action, service, inner, action))


def ssdp():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
    try:
        s.bind(("", 1900))
    except OSError as error:
        return log("SSDP unavailable:", error)
    try:
        group = struct.pack("4s4s", socket.inet_aton("239.255.255.250"), socket.inet_aton(lan_ip()))
        s.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, group)
    except OSError:
        pass
    while True:
        data, sender = s.recvfrom(2048)
        if data.startswith(b"M-SEARCH") and b"AVTransport" in data:
            s.sendto(("HTTP/1.1 200 OK\r\nCACHE-CONTROL: max-age=60\r\n"
                      "LOCATION: http://%s:%d/description.xml\r\n"
                      "ST: urn:schemas-upnp-org:service:AVTransport:1\r\n\r\n" % (lan_ip(), PORT)).encode(), sender)


threading.Thread(target=ssdp, daemon=True).start()
log("Simulated DLNA TV: http://%s:%d/description.xml" % (lan_ip(), PORT))
ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
