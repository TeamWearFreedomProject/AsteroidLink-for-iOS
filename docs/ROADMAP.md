# Project roadmap

## Now: AsteroidLink v0.2.1
- Stabilize BLE connection/reconnection with clear diagnostic codes.
- Prevent duplicate time writes; make manual/automatic sync distinguishable in the logs.
- Keep UI readable on iPhone 13 Pro and verify physical device behavior.

## Next: NetBridge
- BLE transport and paired, authenticated watch agent.
- iPhone Wi-Fi proxy for watch TCP/UDP/DNS, with clear limits of iOS background operation.
- If W100 supports TUN, explore Linux-wide network redirection; do not claim this is already working.

## Later: Ember Stage05 UI on LG G Watch W100 (AsteroidOS 2.1)
Requested improvements **after iOS app and NetBridge**, not implemented now:
- English-first wording to fit the tiny display. Remove overlaps/garbled text.
- Repair Power page's blank button labels; screenshot shows three empty rounded rows.
- Fix About page's overlapping text at top.
- Audit blank/missing labels and improve responsiveness/layout.
- AOD legibility and behavior.
- Add lightweight animations after stability is confirmed.
- Simplify Bluetooth settings: obvious on/off, connected device name, pairing/discovery state.
- Preserve the existing dark card-based Ember UI with orange accents.

These issues are observations from the user's December 26 photos, not code-level diagnoses. Watch-side changes must be staged and reversible; don't overwrite a working build without a restore path.
