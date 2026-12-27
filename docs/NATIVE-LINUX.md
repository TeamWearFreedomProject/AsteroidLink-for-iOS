# NetBridge v0.5 watch-side milestone

The iOS v0.4.1 / W100 r3 combination was device-tested using Windows curl through the watch SOCKS5 proxy: HTTPS 200 OK, up=659 down=5808, largest GATT write=182 bytes. The new r4 daemon keeps the same encrypted GATT service and adds a localhost HTTP proxy for programs like wget. **The iPhone app does not need reinstalling.**

- SOCKS5: 127.0.0.1:1080, domain CONNECT, port 80/443.
- HTTP proxy: 127.0.0.1:8080, limited HTTP GET/HEAD and HTTPS CONNECT (443).
- One local client total at a time; default allowlist example.com. Optional `--allow-host` accepts one explicitly selected public trusted hostname. HTTP GET/HEAD reconstructs the request without cookies, credentials, custom headers, or bodies; no HTTP pipelining.
- TLS is opaque end-to-end between local client and destination; certificate checks stay enabled.
- No new default routes, UDP, general DNS, remote shell, or application-level peer authentication. The existing iPhone hostname validation is not DNS-rebinding-proof. Use only your own paired devices and trusted Wi-Fi; avoid secrets or sensitive traffic.

## Test on the watch

Stop the previous daemon using Ctrl+C in its own terminal. Remove the PC ADB forward if it is no longer needed:

    ./adb forward --remove tcp:18080

Extract the artifact AsteroidLink-W100-native-v0.5 and copy:

    ./adb push ./asteroidlinkd /tmp/asteroidlinkd
    ./adb push ./asteroidlink-tuncheck /tmp/asteroidlink-tuncheck
    ./adb shell "chmod 755 /tmp/asteroidlinkd /tmp/asteroidlink-tuncheck"
    ./adb shell -t /tmp/asteroidlinkd

Confirm r4 and GATT registered. Reconnect the unchanged iOS v0.4.1 app and enable NetBridge.

In a second terminal, with the app foreground and on Wi-Fi, test W100's own wget:

    ./adb shell "http_proxy=http://127.0.0.1:8080 wget -O /tmp/al-http.html http://example.com/"
    ./adb shell "https_proxy=http://127.0.0.1:8080 wget -O /tmp/al-https.html https://example.com/"

If HTTPS proxying or certificate support is missing in the installed wget, report its error and `wget --version`. Do not turn off certificate checks. These are per-process proxy settings, not whole-device internet. Show the resulting files with `wc -c /tmp/al-http.html /tmp/al-https.html`.

## Check TUN separately

    ./adb shell "/tmp/asteroidlink-tuncheck"

This opens the TUN device, attempts to create a nonpersistent interface, and immediately closes it. It sets no IP address or route and does not change DNS or Bluetooth settings. A success confirms ioctl availability only, not operational routing or tun2socks. Ensure manual USB access stays connected for any future routing experiments.

Stop daemon with Ctrl+C and disable NetBridge to revert. Temporary files are under /tmp only.