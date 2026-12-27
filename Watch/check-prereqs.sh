#!/bin/sh
# Read-only compatibility check: does NOT change Bluetooth, rootfs or routing.
echo "AsteroidLink NetBridge watch prerequisites"
echo "Kernel: $(uname -r)"
echo "CPU: $(uname -m)"
for tool in python3 bluetoothctl ip curl; do
    if command -v "$tool" >/dev/null 2>&1; then
        echo "$tool: FOUND ($(command -v "$tool"))"
    else
        echo "$tool: MISSING"
    fi
done
if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import dbus; print("dbus-python: FOUND")' 2>/dev/null || echo "dbus-python: MISSING"
    python3 -c 'from gi.repository import GLib; print("PyGObject GLib: FOUND")' 2>/dev/null || echo "PyGObject GLib: MISSING"
fi
if test -c /dev/net/tun; then
    echo "TUN: device available"
else
    echo "TUN: /dev/net/tun missing (full Linux routing NOT yet available)"
fi
if test -e /sys/class/bluetooth/hci0; then
    echo "Bluetooth adapter hci0: detected"
else
    echo "Bluetooth adapter hci0: not found"
fi
echo "No settings were changed."
