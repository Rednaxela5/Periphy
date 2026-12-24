#!/usr/bin/env python3
"""
Ajazz AJ179 V2 MAX dongle listener (VID 0x249A, PID 0x5C2F) - READ ONLY.

Opens the dongle's vendor interface (usage page 1, usage 0, 32-byte reports)
and prints every report it sends. It never writes to the device, so it
cannot change any mouse setting.

Setup:   python3 -m pip install hidapi
Run:     python3 ajazz_listen.py            (listens 90 seconds)
         python3 ajazz_listen.py 300        (listens 300 seconds)
"""
import sys
import time

try:
    import hid
except ImportError:
    sys.exit("Missing library. Run:  python3 -m pip install hidapi")

VID, PID = 0x249A, 0x5C2F
SECONDS = int(sys.argv[1]) if len(sys.argv) > 1 else 90


def find_interfaces():
    devs = hid.enumerate(VID, PID)
    if not devs:
        sys.exit("Dongle not found. Is it plugged in and the mouse in 2.4GHz mode?")
    print("Interfaces found on the dongle:")
    for d in devs:
        print(f"  usage_page=0x{d['usage_page']:04x} usage=0x{d['usage']:02x} "
              f"interface={d['interface_number']} product={d['product_string']!r}")
    return devs


def main():
    devs = find_interfaces()
    vendor = [d for d in devs if d["usage_page"] == 0x0001 and d["usage"] == 0x00]
    if not vendor:
        sys.exit("Vendor interface (usage page 1, usage 0) not found.")

    dev = hid.device()
    try:
        dev.open_path(vendor[0]["path"])
    except OSError as e:
        sys.exit(f"Could not open the vendor interface: {e}\n"
                 "Try: System Settings > Privacy & Security > Input Monitoring > "
                 "enable Terminal, then quit and reopen Terminal.")

    print(f"\nListening for {SECONDS}s on the vendor interface (read-only).")
    print("While it runs, try: move the mouse, click the DPI button, turn the "
          "mouse off and on,\nplug in the USB-C charging cable and unplug it.\n")

    start = time.time()
    last = None
    count = 0
    try:
        while time.time() - start < SECONDS:
            data = dev.read(64, 500)  # 500 ms timeout
            if not data:
                continue
            count += 1
            t = time.time() - start
            hexs = " ".join(f"{b:02x}" for b in data)
            mark = "" if data != last else "  (same as previous)"
            print(f"[{t:6.1f}s] {len(data):2d} bytes: {hexs}{mark}")
            last = data
    except KeyboardInterrupt:
        pass
    finally:
        dev.close()

    print(f"\nDone. {count} report(s) received.")
    if count == 0:
        print("No reports: the dongle probably only answers when asked. "
              "That's expected; send this result back to Claude.")


if __name__ == "__main__":
    main()
