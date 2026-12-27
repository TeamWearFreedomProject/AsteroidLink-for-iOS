#!/bin/sh
# Managed by asteroidlinkd r5. Never start manually.
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
BASE=/opt/asteroidlink-auto
READY=/run/asteroidlink/tun-ready
IFACE=alnet0
child=
fail() { echo "Auto NetBridge: $*" >&2; exit 1; }
cleanup() {
    trap '' INT TERM HUP
    rm -f "$READY"
    "$BASE/dns-control.sh" restore || echo "Auto NetBridge: DNS restore failed" >&2
    if [ -n "$child" ]; then
        kill "$child" 2>/dev/null || :
        wait "$child" 2>/dev/null || :
    fi
    echo "Auto NetBridge: TUN stopped"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
[ "$(id -u)" = 0 ] || fail "root required"
[ -d /run/asteroidlink ] || fail "runtime directory missing"
if ip link show dev "$IFACE" >/dev/null 2>&1; then
    fail "alnet0 already exists; refusing to modify it"
fi
rm -f "$READY"
"$BASE/al-tun" "$BASE/al-tun.yml" &
child=$!
n=0
while ! ip -4 addr show dev "$IFACE" 2>/dev/null | grep -q 'inet 198\.18\.0\.1/32 '; do
    kill -0 "$child" 2>/dev/null || fail "HEV startup failed"
    n=$((n+1)); [ "$n" -lt 15 ] || fail "TUN did not become ready"
    sleep 1
done
ip route add 198.18.0.2/32 dev "$IFACE" || fail "DNS test route failed"
ip route add 198.19.0.0/24 dev "$IFACE" || fail "mapped IP test route failed"
kill -0 "$child" 2>/dev/null || fail "HEV exited"
"$BASE/dns-control.sh" enable || fail "DNS setup failed"
umask 077
: > "$READY"
echo "Auto NetBridge: scoped TUN and DNS ready"
# Keep a foreground shell so TERM calls cleanup promptly (wait may defer traps
# on some shells, so use a short polling interval).
while kill -0 "$child" 2>/dev/null; do sleep 1; done
fail "HEV exited"
