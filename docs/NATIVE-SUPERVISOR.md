# v0.7 — foreground supervisor for the validated TUN test

Device result, 2026-12-27: W100 Linux 3.10.40, HEV 2.21.0, r4, iOS v0.4.1: mapped DNS returned 198.19.0.0 for example.com. OpenSSL validated its hostname and certificate chain; HTTPS returned 200 OK and the HTML body via alnet0. No application proxy was set. This validates scoped IPv4 TCP only, not full connectivity.

Existing binaries and configuration stay unchanged. Keep USB access. Stop both previous manual foreground processes with Ctrl+C. Verify both `pidof asteroidlinkd` and `pidof al-tun` are empty; `ip link show dev alnet0` should say the interface does not exist.

Copy Watch/netbridge-run.sh to /tmp and launch it in one foreground terminal:

```powershell
./adb push ./netbridge-run.sh /tmp/netbridge-run.sh
./adb shell -t sh /tmp/netbridge-run.sh
```

It starts r4 and HEV, waits for alnet0/198.18.0.1, adds only the two isolated test routes (never replaces existing routes), and watches both child processes. When ready, reconnect dory on iPhone, enable NetBridge, keep the app foreground on Wi-Fi. In a second terminal:

```powershell
./adb shell "busybox nslookup example.com 198.18.0.2"
./adb shell "printf 'GET / HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n' | openssl s_client -connect 198.19.0.0:443 -servername example.com -verify_hostname example.com -verify_return_error -quiet"
```

Use the actual mapped IP from nslookup if it differs. Ctrl+C in the supervisor terminal stops both children and the nonpersistent TUN should remove the routes automatically. If a child exits, the supervisor fails closed and stops the other child; it does not yet automatically reconnect/restart. This is intentionally not a boot service. In case of an unclean forced kill, verify both processes stopped and alnet0 absent before removing a stale empty lock directory with `rmdir /tmp/asteroidlink-netbridge.lock`. Do not remove an active supervisor's lock.

No system DNS changes, no additional IP destinations, no default route changes, no UDP relay, no persistent install. Existing example.com:80/443 allowlist remains. Host mock tests verified TERM and child-exit cleanup; real watch testing of the supervisor remains pending.
