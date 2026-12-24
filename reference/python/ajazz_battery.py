#!/usr/bin/env python3
"""
Ajazz Battery - macOS menu bar app for the Ajazz AJ179 V2 MAX.

Read-only: it only listens to the mouse and never sends it anything.

Devices:
  Bluetooth      name contains "AJ179"; standard battery service (0x180F)
  2.4GHz dongle  VID 0x249A  PID 0x5C2F  ("Wireless-Receiver")
  Mouse on USB-C VID 0x248A  PID 0x5D2E  ("AJAZZ AJ179 V2 MAX", wired mode)
Both have a vendor interface (usage page 1 / usage 0, 32-byte reports).

Protocol (worked out from the dongle's own reports):
  c0 <link> <pct> <flag> ...
      link: 1 = mouse on the wireless link, 0 = asleep or switched to wired
      pct:  battery 0-100 (a fixed 100 while charging)
      flag: 1 = charging, 0 = not charging
  c2 <s?> <dpi/50> ...   DPI change: DPI = byte2 * 50, stage = byte1 >> 4

Quirks handled:
  - While charging the mouse reports 100%, so only a charging icon is shown.
  - Right after unplugging, the first report can still say 100% before the
    mouse re-measures, so that one report is ignored.
  - Wired mode is detected by the mouse appearing on USB.
  - "Full" isn't signalled over the dongle, so the app reminds you after
    CHARGE_REMINDER_HOURS. Reports from the mouse over the cable are logged
    (tagged "wired") and used if they carry a real level or a "done" status.

The menu bar icon is a circular battery ring with an SF Symbol inside, drawn
as a template image so it follows light/dark mode like the system icons.

All raw reports are logged to ~/.ajazz_battery.log.

Setup:  python3 -m pip install hidapi rumps pyobjc-framework-CoreBluetooth
Run:    python3 ajazz_battery.py
"""
import json
import os
import threading
import time

import hid
import rumps

DONGLE = (0x249A, 0x5C2F)
WIRED = (0x248A, 0x5D2E)
BT_NAME = "AJ179"            # Bluetooth device name to match
STATE_FILE = os.path.expanduser("~/.ajazz_battery.json")
LOG_FILE = os.path.expanduser("~/.ajazz_battery.log")
LOG_MAX_BYTES = 1_000_000
LOW_BATTERY = 20             # percent; notify once at or below this
CHARGE_REMINDER_HOURS = 2.0  # notify "probably full" after this long charging;
                             # adjust once you know your mouse's real charge time


# ---------------------------------------------------------------- helpers

def load_state():
    try:
        with open(STATE_FILE) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def save_state(state):
    try:
        with open(STATE_FILE, "w") as f:
            json.dump(state, f)
    except OSError:
        pass


def log_report(source, data):
    """Append a raw report to the log so unknown signals can be found later."""
    try:
        if os.path.exists(LOG_FILE) and os.path.getsize(LOG_FILE) > LOG_MAX_BYTES:
            os.replace(LOG_FILE, LOG_FILE + ".old")
        with open(LOG_FILE, "a") as f:
            stamp = time.strftime("%Y-%m-%d %H:%M:%S")
            f.write(f"{stamp}  {source:6s} {' '.join(f'{b:02x}' for b in data[:8])}\n")
    except OSError:
        pass


def age_text(ts):
    if not ts:
        return "never"
    mins = int((time.time() - ts) / 60)
    if mins < 1:
        return "just now"
    if mins < 60:
        return f"{mins} min ago"
    hours = mins // 60
    if hours < 48:
        return f"{hours} h ago"
    return f"{hours // 24} days ago"


def duration_text(ts):
    mins = int((time.time() - ts) / 60)
    if mins < 60:
        return f"{mins} min"
    return f"{mins // 60} h {mins % 60} min"


# ---------------------------------------------------------------- icon

