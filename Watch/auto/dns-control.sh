#!/bin/sh
# dory: change only the known ConnMan resolver symlink, not its target file.
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
RESOLV=/etc/resolv.conf
ORIGINAL=/etc/resolv-conf.connman
RUNTIME=/run/asteroidlink
MANAGED=$RUNTIME/resolv.conf
fail() { echo "Auto NetBridge DNS: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail "root required"
current() { readlink "$RESOLV" 2>/dev/null || :; }
switch_link() {
    # Same-filesystem rename; never truncate the ConnMan resolver.
    tmp=$(mktemp -d /etc/.asteroidlink-resolv.XXXXXX) || fail "mktemp failed"
    trap 'rm -f "$tmp/link"; rmdir "$tmp" 2>/dev/null || :' EXIT
    ln -s "$1" "$tmp/link"
    [ "$(current)" = "$2" ] || fail "resolver changed concurrently"
    mv -Tf "$tmp/link" "$RESOLV" || fail "atomic resolver switch failed"
    rmdir "$tmp"
    trap - EXIT
}
case "${1:-}" in
    enable)
        [ "$(current)" = "$ORIGINAL" ] || fail "unexpected resolver; refusing to overwrite"
        [ -f "$ORIGINAL" ] || fail "ConnMan resolver target missing"
        [ -d "$RUNTIME" ] || fail "runtime directory missing"
        [ ! -e "$MANAGED" ] || [ -f "$MANAGED" ] || fail "unexpected managed resolver file"
        [ ! -L "$MANAGED" ] || fail "unexpected managed resolver symlink"
        umask 022
        printf 'nameserver 198.18.0.2\noptions timeout:2 attempts:1\n' > "$MANAGED"
        chmod 644 "$MANAGED"
        switch_link "$MANAGED" "$ORIGINAL"
        echo "Auto NetBridge DNS: mapped DNS active (198.18.0.2)"
        ;;
    restore)
        if [ "$(current)" = "$MANAGED" ]; then
            switch_link "$ORIGINAL" "$MANAGED"
            echo "Auto NetBridge DNS: ConnMan symlink restored"
        fi
        ;;
    *) fail "usage: dns-control.sh enable|restore" ;;
esac
