"""Power management, Modern Standby wake, and Wake-on-LAN / WoWLAN Magic Packet utilities."""
import ctypes
import re
import socket
import subprocess
import threading
import time

_MAC_RE = re.compile(r"^[0-9A-Fa-f]{12}$")

# SetThreadExecutionState flags
ES_CONTINUOUS = 0x80000000
ES_SYSTEM_REQUIRED = 0x00000001
ES_DISPLAY_REQUIRED = 0x00000002
ES_AWAYMODE_REQUIRED = 0x00000040


class _SYSTEM_POWER_STATUS(ctypes.Structure):
    _fields_ = [
        ("ACLineStatus", ctypes.c_byte),
        ("BatteryFlag", ctypes.c_byte),
        ("BatteryLifePercent", ctypes.c_byte),
        ("SystemStatusFlag", ctypes.c_byte),
        ("BatteryLifeTime", ctypes.c_ulong),
        ("BatteryFullLifeTime", ctypes.c_ulong),
    ]


def normalize_mac(mac):
    """Return uppercase colon-separated MAC (AA:BB:CC:DD:EE:FF) or raise ValueError."""
    raw = re.sub(r"[^0-9A-Fa-f]", "", (mac or "").strip())
    if not _MAC_RE.match(raw):
        raise ValueError("Invalid MAC address")
    raw = raw.upper()
    return ":".join(raw[i:i + 2] for i in range(0, 12, 2))


def send_wol(mac, broadcast="255.255.255.255", port=9):
    """Send a Wake-on-LAN / WoWLAN Magic Packet (6x 0xFF + 16x MAC) over UDP."""
    norm = normalize_mac(mac)
    mac_bytes = bytes.fromhex(norm.replace(":", ""))
    packet = b"\xff" * 6 + mac_bytes * 16

    targets = [broadcast] if broadcast else ["255.255.255.255"]
    if "255.255.255.255" not in targets:
        targets.append("255.255.255.255")

    sent = 0
    for target in targets:
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
                s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
                s.sendto(packet, (target, int(port)))
                sent += 1
        except OSError:
            pass
    if not sent:
        raise OSError("Failed to send Magic Packet")
    return norm


def local_macs():
    """Return a list of active local network adapter MAC addresses on Windows."""
    macs = []
    try:
        out = subprocess.check_output(
            ["getmac", "/FO", "CSV", "/NH"],
            text=True, stderr=subprocess.DEVNULL, creationflags=0x08000000, timeout=3,
        )
        for line in out.splitlines():
            parts = [p.strip().strip('"') for p in line.split(",")]
            if not parts:
                continue
            cand = parts[0]
            try:
                norm = normalize_mac(cand)
                if norm not in macs and norm != "00:00:00:00:00:00":
                    macs.append(norm)
            except ValueError:
                pass
    except Exception:
        pass
    if not macs:
        import uuid
        node = uuid.getnode()
        raw = f"{node:012X}"
        macs.append(":".join(raw[i:i + 2] for i in range(0, 12, 2)))
    return macs


def power_status():
    """Return AC/battery info for this Windows PC."""
    st = _SYSTEM_POWER_STATUS()
    try:
        if ctypes.windll.kernel32.GetSystemPowerStatus(ctypes.byref(st)):
            ac = True if st.ACLineStatus == 1 else (False if st.ACLineStatus == 0 else None)
            pct = None if st.BatteryLifePercent == 255 else int(st.BatteryLifePercent)
            return {"ac": ac, "battery": pct}
    except Exception:
        pass
    return {"ac": None, "battery": None}


class _KEYBDINPUT(ctypes.Structure):
    _fields_ = [
        ("wVk", ctypes.c_ushort),
        ("wScan", ctypes.c_ushort),
        ("dwFlags", ctypes.c_ulong),
        ("time", ctypes.c_ulong),
        ("dwExtraInfo", ctypes.c_size_t),
    ]


class _MOUSEINPUT(ctypes.Structure):
    _fields_ = [
        ("dx", ctypes.c_long),
        ("dy", ctypes.c_long),
        ("mouseData", ctypes.c_ulong),
        ("dwFlags", ctypes.c_ulong),
        ("time", ctypes.c_ulong),
        ("dwExtraInfo", ctypes.c_size_t),
    ]


class _INPUT_UNION(ctypes.Union):
    _fields_ = [("mi", _MOUSEINPUT), ("ki", _KEYBDINPUT)]


class _INPUT(ctypes.Structure):
    _fields_ = [("type", ctypes.c_ulong), ("u", _INPUT_UNION)]


# PowerCreateRequest / PowerSetRequest (required on Windows 10/11 Modern Standby S0)
POWER_REQUEST_DISPLAY_REQUIRED = 0
POWER_REQUEST_SYSTEM_REQUIRED = 1
POWER_REQUEST_EXECUTION_REQUIRED = 3


class _REASON_CONTEXT(ctypes.Structure):
    _fields_ = [
        ("Version", ctypes.c_ulong),
        ("Flags", ctypes.c_ulong),
        ("SimpleReasonString", ctypes.c_wchar_p),
    ]


_power_req_handle = None


def _get_power_req():
    global _power_req_handle
    if _power_req_handle is None:
        try:
            ctx = _REASON_CONTEXT(0, 0x00000001, "Framio Connect Remote Standby")
            k32 = ctypes.windll.kernel32
            k32.PowerCreateRequest.restype = ctypes.c_void_p
            h = k32.PowerCreateRequest(ctypes.byref(ctx))
            if h and h != ctypes.c_void_p(-1).value:
                _power_req_handle = h
        except Exception:
            pass
    return _power_req_handle


