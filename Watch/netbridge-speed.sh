#!/bin/sh
# Scoped user-requested download test, no DNS/routes changed.
set -eu
case "${1:-32768}" in
    8192|32768|65536) bytes="${1:-32768}" ;;
    *) echo "Usage: sh netbridge-speed.sh [8192|32768|65536]" >&2; exit 2 ;;
esac
host=speed.cloudflare.com
ip=$(busybox nslookup "$host" 198.18.0.2 | awk '$1=="Address" && $3 ~ /^198[.]19[.]0[.][0-9]+$/ {print $3; exit}')
[ -n "$ip" ] || { echo "Mapped DNS unavailable; start NetBridge v0.9 first" >&2; exit 1; }
tmp=$(mktemp -d /tmp/asteroidlink-speed.XXXXXX)
tls_pid=
cleanup() {
    if [ -n "$tls_pid" ]; then
        kill "$tls_pid" 2>/dev/null || :
        wait "$tls_pid" 2>/dev/null || :
    fi
    rm -f "$tmp/request" "$tmp/response" "$tmp/tls"
    rmdir "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
echo "Requesting $bytes bytes via $ip (verified TLS; timeout 180 seconds)"
start=$(date +%s)
rc=0
printf 'GET /__down?bytes=%s HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n' "$bytes" "$host" > "$tmp/request"
openssl s_client -connect "$ip:443" -servername "$host" -verify_hostname "$host" -verify_return_error -quiet < "$tmp/request" > "$tmp/response" 2> "$tmp/tls" &
tls_pid=$!
# Some AsteroidOS BusyBox builds have no timeout applet.
# Use only POSIX shell process supervision and sleep.
ticks=0
timed_out=0
while kill -0 "$tls_pid" 2>/dev/null; do
    if [ "$ticks" -ge 180 ]; then
        timed_out=1
        kill "$tls_pid" 2>/dev/null || :
        sleep 1
        kill -KILL "$tls_pid" 2>/dev/null || :
        break
    fi
    sleep 1
    ticks=$((ticks+1))
done
wait "$tls_pid" || rc=$?
tls_pid=
[ "$timed_out" -eq 0 ] || rc=124
end=$(date +%s)
status=$(head -n 1 "$tmp/response" | tr -d '\r')
wire=$(wc -c < "$tmp/response")
elapsed=$((end-start))
echo "HTTP status: $status"
echo "TLS exit: $rc"
echo "HTTP response bytes (headers included): $wire"
echo "Elapsed seconds (includes DNS-free TCP+TLS setup): $elapsed"
case "$status" in HTTP/1.0\ 200*|HTTP/1.1\ 200*) ;; *) cat "$tmp/tls"; exit 1;; esac
header=$(LC_ALL=C awk '{n+=length($0)+1; if ($0=="\r" || $0=="") {print n; exit}}' "$tmp/response")
[ -n "$header" ] || { echo "Missing HTTP header terminator"; exit 1; }
body=$((wire-header))
content_length=$(LC_ALL=C awk 'tolower($1)=="content-length:" {gsub(/\r/,"",$2); print $2; exit} $0=="\r" || $0=="" {exit}' "$tmp/response")
echo "HTTP body wire bytes: $body"
if [ -n "$content_length" ]; then
    [ "$content_length" = "$bytes" ] && [ "$body" = "$bytes" ] || { echo "Content-Length mismatch"; exit 1; }
else
    # Chunk framing adds bytes; require the ending chunk for this simple response.
    ending=$(tail -c 5 "$tmp/response" | od -An -tx1 | tr -d ' \n')
    [ "$ending" = 300d0a0d0a ] || { echo "No verified Content-Length or final chunk"; exit 1; }
fi
if [ "$rc" -ne 0 ] || [ "$body" -lt "$bytes" ]; then
    echo "Incomplete test; do not treat as successful throughput" >&2
    cat "$tmp/tls" >&2
    exit 1
fi
if [ "$elapsed" -gt 0 ]; then
    awk -v b="$bytes" -v t="$elapsed" 'BEGIN {printf "Approx. requested payload rate: %.2f KiB/s (%.1f kbit/s)\n", b/t/1024, b*8/t/1000}'
else
    echo "Elapsed too short for second-resolution timer; use a larger test."
fi
echo "Includes TCP/TLS setup; not a link-layer maximum."
