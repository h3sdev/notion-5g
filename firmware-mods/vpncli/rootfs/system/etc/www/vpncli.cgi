#!/bin/sh
# vpncli.cgi - web UI backend for the outbound VPN (Surfshark OpenVPN / WireGuard for the LAN clients).
# Same rules as tunvpn.cgi. All tunnel, routing and profile parsing work is in vpncli.sh (DESIGN.md 3).
#
#   GET  /vpncli.cgi                               -> JSON: settings (never the password) + profiles + status
#   POST /vpncli.cgi  enabled,allow_down,active,username,password -> validate, save to uci vpncli, restart
#   POST action=upload&name=..&type=ovpn|wg&content=..  -> vpncli.sh import (whitelist filter), JSON
#   POST action=delete&name=..                     -> vpncli.sh delete
#   POST action=show&name=..                       -> JSON name/type/content of a stored profile (to edit it)
#   POST action=restart                            -> reconnect now
#
# Security: valid web session (CGISID -> /tmp/cgisess_<id> with log_status=login) or 401; POST needs
# X-Requested-With (CSRF); every value is validated before it reaches uci or vpncli.sh. The service password is
# never returned (blank keeps the stored value); a profile (with its keys) only through action=show, to edit it.

D=/data/vpncli
CTL=/usr/sbin/vpncli.sh; [ -x "$CTL" ] || CTL=$D/vpncli.sh
PKG=vpncli
LOG=/tmp/vpncli.log

# lighttpd runs CGIs with a reduced PATH: uci, iptables, ip live in /sbin and /usr/sbin
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

out() {
	printf 'Status: %s\r\nContent-Type: application/json\r\nCache-Control: no-store\r\n\r\n%s\n' "$1" "$2"
	exit 0
}
fail() { out "400 Bad Request" "{\"result\":\"fail\",\"error\":\"$(jstr "$1")\"}"; }

sid="$(printf '%s' "$HTTP_COOKIE" | tr ';' '\n' | sed -n 's/^ *CGISID=\([A-Za-z0-9]*\).*/\1/p' | head -n1)"
if [ -z "$sid" ] || ! grep -q 'log_status=login' "/tmp/cgisess_$sid" 2>/dev/null; then
	out "401 Unauthorized" '{"result":"fail","error":"no_session"}'
fi

get() { uci -q get "$PKG.main.$1"; }
jstr() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr -d '\000-\037'; }
urldecode() { printf '%b' "$(printf '%s' "$1" | sed 's/+/ /g; s/\\/%5C/g; s/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g')"; }
param() { urldecode "$(printf '%s' "$BODY" | tr '&' '\n' | sed -n "s/^$1=//p" | head -n1)"; }
NL='
'
# grep accepts the value if ANY line matches: a newline would smuggle a second value past the check
match() { case "$1" in *"$NL"*) return 1 ;; esac; printf '%s' "$1" | grep -Eq "$2"; }
num() { case "$1" in ''|*[!0-9]*) echo 0 ;; *) echo "$1" ;; esac; }
b01() { case "$1" in 1) echo 1 ;; *) echo 0 ;; esac; }

ST=""
load_status() { ST="$(sh "$CTL" status 2>/dev/null)"; }
sv() { printf '%s\n' "$ST" | sed -n "s/^$1=//p" | head -n1; }
# "<name> <type> <server> <auth>" of one profile, empty if it does not exist
profile() { sh "$CTL" list 2>/dev/null | awk -v n="$1" '$1 == n' | head -n1; }

status_json() {
	load_status
	pw=false; [ -n "$(get password)" ] && pw=true
	wg=false; [ "$(sv wg)" = yes ] && wg=true
	tun=false; [ "$(sv tun)" = yes ] && tun=true
	profs="$(sh "$CTL" list 2>/dev/null | awk '{gsub(/[\\"]/, ""); printf "%s{\"name\":\"%s\",\"type\":\"%s\",\"server\":\"%s\",\"auth\":%s}", (n++ ? "," : ""), $1, $2, $3, ($4 == "1" ? "true" : "false")}')"
	logl=""
	if [ -f "$LOG" ]; then
		logl="$(tail -n 60 "$LOG" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr -d '\r\t' | awk '{printf "%s\"%s\"", (NR>1?",":""), $0}')"
	fi
	printf '{"result":"ok","enabled":%s,"allow_down":%s,"active":"%s","username":"%s","password_set":%s,"wg_supported":%s,"tun_supported":%s,"max_profiles":3,"profiles":[%s],"status":{"state":"%s","lan":"%s","dev":"%s","ip":"%s","server":"%s","dns":"%s","since":"%s","rx":%s,"tx":%s,"log":[%s]}}' \
		"$(b01 "$(get enabled)")" "$(b01 "$(get allow_down)")" "$(jstr "$(get active)")" "$(jstr "$(get username)")" "$pw" \
		"$wg" "$tun" "$profs" \
		"$(jstr "$(sv state)")" "$(jstr "$(sv lan)")" "$(jstr "$(sv dev)")" "$(jstr "$(sv ip)")" "$(jstr "$(sv server)")" \
		"$(jstr "$(sv dns)")" "$(jstr "$(sv since)")" "$(num "$(sv rx)")" "$(num "$(sv tx)")" "$logl"
}