class MenuBarIcon:
    """Draws a circular battery ring (like Apple's Batteries widget) with an
    SF Symbol in the middle: a mouse normally, a bolt while charging.
    It is a template image, so it follows light/dark mode like system icons."""

    SIZE = 18.0   # points; standard menu bar icon height
    LINE = 2.0    # ring thickness

    def __init__(self):
        self.ok = False
        try:
            import AppKit
            self.AppKit = AppKit
            self.ok = hasattr(AppKit.NSImage,
                              "imageWithSystemSymbolName_accessibilityDescription_")
        except ImportError:
            pass
        self.cache = {}

    def symbol(self, name, size):
        AK = self.AppKit
        img = AK.NSImage.imageWithSystemSymbolName_accessibilityDescription_(name, name)
        if img is None:
            return None
        try:
            cfg = AK.NSImageSymbolConfiguration.configurationWithPointSize_weight_(
                size, AK.NSFontWeightSemibold)
            img = img.imageWithSymbolConfiguration_(cfg) or img
        except Exception:
            pass
        return img

    def ring(self, pct, glyph):
        """pct: 0-100 for the filled arc, or None for an empty ring."""
        key = (pct, glyph)
        if key in self.cache:
            return self.cache[key]
        AK = self.AppKit
        size, line = self.SIZE, self.LINE
        inner = self.symbol(glyph, 8.0)
        round_cap = getattr(AK, "NSLineCapStyleRound",
                            getattr(AK, "NSRoundLineCapStyle", 1))

        def draw(rect):
            c = size / 2.0
            r = c - line / 2.0 - 0.5
            black = AK.NSColor.blackColor()
            # Track: faint full circle.
            track = AK.NSBezierPath.bezierPathWithOvalInRect_(
                ((c - r, c - r), (2 * r, 2 * r)))
            track.setLineWidth_(line)
            black.colorWithAlphaComponent_(0.3).setStroke()
            track.stroke()
            # Level: solid arc clockwise from the top.
            if pct is not None and pct > 0:
                if pct >= 100:
                    arc = AK.NSBezierPath.bezierPathWithOvalInRect_(
                        ((c - r, c - r), (2 * r, 2 * r)))
                else:
                    arc = AK.NSBezierPath.bezierPath()
                    arc.appendBezierPathWithArcWithCenter_radius_startAngle_endAngle_clockwise_(
                        (c, c), r, 90.0, 90.0 - 360.0 * pct / 100.0, True)
                arc.setLineWidth_(line)
                arc.setLineCapStyle_(round_cap)
                black.setStroke()
                arc.stroke()
            # Glyph in the middle.
            if inner is not None:
                w, h = inner.size().width, inner.size().height
                inner.drawInRect_fromRect_operation_fraction_(
                    ((c - w / 2.0, c - h / 2.0), (w, h)), AK.NSZeroRect,
                    AK.NSCompositingOperationSourceOver, 1.0)
            return True

        img = AK.NSImage.imageWithSize_flipped_drawingHandler_((size, size), False, draw)
        img.setTemplate_(True)
        self.cache[key] = img
        return img

    def apply(self, app, pct, glyph, text):
        """Set icon + text on the status item. Returns False if not possible."""
        if not self.ok:
            return False
        try:
            button = app._nsapp.nsstatusitem.button()
            img = self.ring(pct, glyph)
            button.setImage_(img)
            button.setImagePosition_(self.AppKit.NSImageLeft)
            button.setTitle_(f" {text}" if text else "")
            return True
        except Exception:
            return False

# ---------------------------------------------------------------- HID readers

class Reader(threading.Thread):
    """Background thread: opens a vendor interface and passes reports on."""

    def __init__(self, app, ids, source):
        super().__init__(daemon=True)
        self.app, self.ids, self.source = app, ids, source

    def open_device(self):
        for d in hid.enumerate(*self.ids):
            if d["usage_page"] == 0x0001 and d["usage"] == 0x00:
                dev = hid.device()
                dev.open_path(d["path"])
                self.app.set_device_info(self.source, d.get("product_string") or "",
                                         d["vendor_id"], d["product_id"])
                return dev
        return None

    def run(self):
        while True:
            dev = None
            try:
                dev = self.open_device()
                if dev is None:
                    self.app.set_present(self.source, False)
                    time.sleep(3)
                    continue
                self.app.set_present(self.source, True)
                while True:
                    data = dev.read(64, 1000)
                    if data:
                        log_report(self.source, data)
                        self.app.handle(self.source, data)
            except (OSError, IOError, ValueError):
                # Unplugged or read failed: retry shortly.
                self.app.set_present(self.source, False)
                time.sleep(3)
            finally:
                if dev is not None:
                    try:
                        dev.close()
                    except Exception:
                        pass


# ---------------------------------------------------------------- Bluetooth

try:
    import objc
    from Foundation import NSObject
    import CoreBluetooth as CB
    HAVE_BT = True
except ImportError:  # pyobjc-framework-CoreBluetooth not installed
    HAVE_BT = False

