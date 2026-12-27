#!/bin/sh
# One-time opt-in installer; run from the unpacked v1.0 RC2 native artifact.
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
BASE=/opt/asteroidlink-auto
UNIT=/etc/systemd/system/asteroidlink-auto.service
NAME=asteroidlink-auto.service
fail() { echo "Auto NetBridge installer: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail "root required"
command -v systemctl >/dev/null || fail "systemd required"
if [ "${1:-}" = --enable-terminal ] && [ "$#" = 1 ]; then
    [ -f "$UNIT" ] && [ -d "$BASE" ] && [ ! -L "$BASE" ] || fail "managed service required"
    [ "$(stat -c %u "$BASE")" = 0 ] && [ "$(stat -c %a "$BASE")" = 700 ] || fail "unsafe service directory"
    umask 077
    tmp=$(mktemp "$BASE/.terminal.XXXXXX")
    chmod 600 "$tmp"
    mv -Tf "$tmp" "$BASE/terminal-enabled"
    echo "Terminal enabled for enrolled iPhone (ceres only)"
    exit 0
fi
if [ "${1:-}" = --disable-terminal ] && [ "$#" = 1 ]; then
    rm -f "$BASE/terminal-enabled"
    echo "Terminal disabled; active shell will close"
    exit 0
fi
if [ "${1:-}" = --uninstall ] && [ "$#" = 1 ]; then
    if [ -f "$UNIT" ]; then
        systemctl disable --now "$NAME" || fail "service could not be stopped; files retained"
        if [ -x "$BASE/dns-control.sh" ]; then "$BASE/dns-control.sh" restore || fail "resolver restore failed; files retained"; fi
        rm -f "$UNIT"
        systemctl daemon-reload
    fi
    if [ -x "$BASE/dns-control.sh" ]; then "$BASE/dns-control.sh" restore || fail "resolver restore failed; files retained"; fi
    rm -f "$BASE/asteroidlinkd" "$BASE/al-tun" "$BASE/al-tun.yml" "$BASE/tun-session.sh" "$BASE/dns-control.sh" "$BASE/terminal-enabled" "$BASE/peer.conf"
    if [ -d "$BASE" ]; then rmdir "$BASE" || fail "directory not empty; retained"; fi
    echo "Auto NetBridge removed"
    exit 0
fi
[ "$#" = 1 ] || fail "usage: sh install-auto.sh AA:BB:CC:DD:EE:FF"
peer=$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')
printf '%s\n' "$peer" | grep -Eq '^([0-9A-F]{2}:){5}[0-9A-F]{2}$' || fail "invalid Bluetooth address"
# Explicitly enroll only an existing paired device. The user identifies the
# iPhone from bluetoothctl devices Paired; never guess by name.
bluetoothctl info "$peer" | grep -q 'Paired: yes' || fail "selected peer is not paired"
[ ! -e "$BASE" ] && [ ! -e "$UNIT" ] || fail "existing installation; uninstall first"
if pidof asteroidlinkd >/dev/null 2>&1 || pidof al-tun >/dev/null 2>&1 || ip link show dev alnet0 >/dev/null 2>&1; then
    fail "stop prior manual daemon/TUN before installing"
fi
SRC=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
for f in asteroidlinkd tun-session.sh dns-control.sh netbridge-tun-test.yml asteroidlink-auto.service; do
    [ -f "$SRC/$f" ] || fail "missing $f from artifact"
done
expected=ac9ab40d3be1e860f3ae7c86e246f5ce1f12034d7d79419bf4e5f294b7166d75
[ -f /tmp/al-tun ] || fail "push verified HEV 2.21.0 binary to /tmp/al-tun first"
actual=$(sha256sum /tmp/al-tun | cut -d ' ' -f 1)
[ "$actual" = "$expected" ] || fail "HEV checksum mismatch"
umask 077
# Minimal AsteroidOS images may not have /opt yet.
mkdir -p /opt
[ ! -L /opt ] && [ "$(stat -c %u /opt)" = 0 ] || fail "/opt must be a root-owned directory"
chmod go-w /opt
mkdir "$BASE"
rollback() {
    trap - EXIT
    systemctl disable --now "$NAME" >/dev/null 2>&1 || :
    if [ -x "$BASE/dns-control.sh" ]; then "$BASE/dns-control.sh" restore || fail "rollback DNS restore failed; files retained"; fi
    rm -f "$UNIT" "$BASE/asteroidlinkd" "$BASE/al-tun" "$BASE/al-tun.yml" "$BASE/tun-session.sh" "$BASE/dns-control.sh" "$BASE/terminal-enabled" "$BASE/peer.conf"
    rmdir "$BASE" 2>/dev/null || :
    systemctl daemon-reload >/dev/null 2>&1 || :
}
trap rollback EXIT
cp "$SRC/asteroidlinkd" "$BASE/asteroidlinkd"
cp /tmp/al-tun "$BASE/al-tun"
cp "$SRC/netbridge-tun-test.yml" "$BASE/al-tun.yml"
cp "$SRC/tun-session.sh" "$BASE/tun-session.sh"
cp "$SRC/dns-control.sh" "$BASE/dns-control.sh"
chmod 755 "$BASE/asteroidlinkd" "$BASE/al-tun" "$BASE/tun-session.sh" "$BASE/dns-control.sh"
printf 'ASTEROIDLINK_PEER=%s\n' "$peer" > "$BASE/peer.conf"
cp "$SRC/asteroidlink-auto.service" "$UNIT"
chmod 644 "$UNIT"
systemctl daemon-reload
systemctl enable --now "$NAME"
trap - EXIT
echo "Installed. Reconnect the enrolled iPhone; TUN remains OFF until a compatible app enables it."
echo "Logs: journalctl -u $NAME -f"
