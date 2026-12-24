#!/usr/bin/env python3
"""
Periphy probe - find out how macOS sees your devices and where battery lives.
READ ONLY: it never sends anything to a device.

Setup:
  python3 -m pip install hidapi pyobjc-framework-GameController

Commands:
  python3 periphy_probe.py list
      All USB devices, every HID interface (IDs + usage), and game
      controllers macOS recognizes, with their battery if macOS knows it.

  python3 periphy_probe.py gc [seconds]
      Watch game controllers through Apple's GameController framework and
      print battery level and charging state as they change (default 60 s).

  python3 periphy_probe.py listen VID:PID [seconds]
      Record one device's reports (default 90 s) from its gamepad and vendor
      interfaces only. Never opens keyboard (1/6), mouse (1/2) or media-key
      (page 0x0C) interfaces. Ends with a per-byte summary that shows which
      bytes changed, so the battery and charging bytes stand out.
      Example: python3 periphy_probe.py listen 0x249A:0x5C2F 120
"""
import subprocess
import sys
import threading
import time

SKIP = {(0x01, 0x02), (0x01, 0x06)}  # mouse, keyboard
SKIP_PAGES = {0x0C}                   # consumer / media keys
PAGE_NAMES = {0x01: "Generic Desktop", 0x0C: "Consumer", 0x0D: "Digitizer"}
USAGE_NAMES = {(0x01, 0x00): "undefined/vendor", (0x01, 0x02): "mouse",
               (0x01, 0x04): "joystick", (0x01, 0x05): "gamepad",
               (0x01, 0x06): "keyboard", (0x01, 0x80): "system control",
               (0x0C, 0x01): "media keys"}


def usage_text(page, usage):
    if page >= 0xFF00:
        return f"vendor page 0x{page:04X}"
    return USAGE_NAMES.get((page, usage), f"page 0x{page:02X} usage 0x{usage:02X}")


def parse_ids(text):
    vid, pid = text.split(":")
    return int(vid, 16), int(pid, 16)


# ---------------------------------------------------------------- list

def cmd_list():
    print("=== USB devices (including ones macOS has no driver for) ===")
    try:
        out = subprocess.run(["ioreg", "-p", "IOUSB", "-w0", "-l"],
                             capture_output=True, text=True, timeout=20).stdout
        name = vid = pid = None
        for line in out.splitlines():
            line = line.strip().lstrip("| ").strip()
            if line.startswith("+-o "):
                if name and name != "Root":
                    print(f"  {name}  {vid}:{pid}")
                name = line[4:].split("@")[0].split("  <")[0].strip()
                vid = pid = "?"
            elif '"idVendor" =' in line:
                vid = f"0x{int(line.split('=')[1]):04X}"
            elif '"idProduct" =' in line:
                pid = f"0x{int(line.split('=')[1]):04X}"
        if name and name != "Root":
            print(f"  {name}  {vid}:{pid}")
    except Exception as e:
        print(f"  (could not list USB devices: {e})")

    print("\n=== HID interfaces ===")
    try:
        import hid
        devs = [d for d in hid.enumerate() if d["vendor_id"]]
        devs.sort(key=lambda d: (d["vendor_id"], d["product_id"], d["usage_page"], d["usage"]))
        last = None
        for d in devs:
            key = (d["vendor_id"], d["product_id"])
            if key != last:
                print(f"  {d['product_string'] or '(no name)'!r}  "
                      f"0x{key[0]:04X}:0x{key[1]:04X}  maker={d['manufacturer_string']!r}")
                last = key
            print(f"      - {usage_text(d['usage_page'], d['usage'])}"
                  f"  (page 0x{d['usage_page']:02X}, usage 0x{d['usage']:02X})")
    except ImportError:
        print("  hidapi missing: python3 -m pip install hidapi")

    print("\n=== Game controllers macOS recognizes ===")
    show_controllers(once=True)


# ---------------------------------------------------------------- GameController

def show_controllers(once=False, seconds=60):
    try:
        from Foundation import NSRunLoop, NSDate
        import GameController as GC
    except ImportError:
        print("  pyobjc-framework-GameController missing: "
              "python3 -m pip install pyobjc-framework-GameController")
        return
    try:
        GC.GCController.setShouldMonitorBackgroundEvents_(True)
    except Exception:
        pass
    states = {-1: "unknown", 0: "on battery", 1: "charging", 2: "full"}
    loop = NSRunLoop.currentRunLoop()

    def spin(t):
        loop.runUntilDate_(NSDate.dateWithTimeIntervalSinceNow_(t))

    def snapshot():
        rows = []
        for c in GC.GCController.controllers() or []:
            b = c.battery() if hasattr(c, "battery") else None
            if b is not None:
                lvl = f"{round(b.batteryLevel() * 100)}%"
                st = states.get(b.batteryState(), str(b.batteryState()))
            else:
                lvl, st = "no battery info", "-"
            rows.append((c.vendorName() or "(no name)", c.productCategory() or "?", lvl, st))
        return rows

    spin(2.0)  # let macOS announce already-connected controllers
    if once:
        rows = snapshot()
        if not rows:
            print("  None. (In dongle or wired mode, macOS may not support the "
                  "controller's current mode; try another mode.)")
        for name, cat, lvl, st in rows:
            print(f"  {name}  [{cat}]  battery: {lvl}  {st}")
        return

    print(f"Watching game controllers for {seconds}s...")
    last = None
    end = time.time() + seconds
    while time.time() < end:
        rows = snapshot()
        if rows != last:
            stamp = time.strftime("%H:%M:%S")
            if not rows:
                print(f"[{stamp}] no controllers")
            for name, cat, lvl, st in rows:
                print(f"[{stamp}] {name}  [{cat}]  battery: {lvl}  {st}")
            last = rows
        spin(1.0)
    print("Done.")


