#!/bin/bash
# Gives the Pi on this Mac a private https address that only your own Tailscale devices reach, and says what to do with
# it. `./connect.sh off` takes it away again.
set -euo pipefail

stop() { printf '%s\n' "$1" >&2; exit 1; }

tailscale="$(command -v tailscale || true)"
[ -n "$tailscale" ] || tailscale=/Applications/Tailscale.app/Contents/MacOS/Tailscale
[ -x "$tailscale" ] || stop "Install Tailscale (https://tailscale.com/download), sign in, then run this again."
if [ "${1:-}" = off ]; then
	"$tailscale" serve --https=443 off
	echo "Off: your phone no longer reaches Pi."
	exit
fi

port="${PI_ROAM_PORT:-$(plutil -extract port raw "$HOME/Library/Application Support/Pi/pis/default/port.json" 2>/dev/null || true)}"
[ -n "$port" ] || stop "Open Pi Roam on this Mac first, then run this again."
curl -s -o /dev/null --max-time 5 "http://127.0.0.1:$port/" || stop "Pi doesn't answer on port $port. Open Pi Roam, then run this again."

host="$("$tailscale" status --json | python3 -c 'import json, sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))')"
[ -n "$host" ] || stop "Sign in to Tailscale, then run this again."
if "$tailscale" serve status 2>/dev/null | grep -q "proxy" && ! "$tailscale" serve status | grep -q "proxy http://127.0.0.1:$port\$"; then
	stop "Tailscale already serves something else at https://$host. See: tailscale serve status"
fi
"$tailscale" serve --bg --https=443 "http://127.0.0.1:$port" >/dev/null

cat <<END
Your Pi's private address: https://$host

Now, in Pi Roam on this Mac: open Global's Settings, This Pi, Public address, and add
  $host
END