if HAVE_BT:
    BATTERY_SERVICE = CB.CBUUID.UUIDWithString_("180F")
    BATTERY_LEVEL = CB.CBUUID.UUIDWithString_("2A19")
    POWERED_ON = getattr(CB, "CBManagerStatePoweredOn", 5)
    DEVICE_INFO = CB.CBUUID.UUIDWithString_("180A")
    PNP_ID = CB.CBUUID.UUIDWithString_("2A50")

    class AjazzBTWatcher(NSObject):
        """Reads the standard Bluetooth battery service from the mouse when it
        is connected in Bluetooth mode. Runs on the main thread's run loop."""

        def initWithApp_(self, app):
            self = objc.super(AjazzBTWatcher, self).init()
            if self is None:
                return None
            self.app = app
            self.peripheral = None
            self.manager = CB.CBCentralManager.alloc().initWithDelegate_queue_(self, None)
            return self

        def poll(self):
            """Look for the mouse if we aren't connected to it (called by a timer)."""
            if self.peripheral is not None or self.manager.state() != POWERED_ON:
                return
            for p in self.manager.retrieveConnectedPeripheralsWithServices_([BATTERY_SERVICE]):
                if BT_NAME in (p.name() or ""):
                    self.peripheral = p
                    self.app.set_device_info("bluetooth", p.name() or "", None, None)
                    p.setDelegate_(self)
                    self.manager.connectPeripheral_options_(p, None)
                    return

        def drop(self):
            self.peripheral = None
            self.app.set_bt(None)
            self.app.forget_device("bluetooth")

        # central manager
        def centralManagerDidUpdateState_(self, central):
            if central.state() == POWERED_ON:
                self.poll()
            else:
                self.drop()

        def centralManager_didConnectPeripheral_(self, central, p):
            p.discoverServices_([BATTERY_SERVICE, DEVICE_INFO])

        def centralManager_didFailToConnectPeripheral_error_(self, central, p, error):
            self.drop()

        def centralManager_didDisconnectPeripheral_error_(self, central, p, error):
            self.drop()

        # peripheral
        def peripheral_didDiscoverServices_(self, p, error):
            for s in p.services() or []:
                if s.UUID().isEqual_(BATTERY_SERVICE):
                    p.discoverCharacteristics_forService_([BATTERY_LEVEL], s)
                elif s.UUID().isEqual_(DEVICE_INFO):
                    p.discoverCharacteristics_forService_([PNP_ID], s)

        def peripheral_didDiscoverCharacteristicsForService_error_(self, p, s, error):
            for c in s.characteristics() or []:
                if c.UUID().isEqual_(BATTERY_LEVEL):
                    p.readValueForCharacteristic_(c)
                    p.setNotifyValue_forCharacteristic_(True, c)
                elif c.UUID().isEqual_(PNP_ID):
                    p.readValueForCharacteristic_(c)

        def peripheral_didUpdateValueForCharacteristic_error_(self, p, c, error):
            if error is not None or c.value() is None:
                return
            data = bytes(c.value())
            if c.UUID().isEqual_(PNP_ID) and len(data) >= 5:
                # PnP ID: source (1 byte), vendor ID, product ID (little-endian)
                vid = data[1] | (data[2] << 8)
                pid = data[3] | (data[4] << 8)
                self.app.set_device_info("bluetooth", p.name() or "", vid, pid)
            elif c.UUID().isEqual_(BATTERY_LEVEL) and data and data[0] <= 100:
                self.app.set_bt(data[0])


# ---------------------------------------------------------------- app

