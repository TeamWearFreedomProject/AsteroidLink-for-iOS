# AsteroidLink NetBridge v0.3 — experimental TCP transport

## What works in source form

- iOS CoreBluetooth discovery of a dedicated service on W100
- Explicit NetBridge ON/OFF with read-only status and traffic counters
- Framed BLE transport, chunked notifications and acknowledged 20-byte GATT writes
- Wi-Fi-only TCP egress on iPhone via Network.framework
- W100 reference Python BlueZ GATT server and local SOCKS5 endpoint
- Only outbound TCP port **80/443** to public hostnames or public IPv4 is permitted
- No automatic mobile-data failover; no iOS Internet Sharing required
- No automatic watch installation; the compatibility of Python 3 + dbus-python + PyGObject is **not verified** on dory

**NOT YET IMPLEMENTED:** full Linux system routing, DNS for arbitrary apps, UDP, ICMP, IPv6, VPN/TUN tunneling, persistent daemon packaging, and guaranteed background access.

## Critical distinction

The W100 is not receiving a normal Bluetooth PAN link or an OS-managed
default route. The phone is an app-level **SOCKS5/TCP proxy** and forwards
each allowed TCP connection over its own Wi-Fi interface. Initial smoke
test on W100 uses curl with --socks5-hostname, which only affects that
curl process. This is not yet "Linux-wide internet access".

## Watch prerequisites (when the PC is available)

Check without changing any settings:

    sh Watch/check-prereqs.sh

Check Linux TUN separately if planning full-device routing in a later
release: /dev/net/tun and kernel CONFIG_TUN support are not yet known.

If Python3, dbus-python and PyGObject are available, copy
Watch/asteroidlinkd.py to W100 and run:

    python3 asteroidlinkd.py --adapter hci0 --port 1080

Don't remove asteroid-btsyncd or flash a new image for this experiment.
If GATT registration fails, obtain the exception and BlueZ version first.
No package install command is provided because the W100 rootfs package
manager and available packages must be confirmed.

Connect AsteroidLink to dory, wait for the dedicated service to be found,
then explicitly enable NetBridge in the Network card.

When the service is registered, use this **single-app TCP probe**:

    curl -v --max-time 30 --socks5-hostname 127.0.0.1:1080 https://example.com/

This command requires a curl build supporting SOCKS5. If it fails, collect
the iPhone diagnostics and watch daemon stdout. Use Wi-Fi on iPhone.
Do not route all system traffic into the prototype yet.

## BLE service

Service: 6DAF51E0-BE17-4A9F-A02D-117718290001
Watch -> iPhone notify: 6DAF51E0-BE17-4A9F-A02D-117718290002
iPhone -> Watch write with response: 6DAF51E0-BE17-4A9F-A02D-117718290003

### Transport

The BLE link is a sequence of GATT chunks <=20 bytes. The on-wire stream
uses 2-byte big-endian body length, then 1-byte kind, 2-byte big-endian
stream ID, then payload. Body len 3..515 (max payload 512 bytes).

Kinds: OPEN=1, OPEN_OK=2, DATA=3, CLOSE=4, OPEN_FAIL=5, PING=6, PONG=7.

OPEN payload = 2-byte TCP port + UTF-8 host. Success emits OPEN_OK,
otherwise OPEN_FAIL. DATA carries raw (opaque) TCP bytes; TLS stays
between curl and the destination. CLOSE closes a stream. A single
phone-side stream maps to one NWConnection.

Transport is deliberately slow; no compression, UDP or L2CAP yet.

### Security limitations

This is a **local developer prototype**, not a secure production proxy.
The W100 GATT service has no application-level authorization or rate
limiting per peer. Run only with a trusted phone and your own W100.
The iOS NetBridge remains OFF by default and enforces Wi-Fi + restricted
TCP ports / destination checks. Do not use it for sensitive traffic
until BLE identity, encryption, authentication and replay protection have
been audited. Hostname restrictions cannot prevent DNS rebinding.

## Towards full Linux networking

After the GATT SOCKS5 smoke test works:

1. Detect W100's /dev/net/tun and CONFIG_TUN.
2. Build a small ARMv7 tun2socks for the watch and validate memory usage.
3. Add a local DNS forwarder (currently absent). Plan system DNS route carefully.
4. Introduce TCP/UDP multiplexing, fair-queue backpressure, and robust
   authenticated pairing.
5. Only then test switching W100's default route, with a safe rollback
   in case of disconnection. Do not remove the USB fallback while testing.

### iOS constraints

CoreBluetooth background restoration may restore the BLE connection, but
iOS does NOT guarantee a continuously running arbitrary TCP relay while
the app is suspended. Initial tests must be foreground, unlocked.
