#!/usr/bin/env python3
"""
Bluetooth battery test for the Ajazz AJ179 V2 MAX (read-only).

Reads the standard Bluetooth battery service (0x180F, level 0x2A19) from
Bluetooth devices macOS already has connected, the same source System Settings
uses. It only reads; it changes nothing on the mouse.

Setup:  python3 -m pip install pyobjc-framework-CoreBluetooth
Run:    python3 ajazz_bt_test.py          (watches 60 seconds)
macOS will ask to let Terminal use Bluetooth the first time: click Allow.
"""
import sys
import time

import objc
from Foundation import NSObject, NSRunLoop, NSDate
import CoreBluetooth as CB

SECONDS = int(sys.argv[1]) if len(sys.argv) > 1 else 60
BATTERY_SERVICE = CB.CBUUID.UUIDWithString_("180F")
BATTERY_LEVEL = CB.CBUUID.UUIDWithString_("2A19")
POWERED_ON = getattr(CB, "CBManagerStatePoweredOn", 5)
STATES = {0: "unknown", 1: "resetting", 2: "unsupported",
          3: "not allowed (check Privacy & Security > Bluetooth)",
          4: "Bluetooth is off", 5: "on"}


def stamp():
    return time.strftime("%H:%M:%S")


class Delegate(NSObject):
    def init(self):
        self = objc.super(Delegate, self).init()
        if self is None:
            return None
        self.peripherals = []
        return self

    # --- central manager

    def centralManagerDidUpdateState_(self, central):
        state = central.state()
        print(f"[{stamp()}] Bluetooth: {STATES.get(state, state)}")
        if state != POWERED_ON:
            return
        found = central.retrieveConnectedPeripheralsWithServices_([BATTERY_SERVICE])
        if not found:
            print("No connected device offers the battery service. "
                  "Is the mouse in Bluetooth mode and connected?")
            return
        for p in found:
            print(f"[{stamp()}] Found: {p.name()!r}  id={p.identifier().UUIDString()}")
            self.peripherals.append(p)  # keep a reference
            p.setDelegate_(self)
            central.connectPeripheral_options_(p, None)

    def centralManager_didConnectPeripheral_(self, central, p):
        p.discoverServices_([BATTERY_SERVICE])

    def centralManager_didFailToConnectPeripheral_error_(self, central, p, error):
        print(f"[{stamp()}] Could not connect to {p.name()!r}: {error}")

    # --- peripheral

    def peripheral_didDiscoverServices_(self, p, error):
        for s in p.services() or []:
            if s.UUID().isEqual_(BATTERY_SERVICE):
                p.discoverCharacteristics_forService_([BATTERY_LEVEL], s)

    def peripheral_didDiscoverCharacteristicsForService_error_(self, p, s, error):
        for c in s.characteristics() or []:
            if c.UUID().isEqual_(BATTERY_LEVEL):
                p.readValueForCharacteristic_(c)
                p.setNotifyValue_forCharacteristic_(True, c)  # live updates

    def peripheral_didUpdateValueForCharacteristic_error_(self, p, c, error):
        if error is not None or c.value() is None:
            print(f"[{stamp()}] {p.name()!r}: read failed ({error})")
            return
        data = bytes(c.value())
        if data:
            print(f"[{stamp()}] {p.name()!r}: battery {data[0]}%")


def main():
    delegate = Delegate.alloc().init()
    manager = CB.CBCentralManager.alloc().initWithDelegate_queue_(delegate, None)
    print(f"Watching for {SECONDS}s (read-only)...")
    end = time.time() + SECONDS
    loop = NSRunLoop.currentRunLoop()
    while time.time() < end:
        loop.runUntilDate_(NSDate.dateWithTimeIntervalSinceNow_(0.5))
    del manager
    print("Done.")


if __name__ == "__main__":
    main()
