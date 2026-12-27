# Native W100 NetBridge smoke test
The original Python implementation is not installable on the tested W100 rootfs
as-is: Python 3 and curl are absent. BlueZ 5.79 exposes GattManager1,
libdbus-1.so.3 exists and /dev/net/tun exists. The native probe does not use TUN.

This standalone ARMv7 hard-float C binary is intentionally only a test. It uses
the already-installed v0.3 iPhone app unchanged. It registers the existing
NetBridge service and makes exactly one HTTP request to example.com:80 after
an explicit SIGUSR1. It cannot listen as a SOCKS server, select arbitrary
destinations, or establish Linux-wide connectivity. It requests encrypted
GATT writes and notification subscriptions. There is no application-level
authentication; use only your own paired phone and trusted test Wi-Fi.

## Test (Windows PowerShell, with the binary extracted from Actions)
1. Disconnect AsteroidLink. Keep USB ADB connected.
2. `./adb push ./asteroidlink-probe /tmp/asteroidlink-probe`
3. `./adb shell "chmod 755 /tmp/asteroidlink-probe"`
4. In a terminal: `./adb shell -t /tmp/asteroidlink-probe`
5. Wait for GATT registered. Open AsteroidLink, connect, then enable NetBridge.
   Keep app foregrounded and phone on Wi-Fi. Wait for the subscription log.
6. In a second terminal: `./adb shell "kill -USR1 PID"` (replace PID with printed PID).
7. Look for OPEN_OK, HTTP status line, and received byte count. A response
   from the HTTP endpoint (including a redirect) demonstrates basic relay
   connectivity, not system-wide internet or HTTPS.
8. Ctrl+C the foreground process, disable NetBridge, and reconnect normally.
   To remove: `./adb shell "rm -f /tmp/asteroidlink-probe"`.
   No routing changes or persistent services are installed.

If service is missing after reconnect, report the daemon log; don't unpair
or restart Bluetooth until the cause is known. If the executable fails with a
GLIBC version error, report `./adb shell "/lib/libc.so.6"` output. The cross-build
uses Debian bookworm's ARM hard-float ABI, which still requires device testing.
