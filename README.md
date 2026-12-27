# AsteroidLink for iOS

A community **prototype** of an iPhone companion app for [AsteroidOS](https://asteroidos.org/), built by TeamWearFreedomProject.

## Version 0.4.1 — adaptive BLE writes (experimental)

- Optional W100 r3 wide-write GATT characteristic; use the negotiated CoreBluetooth write limit up to 244 bytes, with 20-byte legacy fallback. This aims to reduce TLS handshake latency and is not yet device-tested.
- Log iPhone TCP close reason and per-stream byte counts; no TLS validation bypass.
- Native probe and SOCKS5 HTTP have been tested on the W100, but complete HTTPS transfer has not yet succeeded.

## Version 0.3 — NetBridge foundation (experimental)

- New iOS app icon generated automatically during Xcode build.
- Request iOS ANCS notification-sharing authorization on new Bluetooth connections (opt-out available), report authorization status, and log permission changes. This does not guarantee watch-side delivery.
- Experimental NetBridge section in the app, disabled by default.
- Dedicated BLE GATT framing and a Wi-Fi-only Network.framework TCP relay for external TCP ports 80/443.
- Watch-side reference BlueZ GATT + local SOCKS5 daemon in `Watch/asteroidlinkd.py` and read-only prerequisite checker.
- See [docs/NETBRIDGE.md](docs/NETBRIDGE.md) for requirements, testing and security limitations.

**Important:** This is NOT full Linux-wide internet yet. The W100 daemon has not been installed or tested on real dory, and the watch may lack Python D-Bus dependencies. It is designed for an initial foreground TCP proxy test. System-wide TUN/tun2socks, DNS, UDP and reliable background relay are deferred until prerequisites are verified.

## Version 0.2.1 — stability & diagnostics (experimental)

- Prevent double time-sync writes while one is pending and throttle additional syncs for 5 seconds.
- A 10-second time-write acknowledgment timeout avoids a stuck spinner.
- Record CoreBluetooth error domain/code, disconnects and successful connections.
- Keep increasing reconnect backoff across brief unstable connections; reset after 30 seconds of continuous connection.
- Suppress repeated identical battery-level log entries.
- Smaller main header and cleaner watch panel when connected.

**Verified on W100 with v0.2:** battery read, time sync and automatic reconnection succeeded. **v0.2.1 still needs real-device testing.**

The **current development milestone** is experimental NetBridge v0.3. The separate W100/Ember UI issues are intentionally deferred until after NetBridge.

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

This is **not** an official AsteroidOS app. v0.1 has been tested on a real iPhone with dory. Notifications, weather, music control, screenshot fetching, pairing assistance and reliable background sync are not implemented yet.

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
