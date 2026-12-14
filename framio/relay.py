"""Outbound HTTPS relay client for internet mobile access (Cloudflare Workers free tier).

Zero extra dependencies: uses stdlib urllib + Pillow so FramioConnect.exe stays tiny.
Works behind any NAT/CGNAT and during Modern Standby (S0 Network Connected).
"""
import io
import json
import threading
import time
import urllib.error
import urllib.request

from . import power
from .inject import Injector

MAX_W = 1024


class RelayClient:
    def __init__(self, ctrl):
        self.ctrl = ctrl
        self.running = False
        self.connected = False
        self.last_error = ""
        self.injector = Injector()
        self._thread = None

    def start(self):
        if self.running:
            return
        self.running = True
        self._thread = threading.Thread(target=self._loop, daemon=True)
        self._thread.start()

    def stop(self):
        self.running = False
        self.connected = False
        power.keep_awake(False)

    def _base(self):
        url = (self.ctrl.cfg.get("relay_url") or "").strip().rstrip("/")
        dev_id = str(self.ctrl.cfg.get("device_id") or "").strip()
        if not url or not dev_id:
            return None
        return f"{url}/api/{dev_id}"

    def _key(self):
        c = self.ctrl.cfg
        return str(c.get("mobile_password") or c.get("remote_password") or "")

    def _loop(self):
        streaming = False
        active_until = 0.0
        while self.running:
            base = self._base()
            key = self._key()
            if not base or not key:
                self.connected = False
                time.sleep(3)
                continue

            try:
                payload = json.dumps({
                    "status": {
                        "name": self.ctrl.cfg.get("device_name", "PC"),
                        "power": power.power_status(),
                        "macs": power.local_macs(),
                    }
                }).encode("utf-8")
                req = urllib.request.Request(
                    f"{base}/pc/poll",
                    data=payload,
                    headers={
                        "Content-Type": "application/json",
                        "X-Framio-Key": key,
                        "User-Agent": "FramioConnect/2.6",
                    },
                    method="POST",
                )
                with urllib.request.urlopen(req, timeout=8) as resp:
                    data = json.loads(resp.read().decode("utf-8") or "{}")

                if not self.connected:
                    self.connected = True
                    self.last_error = ""
                    self.ctrl.changed()

                cmds = data.get("commands") or []
                if cmds:
                    active_until = time.time() + 15.0
                    for cmd in cmds:
                        self._handle_cmd(cmd, base, key)

                want_stream = bool(data.get("stream"))
                if want_stream:
                    active_until = time.time() + 10.0
                    if not streaming:
                        streaming = True
                        power.wake_display()
                        power.keep_awake(True)
                    self._push_frame(base, key)
                    time.sleep(0.15)
                else:
                    if streaming:
                        streaming = False
                        power.keep_awake(False)
                    # Low-latency 60ms burst while user is actively controlling, 1.5s when idle
                    time.sleep(0.06 if time.time() < active_until else 1.5)

            except Exception as e:
                if self.connected or self.last_error != str(e):
                    self.connected = False
                    self.last_error = str(e)
                    self.ctrl.changed()
                if streaming:
                    streaming = False
                    power.keep_awake(False)
                time.sleep(3.0)

    def _handle_cmd(self, cmd, base=None, key=None):
        t = cmd.get("type")
        if t == "power":
            act = cmd.get("action", "")
            self.ctrl.logcb("power_action", action=act)
            if act == "wake":
                power.wake_display()
            elif act == "standby":
                power.remote_standby(delay=0.5)
            elif act == "lock":
                power.lock_pc()
            elif act == "sleep":
                power.sleep_pc(delay=1.2)
            elif act == "shutdown":
                power.shutdown_pc(delay=3)
            elif act == "restart":
                power.restart_pc(delay=3)
        elif t == "macro":
            power.run_macro(str(cmd.get("name", "")))
        elif t == "wol":
            mac = cmd.get("mac", "")
            try:
                norm = power.send_wol(mac)
                self.ctrl.logcb("wol_sent", mac=norm)
            except Exception:
                pass
        elif t == "input":
            line = str(cmd.get("cmd", "")).strip()
            if line:
                try:
                    self.injector.handle(line.split())
                except Exception:
                    pass
        elif t == "file" and base and key:
            self._pull_file(base, key, cmd.get("id", ""), cmd.get("name", "file.bin"))

    def _pull_file(self, base, key, fid, name):
        import os
        try:
            safe = os.path.basename(name or "file.bin").replace("..", "_")
            dl_dir = os.path.join(os.path.expanduser("~"), "Downloads", "Framio")
            os.makedirs(dl_dir, exist_ok=True)
            req = urllib.request.Request(
                f"{base}/pc/file/{fid}",
                headers={"X-Framio-Key": key, "User-Agent": "FramioConnect/2.6"},
                method="GET",
            )
            with urllib.request.urlopen(req, timeout=30) as resp:
                data = resp.read()
            dst = os.path.join(dl_dir, safe)
            with open(dst, "wb") as f:
                f.write(data)
            self.ctrl.ev("files", who="Mobile", paths=[dst])
        except Exception:
            pass

    def _push_frame(self, base, key):
        try:
            from PIL import Image, ImageGrab
            img = ImageGrab.grab()
            if img.width > MAX_W:
                img = img.resize((MAX_W, int(img.height * MAX_W / img.width)), Image.BILINEAR)
            buf = io.BytesIO()
            img.save(buf, "JPEG", quality=55)
            req = urllib.request.Request(
                f"{base}/pc/frame",
                data=buf.getvalue(),
                headers={
                    "Content-Type": "image/jpeg",
                    "X-Framio-Key": key,
                    "User-Agent": "FramioConnect/2.4",
                },
                method="POST",
            )
            with urllib.request.urlopen(req, timeout=5):
                pass
        except Exception:
            pass
