# v0.8 Auto NetBridge — scoped experiment

The v0.6 W100 TUN HTTPS test succeeded on real dory with iOS 0.4.1 and HEV 2.21.0. v0.8 automates that scoped test, not all Internet connectivity. The r5 daemon keeps legacy manual mode if launched with no arguments, but managed mode requires initial enrollment. Do not mix the old r4 and r5 processes. No root shell is exposed over BLE.

## One-time setup

Build the native W100 workflow and unsigned iOS IPA on the same commit. Download the AsteroidLink-W100-native-v0.8 artifact, extract it to a directory of that name under platform-tools, and install the newly built iOS v0.8 IPA using the existing signing workflow. Stop previous v0.7/manual foreground services with Ctrl+C and verify alnet0 is absent and both prior processes stopped. The verified HEV 2.21.0 binary should be in /tmp/al-tun; if lost, push the previously downloaded arm32hf asset there. Installer independently verifies SHA256.

```powershell
./adb shell "pidof asteroidlinkd; pidof al-tun; ip link show dev alnet0"
./adb shell "bluetoothctl devices Paired"
./adb push ./AsteroidLink-W100-native-v0.8 /tmp/
```

Identify **your own iPhone** in that list. Do not guess its address or post it publicly. Replace AA:BB:CC:DD:EE:FF with the actual paired address. Use a watch paired only with your own test iPhone; no sensitive traffic. The installer rejects unpaired addresses, pre-existing manual processes/interfaces and existing installation paths.

```powershell
./adb shell "sh /tmp/AsteroidLink-W100-native-v0.8/install-auto.sh AA:BB:CC:DD:EE:FF"
./adb shell "systemctl status asteroidlink-auto.service --no-pager"
```

The service is enabled at boot. It stores the enrolled address under /opt/asteroidlink-auto and starts the GATT server, not the TUN. Reconnect in AsteroidLink v0.8 (no bond deletion normally necessary). If the Auto TUN control characteristic is not detected, report the logs before resetting pairing. The app may use the legacy start/stop button on older manual daemons; only managed mode has the new characteristic.

## App-only operation

Tap NetBridge Start; the clock should report TUN ready (isolated routes only). Optionally turn on "接続時に自動開始" to persist opt-in and start automatically on subsequent connection. Stop clears the opt-in, cancels iPhone relay and asks the watch to shut down. Verify on watch:

```powershell
./adb shell "ip addr show dev alnet0; ip route"
./adb shell "busybox nslookup example.com 198.18.0.2"
./adb shell "printf 'GET / HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n' | openssl s_client -connect 198.19.0.0:443 -servername example.com -verify_hostname example.com -verify_return_error -quiet"
```

Use the actual mapped address from nslookup. Test ON, OFF (alnet0 should disappear), ON again, disconnect, and force-quit (lease timeout within about 35 seconds plus cleanup). Logs:

```powershell
./adb shell "journalctl -u asteroidlink-auto.service -n 80 --no-pager"
```

## Wire protocol and limits

Managed r5 exposes characteristic UUID 6DAF51E0-BE17-4A9F-A02D-117718290005 (encrypted read/write). Value 1 enables/renews the TUN lease (35 seconds), value 0 stops. Read state: 0 off, 1 starting, 2 ready, 3 failed, 4 stopping. Control and data writes verify the BlueZ server-supplied device object path matches the enrolled paired address. Notifications are not bound to one peer by the BlueZ StartNotify API; keep only the intended phone paired. The command can launch only the fixed local TUN script. The service restarts after a daemon exit; cgroup cleanup handles descendants. App uses foreground-first 10-second renewals; iOS may suspend them, so this is not a guaranteed always-on relay. No system DNS/default route changes, no general UDP, no multi-stream support, no remote shell. On OFF or expiry, TUN stops and its routes automatically disappear.

## Uninstall

Use the same installer from the artifact (or push it again if /tmp was cleared):

```powershell
./adb shell "sh /tmp/AsteroidLink-W100-native-v0.8/install-auto.sh --uninstall"
```

Stops and disables only asteroidlink-auto.service and removes its known files. Does not alter the original OS, pairing, or system DNS. Check `ip route` afterwards.

Host tests checked peer path formatting, idempotent enable, lease expiry, explicit stop, and mock route setup/cleanup. Full ARM/iOS builds and real managed BLE operation are pending. Root/persistent installation is explicit and reversible.
