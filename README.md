# AsteroidLink for iOS

A community **prototype** of an iPhone companion app for [AsteroidOS](https://asteroidos.org/), built by TeamWearFreedomProject.

## Version 0.1 (experimental)

- Scan for nearby named BLE peripherals, including AsteroidOS watches like LG G Watch (dory).
- Connect to a selected watch with CoreBluetooth.
- Read and subscribe to the standard Battery Service (`180F` / `2A19`).
- Send local time to AsteroidOS's Time Service (`00005071-…` / `00005001-…`).

This is **not** an official AsteroidOS app. It is untested on a real iPhone until a workflow build and device test succeeds. Notifications, weather, music control, screenshot fetching, pairing assistance and reliable background sync are not implemented yet.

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

The iOS app requests Bluetooth permission (`NSBluetoothAlwaysUsageDescription`). This prototype uses foreground CoreBluetooth only; no background processing entitlement is enabled. iOS notifications are handled by AsteroidOS's separate ANCS implementation where supported, not read by this app.

## Roadmap

1. Test BLE connect + battery + time with dory on iPhone.
2. Add connection robustness and diagnostics.
3. Add optional weather and screenshot profiles.
4. Investigate safe iOS pairing/ANCS interactions and background operation.
