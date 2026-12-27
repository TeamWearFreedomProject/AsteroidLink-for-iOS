# NetBridge v0.9 — throughput and package-host test

v0.8 was verified on W100: turning on NetBridge generated alnet0; disconnecting removed it. v0.9 preserves that automation. It is not general Internet, and still permits one local TCP connection. Only example.com, speed.cloudflare.com and release.asteroidos.org (ports 80/443) are allowed in managed mode on both sides. The iOS app resolves these exact names to permitted public IPv4 and pins the selected address for its Wi-Fi TCP socket. TLS stays end-to-end on the watch. No system DNS/default route changes.

## Upgrade from v0.8

Download the v0.9 unsigned IPA and AsteroidLink-W100-native-v0.9 artifact from the same revision, and install the IPA as before. Turn NetBridge off. Keep the prior verified HEV binary before removing the v0.8 root service:

```powershell
./adb push ./AsteroidLink-W100-native-v0.9 /tmp/
./adb shell "cp /opt/asteroidlink-auto/al-tun /tmp/al-tun"
./adb shell "sh /tmp/AsteroidLink-W100-native-v0.9/install-auto.sh --uninstall"
./adb shell "bluetoothctl devices Paired"
./adb shell "sh /tmp/AsteroidLink-W100-native-v0.9/install-auto.sh AA:BB:CC:DD:EE:FF"
```

Substitute your own previously enrolled iPhone address. Do not use the literal example address. Reconnect in the v0.9 app and enable sharing. Keep the app foreground and Wi-Fi active. Verify alnet0 and mapped DNS route exist. No bond reset normally needed.

## Small speed test

```powershell
./adb shell "sh /tmp/AsteroidLink-W100-native-v0.9/netbridge-speed.sh 8192"
./adb shell "sh /tmp/AsteroidLink-W100-native-v0.9/netbridge-speed.sh 32768"
```

Run one at a time. Optional 65536 bytes only after the smaller tests succeed. The script gets a synthetic IPv4 using explicit mapped DNS, uses OpenSSL with hostname and certificate verification against the official small Cloudflare download endpoint, checks HTTP 200, exit code and response length/termination, and reports approximate requested payload throughput in KiB/s and kbit/s. It includes TCP/TLS setup; second-resolution timer means short runs are approximate. No bulk stress testing. If TLS exit or response validation fails, report logs, do not disable certificate checks. For larger data, iOS reads the next TCP block only after its preceding BLE frame is acknowledged. This limits buffering but is not a full end-to-end flow-control protocol. On watch, notification size is derived from the approved peer ATT MTU (fallback 20), with existing 20 ms scheduling. If logs show larger size but transfer regresses, report MTU and session logs; do not change route/DNS.

```powershell
./adb shell "journalctl -u asteroidlink-auto.service -n 100 --no-pager"
```

## Package-host check (no package upgrades)

```powershell
./adb shell "busybox nslookup release.asteroidos.org 198.18.0.2"
./adb shell "ls -l /etc/resolv.conf; cat /etc/resolv.conf; ls -l /etc/opkg; grep -h '^src' /etc/opkg/*.conf"
```

Use the resulting synthetic address to test HTTPS with OpenSSL and hostname verification. For now global resolver settings are unchanged, so ordinary direct wget/opkg may still fail DNS. System-wide resolver changes will be designed around the actual ConnMan configuration and complete rollback; multi-stream and general UDP/IPv6 are not implemented. No packages are installed or upgraded by this benchmark. Do not use untrusted Wi-Fi or private traffic during this prototype.
