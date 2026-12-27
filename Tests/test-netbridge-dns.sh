#!/bin/sh
# Exercise actual helper logic against isolated temporary paths, as a non-root host user.
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/etc" "$tmp/run/asteroidlink"
sed -e "s|/etc/|$tmp/etc/|g" -e "s|/run/asteroidlink|$tmp/run/asteroidlink|g" -e 's/$(id -u)/0/' Watch/auto/dns-control.sh > "$tmp/dns-control.sh"
res="$tmp/etc/resolv.conf"
original="$tmp/etc/resolv-conf.connman"
managed="$tmp/run/asteroidlink/resolv.conf"
printf 'nameserver 127.0.0.1\n' > "$original"
ln -s "$original" "$res"
sh "$tmp/dns-control.sh" enable
[ "$(readlink "$res")" = "$managed" ]
grep -qx 'nameserver 198.18.0.2' "$res"
[ "$(stat -c %a "$managed")" = 644 ]
sh "$tmp/dns-control.sh" restore
[ "$(readlink "$res")" = "$original" ]
grep -qx 'nameserver 127.0.0.1' "$original"
# Recover after abrupt power loss/runtime file removal.
sh "$tmp/dns-control.sh" enable
rm -f "$managed"
sh "$tmp/dns-control.sh" restore
[ "$(readlink "$res")" = "$original" ]
# Foreign config must never be overwritten.
rm "$res"
printf 'nameserver 192.0.2.1\n' > "$res"
if sh "$tmp/dns-control.sh" enable; then exit 1; fi
sh "$tmp/dns-control.sh" restore
grep -qx 'nameserver 192.0.2.1' "$res"
echo "DNS switch/restore/foreign configuration tests passed"
