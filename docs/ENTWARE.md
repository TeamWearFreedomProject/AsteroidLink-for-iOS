# v0.10: scoped system DNS and Entware feed

This experiment only supports the observed dory ConnMan resolver symlink pointing to /etc/resolv-conf.connman. It never edits that target. While TUN is enabled, the resolver symlink points at a root-owned runtime resolver containing 198.18.0.2; on OFF, expiry, stop and service restart it is restored. Power loss can leave the managed symlink until the service starts again. If ConnMan or another manager changes the symlink, the helper refuses to overwrite foreign configuration. No default route or general UDP forwarding is added. The same exact TCP host allowlist is enforced on both peers: example.com, speed.cloudflare.com, release.asteroidos.org, bin.entware.net, ports 80/443. Other names may resolve to synthetic addresses but connections are denied.

Upgrade: stop NetBridge, copy /opt/asteroidlink-auto/al-tun to /tmp/al-tun, uninstall the existing managed service with the v0.10 installer, and install with the enrolled peer. Use the v0.10 IPA too. The installer makes /opt non-writable by group/other because it contains a root service.

Test with NetBridge ON:
    cat /etc/resolv.conf
    readlink /etc/resolv.conf
    busybox nslookup bin.entware.net 198.18.0.2
    printf 'HEAD /armv7sf-k3.2/Packages.gz HTTP/1.1\r\nHost: bin.entware.net\r\nConnection: close\r\n\r\n' | openssl s_client -connect bin.entware.net:443 -servername bin.entware.net -verify_hostname bin.entware.net -verify_return_error -quiet

Turn OFF and check that readlink /etc/resolv.conf is /etc/resolv-conf.connman. Also test disconnect, lease expiry and service restart. Emergency recovery while bridge is stopped: /opt/asteroidlink-auto/dns-control.sh restore. Do not overwrite a different resolver configuration.

Entware's standalone opkg is distinct from AsteroidOS's /usr/bin/opkg. Do not add the feed to /etc/opkg. The installation of Entware libraries, package signatures/checksums, and actual package execution must be tested separately. Do not run the official installer blindly: it assumes /opt can be dedicated to Entware and currently uses HTTP. Preserve /opt/asteroidlink-auto. At ~1 KiB/s, even Packages.gz (~380 KiB) takes minutes. The bridge remains a single TCP stream, foreground-first, experimental.
