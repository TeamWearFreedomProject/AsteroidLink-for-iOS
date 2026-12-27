# AsteroidLink for iOS

A community **prototype** of an iPhone companion app for [AsteroidOS](https://asteroidos.org/), built by TeamWearFreedomProject.

## Version 1.0.0 RC2 — opt-in BLE shell (experimental)

- New Terminal tab, line-oriented PTY backed shell as dory's non-root ceres user. No inherited root privileges; no_new_privs prevents privilege escalation through setuid executables.
- Managed native r8 adds an encrypted GATT read/write characteristic with exact enrolled peer validation. Shell output is returned only to that peer's read requests, never broadcast as notifications. No network listener, no automatic start, no command transcript in diagnostic logs.
- Local root must explicitly enable the terminal; default disabled. Active session expires after 20 seconds without reads, or stops on explicit close, disconnect/notification unsubscribe, local disable or daemon exit. Process group cleanup is not a full sandbox.
- Requires RC2 IPA and native r8. NetBridge's v0.10 behavior is unchanged. No full-screen VT emulator or root access. Real-device verification is pending. See [docs/TERMINAL.md](docs/TERMINAL.md).

## Version 1.0.0 RC1 — companion app usability

- Four tabs: Watch (connection, live battery, time sync), Devices (scan, reconnect, cancel, forget app-side registration), NetBridge (current scoped relay), and Settings (ANCS, connection preferences, diagnostics, log export).
- One shared Bluetooth manager across all tabs. Connection/scan actions are guarded while already connecting or connected; forgetting a watch only removes the app-side registration, not the iOS bond.
- Existing v0.10 native r7 service remains compatible. No new watch-side install needed. NetBridge remains experimental, limited to four hosts, TCP 80/443, Wi-Fi, foreground-first; full routing and remote shell are not included.
- Device verification on the new app is required before calling this a stable release. v0.10 dory verified automatic DNS setup/restoration, verified HTTPS to Entware and successful Entware opkg update. Entware package installation remains unverified.

## Version 0.10.0 — scoped automatic DNS and Entware access

- Both iOS and native r7 add the exact Entware download hostname bin.entware.net to the existing public TCP 80/443 allowlist over Wi-Fi.
- On managed dory TUN startup, switch only the observed ConnMan resolver symlink to a temporary mapped DNS resolver; restore it on stop, disconnect, lease expiry or service restart. The original ConnMan file is untouched. No default route or general UDP forwarding.
- Host DNS lifecycle tests cover enable/restore, stale runtime file recovery, and refusal to overwrite foreign configuration. Real-device DNS, HTTPS feed download, and Entware package installation remain unverified.
- See [docs/ENTWARE.md](docs/ENTWARE.md). Update **both** the IPA and native service.

## Version 0.9.1 — drain TCP data before closing (iOS-only)

- dory benchmark confirmed 8 KiB HTTPS (18 s), but 32 KiB was truncated after 30632 body bytes with TCP Error 54. v0.9.1 separates TCP reads from the slower BLE transmission using a bounded 256 KiB per-stream staging buffer, with one BLE frame outstanding.
- On TCP EOF/error, queued data and an outstanding receive are drained before CLOSE; diagnostics distinguish TCP bytes received and BLE writes acknowledged. This cannot recover bytes never received from the server.
- Use the existing native r6 v0.9 service and speed script unchanged. Only the IPA needs updating. Device tests subsequently verified 32 KiB in 32 s and 64 KiB in 55 s, with full body and successful TLS exit.

## Version 0.9 — measured relay and scoped package-host access (experimental)

- Managed watch r6 and iOS v0.9 permit exactly example.com, speed.cloudflare.com and release.asteroidos.org on TCP 80/443 over Wi-Fi. The iPhone resolves an approved hostname, rejects special-use IPv4 addresses and pins the chosen numeric address for TCP. No arbitrary network destinations.
- Downstream TCP reads await BLE write acknowledgement, limiting the queue buildup for larger responses; payload size adapts to the negotiated write size. Managed watch notifications adapt to the enrolled peer's reported ATT MTU (20-byte fallback, 20ms pacing).
- New bounded, certificate-verified speed test (8/32/64 KiB; full response check). v0.8 start/stop and disconnected cleanup confirmed on W100. v0.9 host allowlist and speed script mock tests passed; device performance/builds pending.
- Global DNS/default routes and concurrent streams are still deferred pending the watch's actual resolver/package configuration. See [docs/NETBRIDGE-SPEED.md](docs/NETBRIDGE-SPEED.md).

## Version 0.8 — Auto NetBridge (isolated experimental mode)

- Native r5 systemd service starts at boot, with TUN off until the enrolled paired iPhone sends an explicit encrypted GATT control command. App v0.8 renews a 35-second lease every 10 seconds; OFF, notification unsubscribe or expiry shuts down the isolated TUN. Optional app auto-start on reconnection (off by default).
- One-time watch installer and uninstaller; previously verified HEV arm32hf binary is reused and checksum-checked. Control uses the designated BlueZ device path; no shell, arbitrary command or general route settings exposed.
- Still example.com TCP 80/443, one stream, Wi-Fi-only, synthetic DNS via explicit resolver, no global DNS/default route change. Intended only for one paired test phone, no sensitive traffic. iOS background/force-quit recovery is not guaranteed. Host control/cleanup mock tests passed; full device and app builds pending validation. See [docs/AUTO-NETBRIDGE.md](docs/AUTO-NETBRIDGE.md).

## Version 0.7 — temporary watch-side supervisor

- One foreground command starts both r4 and HEV and adds only scoped test routes. Stops both children on shutdown or failure; real-watch testing pending. No new binaries, IPA or permanent services. See [docs/NATIVE-SUPERVISOR.md](docs/NATIVE-SUPERVISOR.md).
- v0.6 confirmed on dory: OpenSSL verified the certificate/hostname and received HTTP 200 OK via TUN without application proxy settings.

## Version 0.6 — isolated TUN experiment (watch-side)

- Device testing confirmed on-watch HTTP and temporary TUN creation on Linux 3.10.40 ARMv7. HTTPS via BusyBox wget proxy remains unresolved.
- Experimental third-party HEV SOCKS5 tunnel configuration for mapped DNS and scoped IPv4 routes; no default route or system DNS changes. No iPhone or native daemon rebuild. See [docs/NATIVE-TUN.md](docs/NATIVE-TUN.md). Validated on dory with a scoped HTTPS request returning HTTP 200 OK.

## Version 0.5 — native Linux application proxy (experimental watch-side milestone)

- W100 r4 adds a loopback HTTP proxy on port 8080 (HTTP GET/HEAD and HTTPS CONNECT), alongside SOCKS5 on port 1080. Uses the existing iOS v0.4.1 app unchanged.
- The W100 r3 + iOS v0.4.1 successfully relayed an HTTPS request using the PC curl client over USB ADB; 182-byte wide GATT writes observed. On-watch HTTP wget succeeded; HTTPS wget proxy behavior remains unresolved.
- Temporary TUN creation check verifies ioctl access without changing addresses or routes. Full routing, multiple simultaneous streams, DNS and remote shell are not implemented.
- Test on your own trusted network with small public pages only. See [docs/NATIVE-LINUX.md](docs/NATIVE-LINUX.md).

## Version 0.4.1 — adaptive BLE writes (experimental)

- Optional W100 r3 wide-write GATT characteristic; use the negotiated CoreBluetooth write limit up to 244 bytes, with 20-byte legacy fallback. The 182-byte negotiated write size was verified on dory.
- Log iPhone TCP close reason and per-stream byte counts; no TLS validation bypass.
- Native probe, SOCKS5 HTTP and HTTPS have been verified on dory via a PC curl client.

## Version 0.3 — NetBridge foundation (experimental)

- New iOS app icon generated automatically during Xcode build.
- Request iOS ANCS notification-sharing authorization on new Bluetooth connections (opt-out available), report authorization status, and log permission changes. This does not guarantee watch-side delivery.
- Experimental NetBridge section in the app, disabled by default.
- Dedicated BLE GATT framing and a Wi-Fi-only Network.framework TCP relay for external TCP ports 80/443.
- Watch-side reference BlueZ GATT + local SOCKS5 daemon in `Watch/asteroidlinkd.py` and read-only prerequisite checker.
- See [docs/NETBRIDGE.md](docs/NETBRIDGE.md) for requirements, testing and security limitations.

**Important:** This is NOT full Linux-wide internet yet. The original Python reference daemon requires unavailable Python dependencies on this dory image; use the native C daemon described above. It is designed for an initial foreground TCP proxy test. Managed TUN and scoped DNS are supported by the v0.10 native daemon; arbitrary destinations, UDP forwarding and reliable background relay are not supported.

## Version 0.2.1 — stability & diagnostics (experimental)

- Prevent double time-sync writes while one is pending and throttle additional syncs for 5 seconds.
- A 10-second time-write acknowledgment timeout avoids a stuck spinner.
- Record CoreBluetooth error domain/code, disconnects and successful connections.
- Keep increasing reconnect backoff across brief unstable connections; reset after 30 seconds of continuous connection.
- Suppress repeated identical battery-level log entries.
- Smaller main header and cleaner watch panel when connected.

**Verified on W100 with v0.2:** battery read, time sync and automatic reconnection succeeded. **v0.2.1 still needs real-device testing.**

The separate W100/Ember OS UI is outside this iOS companion app.

## Version 0.2 (experimental)

- Remembers the last successfully connected watch (CoreBluetooth UUID + name).
- Uses `retrievePeripherals(withIdentifiers:)` and retries dropped connections with backoff (2/4/8/15/30 s).
- Reconnects after launch; manual disconnection pauses automatic reconnect for the current session.
- Automatically syncs time once per successful connection (toggle available).
- Diagnostic event log with share/export button.
- Experimental iOS CoreBluetooth background mode and state restoration (not guaranteed to keep the connection alive).

**Real device test of v0.1:** W100 (dory) connected, Battery Service 180F/2A19 returned 100%, and setting the time via GATT was successful. **v0.2 has since been tested on dory, including automatic reconnection.**

NetBridge/internet forwarding and remote shell are **not implemented** in v0.2.

## Version 0.1 (experimental)

- Scan for nearby named BLE peripherals, including AsteroidOS watches like LG G Watch (dory).
- Connect to a selected watch with CoreBluetooth.
- Read and subscribe to the standard Battery Service (`180F` / `2A19`).
- Send local time to AsteroidOS's Time Service (`00005071-…` / `00005001-…`).

This is **not** an official AsteroidOS app. v0.1 has been tested on a real iPhone with dory. ANCS notification delivery was verified on dory with v0.3; weather, music control, screenshot fetching, pairing assistance and reliable background sync are not implemented yet.

## RC1 device acceptance checklist

- Install the unsigned IPA using the existing signing workflow; retain native r7 v0.10 on the watch.
- Scan, connect, cancel a pending connection, reconnect, and verify a changing battery level and time sync.
- Verify an iOS notification reaches the watch and the UI reports ANCS authorization accurately.
- Navigate all four tabs, share a diagnostic log, and verify manual disconnect and reconnect. Test forgetting app registration only when disconnected, if needed; it does not remove the OS bond.
- Start and stop NetBridge, confirm HTTPS and DNS restoration, then verify disconnect cleanup. Keep the iPhone app foregrounded for sustained transfers.

## Build without a Mac

1. Open the **Actions → Build unsigned iOS IPA** workflow; it runs on standard `macos-15` for this public repository.
2. Build on a PR or run the workflow manually after it lands on `main`.
3. Download the `AsteroidLink-unsigned-ipa` artifact from the successful workflow run.
4. Sign and install the unsigned IPA with a tool such as Sideloadly on Windows (a compatible Apple account is required; free provisioning usually expires after seven days).

The unsigned IPA **cannot be installed directly** by opening it on an iPhone. Do not place Apple account credentials or signing keys in this public repository.

## Local development (Mac)

Install Xcode and XcodeGen, then run:

```sh
xcodegen generate
open AsteroidLink.xcodeproj
```

## BLE technical reference

[AsteroidOS BLE Profiles](https://wiki.asteroidos.org/index.php/BLE_profiles)

### Permissions and limitations

The iOS app requests Bluetooth permission (`NSBluetoothAlwaysUsageDescription`). v0.2 opts into CoreBluetooth's experimental bluetooth-central background mode and state restoration. iOS controls background behavior and uptime cannot be guaranteed. iOS notifications are handled by AsteroidOS's separate ANCS implementation where supported, not read by this app. On v0.3, the notification-sharing panel reports iOS ANCS authorization. If the permission prompt does not appear, disconnect/reconnect, then check the watch entry in iOS Bluetooth settings. Changing the app toggle does not revoke a previously granted iOS permission.

## Roadmap

1. Test BLE connect + battery + time with dory on iPhone.
2. Add connection robustness and diagnostics.
3. Add optional weather and screenshot profiles.
4. Investigate safe iOS pairing/ANCS interactions and background operation.