# ---------------------------------------------------------------- listen

class Recorder:
    def __init__(self):
        self.lock = threading.Lock()
        self.stats = {}   # (label, first byte) -> {"n", "len", "values": [set per byte], "first"}
        self.last_printed = {}
        self.last_print_time = {}

    def add(self, label, data):
        key = (label, data[0] if data else None)
        now = time.time()
        with self.lock:
            st = self.stats.setdefault(key, {"n": 0, "len": len(data),
                                            "values": [set() for _ in data], "first": now,
                                            "last": list(data), "changed_at": [now] * len(data)})
            st["n"] += 1
            for i, b in enumerate(data[:len(st["values"])]):
                st["values"][i].add(b)
                old = st["last"][i]
                if b != old:
                    # Only report bytes that had been steady for 5 s: counters, sticks
                    # and sensors change all the time and are skipped automatically.
                    if now - st["changed_at"][i] > 5 and now - st["first"] > 3:
                        print(f"[{time.strftime('%H:%M:%S')}] {label} 0x{key[1]:02x}  "
                              f"byte {i}: {old:02x} -> {b:02x}   "
                              f"(report: {' '.join(f'{x:02x}' for x in data[:16])} ...)")
                    st["last"][i] = b
                    st["changed_at"][i] = now
            if st["n"] == 1:
                print(f"[{time.strftime('%H:%M:%S')}] first report on {label}: "
                      f"{' '.join(f'{x:02x}' for x in data[:32])}")

    def summary(self):
        print("\n=== Summary: bytes that changed (value range seen) ===")
        print("(bytes with hundreds of values are counters, sticks or sensors)")
        for (label, first), st in sorted(self.stats.items(), key=lambda x: str(x[0])):
            head = f"0x{first:02x}" if first is not None else "-"
            print(f"\n{label}  first byte {head}  ({st['n']} reports, {st['len']} bytes)")
            changed = [(i, v) for i, v in enumerate(st["values"]) if len(v) > 1]
            if not changed:
                print("  no bytes changed")
            for i, v in changed:
                vals = sorted(v)
                shown = " ".join(f"{x:02x}" for x in vals[:12]) + (" ..." if len(vals) > 12 else "")
                print(f"  byte {i:2d}: {len(vals):3d} values  [{shown}]")


def cmd_listen(ids, seconds):
    import hid
    vid, pid = parse_ids(ids)
    targets = []
    for d in hid.enumerate(vid, pid):
        page, usage = d["usage_page"], d["usage"]
        if (page, usage) in SKIP or page in SKIP_PAGES:
            print(f"Skipping {usage_text(page, usage)} (private input)")
            continue
        targets.append(d)
    if not targets:
        sys.exit("No readable interfaces found for that device. Check the IDs with: list")

    rec = Recorder()
    stop = time.time() + seconds

    def reader(d):
        label = usage_text(d["usage_page"], d["usage"])
        warned = False
        while time.time() < stop:
            dev = hid.device()
            try:
                dev.open_path(d["path"])
            except OSError:
                if not warned:
                    print(f"Could not open {label} (often it is part of a device already "
                          f"opened by another line, so its reports still arrive there).")
                    warned = True
                # the device may have re-appeared under a new path: look it up again
                time.sleep(2)
                fresh = [x for x in hid.enumerate(vid, pid)
                         if x["usage_page"] == d["usage_page"] and x["usage"] == d["usage"]]
                if fresh:
                    d = fresh[0]
                continue
            print(f"[{time.strftime('%H:%M:%S')}] listening on {label}")
            try:
                while time.time() < stop:
                    data = dev.read(64, 500)
                    if data:
                        rec.add(label, data)
            except OSError:
                print(f"[{time.strftime('%H:%M:%S')}] {label}: device went away "
                      f"(controller off, or cable plugged into this Mac?). Waiting for it...")
                time.sleep(2)
                fresh = [x for x in hid.enumerate(vid, pid)
                         if x["usage_page"] == d["usage_page"] and x["usage"] == d["usage"]]
                if fresh:
                    d = fresh[0]
            finally:
                dev.close()

    print(f"Recording {len(targets)} interface(s) for {seconds}s (read-only).")
    print("Put the controller down and don't touch it, so only status bytes change.")
    print("During the recording: charge it from a WALL CHARGER or power bank (not this")
    print("Mac) for ~30 s, unplug it, then turn the controller off and on.")
    print("Only steady bytes that change are printed, so the output stays short.\n")
    threads = [threading.Thread(target=reader, args=(d,), daemon=True) for d in targets]
    for t in threads:
        t.start()
    try:
        for t in threads:
            t.join()
    except KeyboardInterrupt:
        pass
    rec.summary()


# ---------------------------------------------------------------- main

if __name__ == "__main__":
    args = sys.argv[1:]
    if not args or args[0] == "list":
        cmd_list()
    elif args[0] == "gc":
        show_controllers(seconds=int(args[1]) if len(args) > 1 else 60)
    elif args[0] == "listen" and len(args) >= 2:
        cmd_listen(args[1], int(args[2]) if len(args) > 2 else 90)
    else:
        print(__doc__)