class AjazzBatteryApp(rumps.App):
    def __init__(self):
        super().__init__("Ajazz Battery", title="Mouse", quit_button="Quit")
        self.state = load_state()
        self.state["charging"] = self.state.get("charging", False)
        self.present = {"dongle": False, "wired": False}
        self.link = None
        self.bt_pct = None  # live Bluetooth level, None when not on Bluetooth
        self.devices = {}   # source -> (name, vid, pid) while connected
        self.lock = threading.Lock()
        self.icon_drawer = MenuBarIcon()

        self.name_item = rumps.MenuItem("Mouse: unknown")
        self.id_item = rumps.MenuItem("ID: unknown")
        self.status_item = rumps.MenuItem("Battery: unknown")
        self.updated_item = rumps.MenuItem("Updated: never")
        self.dpi_item = rumps.MenuItem("DPI: unknown")
        self.mouse_item = rumps.MenuItem("Connection: unknown")
        self.dongle_item = rumps.MenuItem("Dongle: searching…")
        self.menu = [self.name_item, self.id_item, None,
                     self.status_item, self.updated_item, self.dpi_item,
                     None, self.mouse_item, self.dongle_item, None]

        Reader(self, DONGLE, "dongle").start()
        Reader(self, WIRED, "wired").start()
        self.bt = AjazzBTWatcher.alloc().initWithApp_(self) if HAVE_BT else None

    # ---- called from reader threads

    def set_present(self, source, value):
        with self.lock:
            if not value:
                self.devices.pop(source, None)
            changed = self.present[source] != value
            self.present[source] = value
            if source == "wired" and changed:
                s = self.state
                if value:
                    # On the cable to the Mac = charging.
                    if not s.get("charging"):
                        s.update(charging=True, charge_start=time.time(), reminded=False, pct=None)
                    s["wired_pct"] = None
                else:
                    # Unplugged: wait for a real wireless reading.
                    s.update(charging=False, skip_stale_100=True)
                save_state(s)

    def handle(self, source, data):
        if len(data) >= 4 and data[0] == 0xC0:
            link, pct, flag = data[1], data[2], data[3]
            if source == "dongle":
                with self.lock:
                    self.link = link == 1
                if link == 1 and 0 <= pct <= 100:
                    self.set_battery(pct, flag)
            elif 0 <= pct <= 100:
                self.set_wired_battery(pct, flag)
        elif len(data) >= 3 and data[0] == 0xC2:
            with self.lock:
                self.state.update(dpi=data[2] * 50, dpi_stage=(data[1] >> 4) + 1)
                save_state(self.state)

    def set_device_info(self, source, name, vid, pid):
        """Remember what each connection reports. vid/pid None = keep old."""
        with self.lock:
            old = self.devices.get(source, ("", None, None))
            self.devices[source] = (name or old[0],
                                    vid if vid is not None else old[1],
                                    pid if pid is not None else old[2])
            if source in ("wired", "bluetooth") and name:
                key = "name_" + source
                if self.state.get(key) != name:
                    self.state[key] = name
                    save_state(self.state)

    def forget_device(self, source):
        with self.lock:
            self.devices.pop(source, None)

    def set_bt(self, pct):
        """Bluetooth level (main thread). None = mouse not on Bluetooth."""
        notes = []
        with self.lock:
            changed = pct != self.bt_pct
            self.bt_pct = pct
            if pct is not None and changed:
                s = self.state
                s.update(pct=pct, ts=time.time(), skip_stale_100=False)
                if not self.present["wired"]:
                    s["charging"] = False
                notes += self.low_battery_check(s, pct)
                save_state(s)
        for n in notes:
            self.notify(*n)

    def set_battery(self, pct, flag):
        notes = []
        with self.lock:
            s = self.state
            was_charging = s.get("charging", False)
            now = time.time()
            if flag == 1:
                if not was_charging:
                    s.update(charge_start=now, reminded=False, pct=None)
                s["charging"] = True
            elif flag == 0:
                s["charging"] = False
                if was_charging:
                    s["skip_stale_100"] = True
                if pct == 100 and s.get("skip_stale_100"):
                    s["skip_stale_100"] = False  # leftover 100% after unplugging
                else:
                    s["skip_stale_100"] = False
                    s["pct"] = pct
                    notes += self.low_battery_check(s, pct)
            else:
                notes += self.full_note(s, f"The mouse sent a new status ({flag:#04x}).")
            s["ts"] = now
            save_state(s)
        for n in notes:
            self.notify(*n)

    def set_wired_battery(self, pct, flag):
        """Reports from the mouse itself over USB-C (format assumed same)."""
        notes = []
        with self.lock:
            s = self.state
            if flag == 1 and pct < 100:
                s["wired_pct"] = pct  # a real level while charging
            elif flag == 0 and pct >= 99:
                s["wired_pct"] = 100
                notes += self.full_note(s, "Your Ajazz mouse is at 100%. You can unplug it.")
            elif flag not in (0, 1):
                notes += self.full_note(s, f"The mouse sent a new status ({flag:#04x}).")
            s["ts"] = time.time()
            save_state(s)
        for n in notes:
            self.notify(*n)

    # ---- notification rules (call with lock held)

    def low_battery_check(self, s, pct):
        if pct > LOW_BATTERY:
            s["warned"] = False
            return []
        if s.get("warned"):
            return []
        s["warned"] = True
        return [(f"Mouse battery low: {pct}%", "Time to charge your Ajazz mouse.")]

    def full_note(self, s, message):
        if s.get("reminded"):
            return []
        s["reminded"] = True
        return [("Mouse fully charged", message)]

    def notify(self, title, message):
        try:
            rumps.notification("Ajazz Battery", title, message)
        except Exception:
            pass  # notifications need an app bundle; the menu bar still updates

    # ---- UI (main thread)

    @rumps.timer(2)
    def refresh(self, _):
        note = None
        with self.lock:
            s = self.state
            if (s.get("charging") and s.get("charge_start") and not s.get("reminded")
                    and time.time() - s["charge_start"] >= CHARGE_REMINDER_HOURS * 3600):
                s["reminded"] = True
                save_state(s)
                note = ("Mouse probably fully charged",
                        f"It has been charging for {duration_text(s['charge_start'])}.")
            s = dict(s)
            present, link, bt_pct = dict(self.present), self.link, self.bt_pct
            devices = dict(self.devices)
        if self.bt is not None:
            self.bt.poll()
        if note:
            self.notify(*note)

        wired = present["wired"]
        on_bt = bt_pct is not None and not wired
        if on_bt:
            s["charging"], s["skip_stale_100"] = False, False
        pct = bt_pct if on_bt else s.get("pct")
        wired_pct = s.get("wired_pct")

        # Icon + text
        if s.get("charging"):
            level = wired_pct if wired and wired_pct else None
            # No real level while charging: draw a solid ring with the bolt.
            ring, glyph = (level if level else 100), "bolt.fill"
            text = f"{level}%" if level else ""
        elif pct is None or s.get("skip_stale_100"):
            ring, glyph, text = None, "computermouse.fill", "–"
        else:
            ring, glyph, text = pct, "computermouse.fill", f"{pct}%"
        if not self.icon_drawer.apply(self, ring, glyph, text):
            self.title = f"Mouse {text}".strip()  # plain-text fallback

        # Menu lines
        if s.get("charging"):
            since = (f" for {duration_text(s['charge_start'])}"
                     if s.get("charge_start") else "")
            level = f", {wired_pct}%" if wired and wired_pct else ""
            self.status_item.title = f"Battery: charging{since}{level}"
        elif pct is None or s.get("skip_stale_100"):
            self.status_item.title = "Battery: waiting for a reading"
        else:
            self.status_item.title = f"Battery: {pct}%"
        self.updated_item.title = f"Updated: {age_text(s.get('ts'))}"
        if s.get("dpi"):
            self.dpi_item.title = f"DPI: {s['dpi']} (stage {s.get('dpi_stage', '?')})"

        if on_bt:
            conn = "Connection: Bluetooth"
        elif wired:
            conn = "Connection: wired (USB-C)" + (", charging" if s.get("charging") else "")
        elif link is True:
            conn = "Connection: wireless (2.4GHz)"
        elif link is False:
            conn = "Connection: wireless, mouse asleep"
        else:
            conn = "Connection: waiting for the mouse"
        self.mouse_item.title = conn
        self.dongle_item.title = ("Dongle: connected" if present["dongle"]
                                  else "Dongle: not found")

        # Name + ID of the connection in use
        def fmt_id(vid, pid):
            return f"{vid:04X}:{pid:04X}" if vid is not None and pid is not None else "—"
        remembered = s.get("name_wired") or s.get("name_bluetooth")
        if on_bt and "bluetooth" in devices:
            name, vid, pid = devices["bluetooth"]
            self.name_item.title = name or remembered or "Bluetooth mouse"
            self.id_item.title = f"ID {fmt_id(vid, pid)} · Bluetooth"
        elif wired and "wired" in devices:
            name, vid, pid = devices["wired"]
            self.name_item.title = name or remembered or "USB mouse"
            self.id_item.title = f"ID {fmt_id(vid, pid)} · USB-C"
        elif "dongle" in devices:
            name, vid, pid = devices["dongle"]
            self.name_item.title = remembered or name or "Wireless-Receiver"
            self.id_item.title = f"ID {fmt_id(vid, pid)} · via 2.4GHz receiver"
        else:
            self.name_item.title = remembered or "Mouse: not connected"
            self.id_item.title = "ID —"


if __name__ == "__main__":
    AjazzBatteryApp().run()
