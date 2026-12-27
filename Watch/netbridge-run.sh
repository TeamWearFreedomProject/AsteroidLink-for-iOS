#!/bin/sh
# AsteroidLink v0.7: supervised, temporary, example.com-only test networking.
# Run in foreground; no global DNS/default route/persistent services.
set -eu
BASE=/tmp
LOCK="$BASE/asteroidlink-netbridge.lock"
DAEMON="$BASE/asteroidlinkd"
TUN="$BASE/al-tun"
CONFIG="$BASE/al-tun.yml"
IFACE=alnet0
d_pid=
t_pid=
fail() { echo "NetBridge: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail "root required"
[ -x "$DAEMON" ] && [ -x "$TUN" ] && [ -r "$CONFIG" ] || fail "missing r4 daemon, al-tun or al-tun.yml in /tmp"
umask 077
mkdir "$LOCK" 2>/dev/null || fail "another supervisor or stale lock exists: $LOCK"
cleanup() {
    # Detach TUN first, then release GATT; only signal children we started.
    trap '' INT TERM HUP
    if [ -n "$t_pid" ]; then kill "$t_pid" 2>/dev/null || :; fi
    if [ -n "$d_pid" ]; then kill "$d_pid" 2>/dev/null || :; fi
    if [ -n "$t_pid" ]; then wait "$t_pid" 2>/dev/null || :; fi
    if [ -n "$d_pid" ]; then wait "$d_pid" 2>/dev/null || :; fi
    rmdir "$LOCK" 2>/dev/null || :
    echo "NetBridge stopped. Check ip route; nonpersistent TUN routes should be gone."
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
if pidof asteroidlinkd >/dev/null 2>&1 || pidof al-tun >/dev/null 2>&1; then
    fail "stop the previous manual daemon(s) first"
fi
if ip link show dev "$IFACE" >/dev/null 2>&1; then
    fail "$IFACE already exists; refusing to modify it"
fi
"$DAEMON" &
d_pid=$!
sleep 1
kill -0 "$d_pid" 2>/dev/null || fail "asteroidlinkd exited during startup"
"$TUN" "$CONFIG" &
t_pid=$!
n=0
while ! ip -4 addr show dev "$IFACE" 2>/dev/null | grep -q 'inet 198\.18\.0\.1/32 '; do
    kill -0 "$t_pid" 2>/dev/null || fail "al-tun exited during startup"
    kill -0 "$d_pid" 2>/dev/null || fail "asteroidlinkd exited during startup"
    n=$((n+1))
    [ "$n" -lt 15 ] || fail "TUN interface did not become ready"
    sleep 1
done
# Never replace pre-existing routes; deletion follows our nonpersistent TUN.
ip route add 198.18.0.2/32 dev "$IFACE" || fail "mapped DNS route could not be added"
ip route add 198.19.0.0/24 dev "$IFACE" || fail "mapped address route could not be added"
echo "NetBridge v0.7 ready (daemon=$d_pid tun=$t_pid)"
echo "Reconnect dory on iPhone, enable NetBridge, and keep this terminal open."
echo "In another terminal: adb shell 'busybox nslookup example.com 198.18.0.2'"
echo "Ctrl+C stops both children. No default route or system DNS change."
while kill -0 "$d_pid" 2>/dev/null && kill -0 "$t_pid" 2>/dev/null; do
    sleep 2
done
fail "a child exited; shutting down the remaining child"