def wake_display():
    """Wake the display from Remote Standby / Modern Standby using PowerSetRequest + SendInput."""
    try:
        k32 = ctypes.windll.kernel32
        u32 = ctypes.windll.user32
        h = _get_power_req()
        if h:
            k32.PowerSetRequest(ctypes.c_void_p(h), POWER_REQUEST_DISPLAY_REQUIRED)
            k32.PowerSetRequest(ctypes.c_void_p(h), POWER_REQUEST_SYSTEM_REQUIRED)
        k32.SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED)
        # Real SendInput keyboard tap (VK_F15 = 0x7E, harmless) + mouse move reliably wakes Windows 10/11 display
        inputs = (_INPUT * 3)()
        inputs[0].type = 1  # INPUT_KEYBOARD
        inputs[0].u.ki = _KEYBDINPUT(0x7E, 0, 0, 0, 0)
        inputs[1].type = 1  # INPUT_KEYBOARD keyup
        inputs[1].u.ki = _KEYBDINPUT(0x7E, 0, 2, 0, 0)
        inputs[2].type = 0  # INPUT_MOUSE move
        inputs[2].u.mi = _MOUSEINPUT(1, 0, 0, 0x0001, 0, 0)
        u32.SendInput(3, ctypes.byref(inputs), ctypes.sizeof(_INPUT))
    except Exception:
        pass


def remote_standby(delay=0.5):
    """Turn off the display while preventing Modern Standby from suspending Framio Connect."""
    def _do():
        time.sleep(delay)
        try:
            k32 = ctypes.windll.kernel32
            h = _get_power_req()
            if h:
                k32.PowerClearRequest(ctypes.c_void_p(h), POWER_REQUEST_DISPLAY_REQUIRED)
                k32.PowerSetRequest(ctypes.c_void_p(h), POWER_REQUEST_SYSTEM_REQUIRED)
                k32.PowerSetRequest(ctypes.c_void_p(h), POWER_REQUEST_EXECUTION_REQUIRED)
            k32.SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED)
            ctypes.windll.user32.PostMessageW(0xFFFF, 0x0112, 0xF170, 2)
        except Exception:
            pass
    threading.Thread(target=_do, daemon=True).start()


def keep_awake(on):
    """Prevent idle sleep while a remote mobile session is active."""
    try:
        k32 = ctypes.windll.kernel32
        if on:
            k32.SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED)
        else:
            k32.SetThreadExecutionState(ES_CONTINUOUS)
    except Exception:
        pass


def lock_pc():
    """Lock the Windows workstation."""
    ctypes.windll.user32.LockWorkStation()


def sleep_pc(delay=1.5):
    """Put the PC into Sleep (Modern Standby / S3) after a short delay so HTTP replies flush."""
    def _do():
        time.sleep(delay)
        try:
            ctypes.windll.powrprof.SetSuspendState(False, False, False)
        except Exception:
            pass
    threading.Thread(target=_do, daemon=True).start()


def shutdown_pc(delay=3):
    """Shut down Windows after `delay` seconds."""
    subprocess.Popen(
        ["shutdown", "/s", "/t", str(int(delay))],
        creationflags=0x08000000,
    )


def restart_pc(delay=3):
    """Restart Windows after `delay` seconds."""
    subprocess.Popen(
        ["shutdown", "/r", "/t", str(int(delay))],
        creationflags=0x08000000,
    )


def _tap_vk(vk, mods=()):
    """Send a key press + release with optional modifier VKs via SendInput."""
    u32 = ctypes.windll.user32
    seq = []
    for m in mods:
        seq.append((m, 0))
    seq.append((vk, 0))
    seq.append((vk, 2))
    for m in reversed(mods):
        seq.append((m, 2))
    arr = (_INPUT * len(seq))()
    for i, (code, flags) in enumerate(seq):
        arr[i].type = 1
        arr[i].u.ki = _KEYBDINPUT(code, 0, flags, 0, 0)
    u32.SendInput(len(seq), ctypes.byref(arr), ctypes.sizeof(_INPUT))


def run_macro(name):
    """Execute a built-in Stream Deck / media / system macro."""
    macros = {
        "vol_up": (0xAF, ()),          # VK_VOLUME_UP
        "vol_down": (0xAE, ()),        # VK_VOLUME_DOWN
        "vol_mute": (0xAD, ()),        # VK_VOLUME_MUTE
        "media_play": (0xB3, ()),      # VK_MEDIA_PLAY_PAUSE
        "media_next": (0xB0, ()),      # VK_MEDIA_NEXT_TRACK
        "media_prev": (0xB1, ()),      # VK_MEDIA_PREV_TRACK
        "desktop": (0x44, (0x5B,)),    # Win + D
        "alt_tab": (0x09, (0x12,)),    # Alt + Tab
        "taskmgr": (0x1B, (0x11, 0x10)),  # Ctrl + Shift + Esc
        "copy": (0x43, (0x11,)),       # Ctrl + C
        "paste": (0x56, (0x11,)),      # Ctrl + V
        "enter": (0x0D, ()),           # Enter
        "backspace": (0x08, ()),       # Backspace
    }
    if name in macros:
        vk, mods = macros[name]
        _tap_vk(vk, mods)
        return True
    return False
