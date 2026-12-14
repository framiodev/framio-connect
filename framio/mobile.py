"""Mobile PWA HTTP server: power control (Wake/Sleep/Lock/Shutdown), WoL Bridge, and touch Remote Desktop."""
import hashlib
import io
import json
import mimetypes
import os
import secrets
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlparse

from . import APP_NAME, power
from .inject import Injector

WEB_DIR = (os.path.join(sys._MEIPASS, "framio", "web") if hasattr(sys, "_MEIPASS")
           else os.path.join(os.path.dirname(os.path.abspath(__file__)), "web"))

MAX_W = 1280
FPS = 10


class MobileServer:
    """Serves the mobile PWA and handles authenticated power, WoL Bridge, and remote desktop requests."""

    def __init__(self, ctrl, port):
        self.ctrl = ctrl
        self.port = int(port)
        self.httpd = None
        self.tokens = {}          # token -> expiry timestamp
        self.fail = {}            # ip -> [timestamps]
        self.active_streams = 0
        self.lock = threading.Lock()
        self.injector = Injector()

    def start(self):
        srv = self

        class H(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *a):
                pass

            def _send(self, code, body=b"", ctype="application/json", extra=None):
                self.send_response(code)
                self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Cache-Control", "no-store")
                self.send_header("X-Content-Type-Options", "nosniff")
                for k, v in (extra or {}).items():
                    self.send_header(k, v)
                self.end_headers()
                self.wfile.write(body)

            def _json(self, obj, code=200):
                self._send(code, json.dumps(obj, default=str).encode())

            def _authed(self, q=None):
                tok = self.headers.get("X-Mobile-Token") or ((q or {}).get("t") or [""])[0]
                if not tok:
                    return False
                with srv.lock:
                    exp = srv.tokens.get(tok)
                    if not exp or exp < time.time():
                        srv.tokens.pop(tok, None)
                        return False
                return True

            def do_GET(self):
                u = urlparse(self.path)
                q = parse_qs(u.query)
                path = unquote(u.path)

                if path in ("/", "/mobile"):
                    fp = os.path.join(WEB_DIR, "mobile.html")
                    with open(fp, "rb") as f:
                        return self._send(200, f.read(), "text/html; charset=utf-8")

                if path == "/manifest.json":
                    fp = os.path.join(WEB_DIR, "manifest.json")
                    with open(fp, "rb") as f:
                        return self._send(200, f.read(), "application/manifest+json")

                if path.startswith("/static/"):
                    fp = os.path.realpath(os.path.join(WEB_DIR, path[len("/static/"):]))
                    if not fp.startswith(os.path.realpath(WEB_DIR) + os.sep) or not os.path.isfile(fp):
                        return self._send(404, b"not found", "text/plain")
                    with open(fp, "rb") as f:
                        data = f.read()
                    ct = mimetypes.guess_type(fp)[0] or "application/octet-stream"
                    return self._send(200, data, ct)

                if not self._authed(q):
                    return self._json({"error": "unauthorized"}, 401)

                if path == "/api/status":
                    c = srv.ctrl.cfg
                    return self._json({
                        "name": c["device_name"],
                        "id": c["device_id"],
                        "power": power.power_status(),
                        "macs": power.local_macs(),
                        "wol_devices": c.get("wol_devices", []),
                        "app": APP_NAME,
                    })

                if path == "/api/stream":
                    return self._stream_mjpeg()

                self._send(404, b"not found", "text/plain")

            def do_POST(self):
                u = urlparse(self.path)
                q = parse_qs(u.query)
                path = unquote(u.path)
                n = int(self.headers.get("Content-Length") or 0)
                if path == "/api/upload":
                    if not self._authed(q):
                        return self._json({"error": "unauthorized"}, 401)
                    if n <= 0 or n > 50_000_000:
                        return self._json({"error": "invalid size"}, 413)
                    raw = self.rfile.read(n)
                    fname = os.path.basename((q.get("name") or ["file.bin"])[0]).replace("..", "_")
                    dl_dir = os.path.join(os.path.expanduser("~"), "Downloads", "Framio")
                    os.makedirs(dl_dir, exist_ok=True)
                    dst = os.path.join(dl_dir, fname)
                    with open(dst, "wb") as f:
                        f.write(raw)
                    srv.ctrl.ev("files", who="Mobile", paths=[dst])
                    return self._json({"ok": True, "name": fname})
                if n > 1_000_000:
                    return self._json({"error": "payload too large"}, 413)
                body = self.rfile.read(n) if n else b"{}"
                try:
                    data = json.loads(body.decode("utf-8") or "{}")
                except Exception:
                    return self._json({"error": "bad json"}, 400)

                if path == "/api/login":
                    ip = self.client_address[0]
                    if srv._blocked(ip):
                        return self._json({"error": "too many attempts"}, 429)
                    pw = str(data.get("password", ""))
                    expected = str(srv.ctrl.cfg.get("mobile_password") or srv.ctrl.cfg.get("remote_password") or "")
                    if not expected or not secrets.compare_digest(pw.encode(), expected.encode()):
                        srv._record_fail(ip)
                        srv.ctrl.logcb("mobile_bad_pw", ip=ip)
                        return self._json({"error": "invalid password"}, 401)
                    tok = secrets.token_urlsafe(24)
                    with srv.lock:
                        srv.tokens[tok] = time.time() + 12 * 3600
                    power.wake_display()
                    srv.ctrl.logcb("mobile_login", ip=ip)
                    return self._json({"token": tok, "name": srv.ctrl.cfg["device_name"]})

                if not self._authed():
                    return self._json({"error": "unauthorized"}, 401)

                if path == "/api/power":
                    act = data.get("action", "")
                    if act == "wake":
                        power.wake_display()
                        srv.ctrl.logcb("power_action", action="wake")
                        return self._json({"ok": True, "action": "wake"})
                    if act == "standby":
                        srv.ctrl.logcb("power_action", action="standby")
                        power.remote_standby(delay=0.5)
                        return self._json({"ok": True, "action": "standby"})
                    if act == "lock":
                        power.lock_pc()
                        srv.ctrl.logcb("power_action", action="lock")
                        return self._json({"ok": True, "action": "lock"})
                    if act == "sleep":
                        srv.ctrl.logcb("power_action", action="sleep")
                        power.sleep_pc(delay=1.2)
                        return self._json({"ok": True, "action": "sleep"})
                    if act == "shutdown":
                        srv.ctrl.logcb("power_action", action="shutdown")
                        power.shutdown_pc(delay=3)
                        return self._json({"ok": True, "action": "shutdown"})
                    if act == "restart":
                        srv.ctrl.logcb("power_action", action="restart")
                        power.restart_pc(delay=3)
                        return self._json({"ok": True, "action": "restart"})
                    return self._json({"error": "unknown action"}, 400)

                if path == "/api/wol":
                    mac = data.get("mac", "")
                    bcast = data.get("broadcast", "255.255.255.255")
                    try:
                        norm = power.send_wol(mac, broadcast=bcast)
                        srv.ctrl.logcb("wol_sent", mac=norm)
                        return self._json({"ok": True, "mac": norm})
                    except Exception as e:
                        return self._json({"error": str(e)}, 400)

                if path == "/api/input":
                    line = str(data.get("cmd", "")).strip()
                    if line:
                        try:
                            srv.injector.handle(line.split())
                        except Exception:
                            pass
                    return self._json({"ok": True})

                if path == "/api/macro":
                    ok = power.run_macro(str(data.get("name", "")))
                    return self._json({"ok": ok})

                self._send(404, b"not found", "text/plain")

            def _stream_mjpeg(self):
                from PIL import Image, ImageGrab
                power.wake_display()
                with srv.lock:
                    srv.active_streams += 1
                    power.keep_awake(True)
                try:
                    self.send_response(200)
                    self.send_header("Content-Type", "multipart/x-mixed-replace; boundary=frame")
                    self.send_header("Cache-Control", "no-store")
                    self.send_header("Connection", "close")
                    self.end_headers()
                    self.close_connection = True
                    last, last_sent = None, 0.0
                    while srv.httpd is not None:
                        t0 = time.time()
                        img = ImageGrab.grab()
                        if img.width > MAX_W:
                            img = img.resize((MAX_W, int(img.height * MAX_W / img.width)), Image.BILINEAR)
                        h = hashlib.blake2b(img.tobytes(), digest_size=8).digest()
                        if h != last or t0 - last_sent > 1.5:
                            buf = io.BytesIO()
                            img.save(buf, "JPEG", quality=58)
                            jpg = buf.getvalue()
                            self.wfile.write(
                                b"--frame\r\nContent-Type: image/jpeg\r\nContent-Length: "
                                + str(len(jpg)).encode() + b"\r\n\r\n" + jpg + b"\r\n"
                            )
                            self.wfile.flush()
                            last, last_sent = h, t0
                        dt = time.time() - t0
                        if dt < 1 / FPS:
                            time.sleep(1 / FPS - dt)
                except OSError:
                    pass
                finally:
                    with srv.lock:
                        srv.active_streams = max(0, srv.active_streams - 1)
                        if srv.active_streams == 0:
                            power.keep_awake(False)

        self.httpd = ThreadingHTTPServer(("0.0.0.0", self.port), H)
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def _blocked(self, ip):
        now = time.time()
        with self.lock:
            lst = [t for t in self.fail.get(ip, []) if now - t < 60]
            self.fail[ip] = lst
            return len(lst) >= 6

    def _record_fail(self, ip):
        with self.lock:
            self.fail.setdefault(ip, []).append(time.time())

    def stop(self):
        if self.httpd:
            try:
                self.httpd.shutdown()
                self.httpd.server_close()
            except Exception:
                pass
            self.httpd = None
        power.keep_awake(False)
