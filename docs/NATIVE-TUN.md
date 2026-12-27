# v0.6 — isolated IPv4 TUN and mapped DNS experiment

**Device result:** HEV 2.21.0 started on dory, mapped DNS returned 198.19.0.0, and OpenSSL verified the example.com certificate/hostname and received HTTP 200 OK via TUN. See [v0.7 supervisor](NATIVE-SUPERVISOR.md) for simplified startup.

On dory, Linux 3.10.40 ARMv7, root, native r4 wget HTTP 577 bytes succeeded, and TUNSETIFF alprobe0 succeeded. BusyBox wget HTTPS tried direct DNS. No default route was present. This experiment is NOT a general VPN.

Use the existing native r4 daemon and iOS v0.4.1. No app or daemon rebuild. The third-party [HEV Socks5 Tunnel 2.21.0](https://github.com/heiher/hev-socks5-tunnel/releases/tag/2.21.0) supplies userspace TCP and mapped DNS. It is not authored by this project and was verified for this single scoped HTTPS test on the old dory kernel. Download its Linux arm32hf release asset separately, check the upstream published SHA256, and run only on your own test watch. Do not use an Android or arm64 binary. Do not install anything permanently.

```powershell
Get-FileHash .\hev-socks5-tunnel-linux-arm32hf -Algorithm SHA256
```

Expected SHA256: `ac9ab40d3be1e860f3ae7c86e246f5ce1f12034d7d79419bf4e5f294b7166d75`.

Download Watch/netbridge-tun-test.yml from this repository. With r4 running, iPhone connected and NetBridge enabled, in another terminal:

```powershell
./adb push ./hev-socks5-tunnel-linux-arm32hf /tmp/al-tun
./adb push ./netbridge-tun-test.yml /tmp/al-tun.yml
./adb shell "chmod 755 /tmp/al-tun"
./adb shell -t /tmp/al-tun /tmp/al-tun.yml
```

In a separate terminal, check that alnet0 exists and is UP; it must have 198.18.0.1. If startup fails, stop and send the error. Do not add routes until that is confirmed. Keep USB connected.

```powershell
./adb shell "ip addr show dev alnet0"
./adb shell "ip route add 198.18.0.2/32 dev alnet0"
./adb shell "ip route add 198.19.0.0/24 dev alnet0"
./adb shell "busybox nslookup example.com 198.18.0.2"
```

No default route, iptables, system DNS or /etc/hosts modifications. The DNS reply should be an address within 198.19.0.0/24; use the actual returned address, replacing FAKE_IP:

```powershell
./adb shell 'printf "GET / HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n" | openssl s_client -quiet -connect FAKE_IP:443 -servername example.com -verify_hostname example.com -verify_return_error'
```

This tests the TUN path without explicit application proxy settings. If certificate validation fails, report the error; do not disable it. HEV mapped DNS returns synthetic IPv4 addresses and translates the mapped connection to a SOCKS5 hostname request; r4 permits only example.com and ports 80/443, one active client. Mapped DNS is not a general DNS resolver; no external UDP is supported by r4, IPv6/default routes and general networking are not implemented. Do not send private or sensitive traffic.

To revert, stop HEV with Ctrl+C in its terminal; nonpersistent TUN and its routes should disappear. Check `ip route`. If the interface still exists, remove only the two test routes with `ip route del 198.18.0.2/32 dev alnet0` and `ip route del 198.19.0.0/24 dev alnet0`. No reboot or OS reinstall needed for ordinary cleanup.
