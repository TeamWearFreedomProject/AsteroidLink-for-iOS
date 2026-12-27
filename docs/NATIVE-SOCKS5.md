# Native SOCKS5 (v0.4 watch-side milestone)
The W100 native probe produced HTTP 200 OK in the foreground with the iOS
v0.3 app, 56 bytes sent and 932 received, as reported by the device tester.
This next experimental build uses the same GATT UUIDs and wire protocol,
but listens on 127.0.0.1:1080 on the watch. It requires no Python or curl
on the watch and no app reinstall. It supports one local client at a time,
SOCKS5 CONNECT with domain names (remote DNS), ports 80/443 only, a single
explicit allowlisted hostname (default example.com), bounded buffers,
timeouts, and encrypted GATT access. No general-purpose proxy, routing,
UDP, TUN, remote shell, or application authentication yet.

Use your own paired devices on a trusted Wi-Fi network. Do not send secrets
or use sensitive services. The existing iOS hostname validation does not
fully protect against DNS rebinding. No public listener is enabled.

## Install and test
1. Stop the previous probe with Ctrl+C in its own terminal. Disable NetBridge
   and disconnect AsteroidLink. Avoid running both programs concurrently.
2. Extract AsteroidLink-W100-native-socks5 from the successful Actions run.
3. Windows PowerShell:
   `./adb push ./asteroidlinkd /tmp/asteroidlinkd`
   `./adb shell "chmod 755 /tmp/asteroidlinkd"`
   `./adb shell -t /tmp/asteroidlinkd`
4. Wait for GATT registered. Reconnect AsteroidLink, start NetBridge, and keep
   the app foregrounded on Wi-Fi. The daemon must say iPhone subscribed.
5. In a separate PowerShell, forward a local PC port only for the test:
   `./adb forward tcp:18080 tcp:1080`
   `curl.exe -v --max-time 45 --socks5-hostname 127.0.0.1:18080 https://example.com/`
   Run HTTP and HTTPS sequentially. HTTP: change https:// to http://.
   This route is PC curl -> USB ADB -> watch SOCKS5 -> BLE -> iPhone Wi-Fi ->
   example.com. It tests the watch proxy even though the HTTP/TLS client is
   Windows. Do not confuse it with Linux-wide internet.
6. Remove the forward: `./adb forward --remove tcp:18080`.
   Stop the daemon with Ctrl+C, disable NetBridge, remove /tmp/asteroidlinkd if desired.
   No default route or persistent settings are modified.

If curl becomes available on the watch, the equivalent on-watch command is
`curl --max-time 45 --socks5-hostname 127.0.0.1:1080 https://example.com/`.
wget usually does not support SOCKS5; do not assume it will work via this proxy.

The current iPhone relay has bounded BLE queues but no end-to-end flow control
or peer-specific authorization; limit tests to small public pages for now.
A future authenticated shell feature should be separate from NetBridge,
explicitly authorized on the watch and non-root by default where feasible,
with user-visible session state and an immediate stop control.