RE_NAME='^[a-z0-9][a-z0-9_-]{0,23}$'
RE_USER='^[A-Za-z0-9._@-]{1,64}$'
RE_PASS='^[A-Za-z0-9!#$%()*+,./:;<=>?@^_{|}~-]{1,128}$'

case "$REQUEST_METHOD" in
GET) out "200 OK" "$(status_json)" ;;
POST) ;;
*) out "405 Method Not Allowed" '{"result":"fail","error":"method"}' ;;
esac

[ -n "$HTTP_X_REQUESTED_WITH" ] || out "403 Forbidden" '{"result":"fail","error":"csrf"}'
len="${CONTENT_LENGTH:-0}"
case "$len" in ''|*[!0-9]*) len=0 ;; esac
# a 16384-byte profile is up to 3x that once url-encoded
[ "$len" -gt 0 ] && [ "$len" -le 49152 ] || fail body
BODY="$(head -c "$len")"

# vpncli.sh answers "ok" or "err=<code>"
ctl_ok() { [ "$1" = ok ] || { e="${1#err=}"; fail "${e:-write}"; }; }
done_ok() { sleep 2; out "200 OK" "$(status_json)"; }
is_active() { [ "$1" = "$(get active)" ]; }

case "$(param action)" in
restart)
	logger -t vpncli "web: restart (from ${REMOTE_ADDR:-?})"
	sh "$CTL" restart >/dev/null 2>&1
	done_ok
	;;
upload)
	name="$(param name)"; type="$(param type)"
	match "$name" "$RE_NAME" || fail name
	case "$type" in ovpn|wg) ;; *) fail type ;; esac
	f=/tmp/vpncli.up.$$
	(umask 077; param content > "$f") || { rm -f "$f"; fail write; }
	r="$(sh "$CTL" import "$name" "$type" "$f" 2>/dev/null | tail -n1)"
	rm -f "$f"
	ctl_ok "$r"
	logger -t vpncli "web: profile $name ($type) uploaded (from ${REMOTE_ADDR:-?})"
	# a new profile changes nothing that runs; the active one is re-read by a restart
	is_active "$name" && sh "$CTL" restart >/dev/null 2>&1
	done_ok
	;;
show)
	name="$(param name)"
	match "$name" "$RE_NAME" || fail name
	set -- $(profile "$name"); [ -n "$1" ] || fail not_found
	c="$(sh "$CTL" show "$name" 2>/dev/null | tr -d '\r' | awk '{gsub(/\\/, "\\\\"); gsub(/"/, "\\\""); gsub(/\t/, "\\t"); printf "%s%s", (NR > 1 ? "\\n" : ""), $0}')"
	out "200 OK" "{\"result\":\"ok\",\"name\":\"$name\",\"type\":\"$2\",\"content\":\"$c\"}"
	;;
delete)
	name="$(param name)"
	match "$name" "$RE_NAME" || fail name
	ctl_ok "$(sh "$CTL" delete "$name" 2>/dev/null | tail -n1)"
	# vpncli.sh refuses the active profile while enabled (in_use): disabled, just forget it
	if is_active "$name"; then uci set $PKG.main.active=''; uci commit $PKG; fi
	logger -t vpncli "web: profile $name deleted (from ${REMOTE_ADDR:-?})"
	done_ok
	;;
'') ;;
*) fail action ;;
esac

en="$(param enabled)"; ad="$(param allow_down)"; act="$(param active)"; user="$(param username)"; pass="$(param password)"

case "$en" in 0|1) ;; *) fail enabled ;; esac
case "$ad" in 0|1) ;; *) fail allow_down ;; esac
prof=""
if [ -n "$act" ]; then
	match "$act" "$RE_NAME" || fail active
	prof="$(profile "$act")"
	[ -n "$prof" ] || fail active
fi
[ -z "$user" ] || match "$user" "$RE_USER" || fail username
[ -z "$pass" ] || match "$pass" "$RE_PASS" || fail password
if [ "$en" = 1 ]; then
	[ -n "$prof" ] || fail no_profile
	set -- $prof
	load_status
	[ "$2" = wg ] && [ "$(sv wg)" != yes ] && fail wg_unsupported
	[ "$2" = ovpn ] && [ "$(sv tun)" != yes ] && fail tun_unsupported
	if [ "$4" = 1 ]; then
		[ -n "$user" ] || fail credentials
		[ -n "$pass" ] || [ -n "$(get password)" ] || fail credentials
	fi
fi

uci -q get $PKG.main >/dev/null || uci set $PKG.main=vpncli
uci set $PKG.main.enabled="$en"
uci set $PKG.main.allow_down="$ad"
uci set $PKG.main.active="$act"
uci set $PKG.main.username="$user"
[ -n "$pass" ] && uci set $PKG.main.password="$pass"
[ -z "$user" ] && uci -q delete $PKG.main.password
uci commit $PKG
logger -t vpncli "web: settings saved enabled=$en allow_down=$ad active=$act user=$user (from ${REMOTE_ADDR:-?})"

sh "$CTL" restart >/dev/null 2>&1
done_ok
