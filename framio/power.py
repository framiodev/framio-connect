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


def wake_display():
    """Wake the display from Remote Standby / Modern Standby and keep it active."""
    try:
        k32 = ctypes.windll.kernel32
        u32 = ctypes.windll.user32
        k32.SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED)
        # Turn monitor on (WM_SYSCOMMAND = 0x0112, SC_MONITORPOWER = 0xF170, -1 = on)
        u32.PostMessageW(0xFFFF, 0x0112, 0xF170, -1)
        # Nudge input subsystem so the display turns on reliably
        u32.mouse_event(0x0001, 1, 0, 0, 0)
        u32.mouse_event(0x0001, -1, 0, 0, 0)
    except Exception:
        pass


def remote_standby(delay=0.5):
    """Turn off the display while keeping the PC online for instant remote wake."""
    def _do():
        time.sleep(delay)
        try:
            # Keep system awake (no sleep suspend) while turning monitor off
            ctypes.windll.kernel32.SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED)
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
