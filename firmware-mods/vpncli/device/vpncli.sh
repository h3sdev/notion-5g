#!/bin/sh
# vpncli.sh - outbound VPN of the Notion 5G ("VPN de salida"): LAN clients browse through an OpenVPN or
# WireGuard tunnel to a commercial VPN (Surfshark); the router's own traffic stays on the normal WAN.
# Contract: firmware-mods/vpncli/DESIGN.md. Run every minute by cron and as a fw3 include:
#   * * * * * /usr/sbin/vpncli.sh check          (firewall.vpncli: type script, path /usr/sbin/vpncli.sh, reload 1)
# Settings in uci (package vpncli, web UI: Router > Advanced > Outbound VPN), profiles in /data/vpncli/profiles.
#
#   vpncli.sh check                    start the tunnel if enabled and not running, apply the rules (again in the
#                                      background as soon as it connects)
#   vpncli.sh                          (fw3 include) apply the rules only
#   vpncli.sh restart                  restart the tunnel, apply now and again once it is connected
#   vpncli.sh stop                     stop the tunnel and remove every rule (network open); uci untouched
#   vpncli.sh status | list            key=value status / one line per profile
#   vpncli.sh import <name> <ovpn|wg> <file> | delete <name>
#   vpncli.sh parse <ovpn|wg> <file>   sanitized profile to stdout (touches nothing: offline tests)
#   vpncli.sh render <name>            only write run.conf / run.wg (+ auth.txt) for <name> (offline tests)
# CGI (lighttpd) and cron run with a reduced PATH: uci, iptables, ip live in /sbin and /usr/sbin
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
# cron runs ocgw.sh and this script in the same second: without -w iptables fails at once on the xtables lock
iptables() { command iptables -w "$@"; }
ip6tables() { command ip6tables -w "$@"; }
D=${VPNCLI_DIR:-/data/vpncli}   # VPNCLI_DIR: offline tests only
PATH=$PATH:$D   # wg / wireguard-go copied by tools/install.sh when the firmware has none
P=$D/profiles
LOG=/tmp/vpncli.log
PIDF=/var/run/vpncli.pid
EXITIF=/var/run/vpncli.exitif
LASTX=/var/run/vpncli.lastexit  # exit LAN flows last used (absent = wan)
LOCK=/var/run/vpncli.lock
# connection state lines of the openvpn log (the last one decides "connected"; kept when the log is rotated)
STATE_RE='Initialization Sequence Completed|process restarting|Restart pause|Connection reset|AUTH_FAILED|SIGUSR1|SIGTERM'
# wg retries a temporary DNS failure 15 times (minutes without WAN data): give up early, cron retries
export WG_ENDPOINT_RESOLUTION_RETRIES=2
FP=/sys/kernel/fastpath/fp_forward/bypass_fastpath
TABLE=751
PRIO=900                        # before mwan3 (1001+, whose stop deletes 1000-3999): its rules would send LAN traffic past the tunnel
SINK=192.0.2.53                 # unroutable DNS target while fail closed: queries must not leak through dnsmasq
OVPN=/usr/sbin/openvpn; [ -x "$OVPN" ] || OVPN=/data/tunvpn/openvpn
TAG=vpncli

cfg() { uci -q get "vpncli.main.$1" 2>/dev/null; }
enabled() { [ "$(cfg enabled)" = 1 ]; }
log() { logger -t $TAG "$*"; echo "$(date '+%Y-%m-%d %H:%M:%S') vpncli: $*" >> $LOG; }
valid_name() { case "$1" in ''|[!a-z0-9]*|*[!a-z0-9_-]*) return 1 ;; esac; [ ${#1} -le 24 ]; }
isip4() { printf '%s' "$1" | grep -Eqx '((25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])'; }

# ---- profile parsers (DESIGN.md section 6: the security boundary; anything not listed is rejected) ----
# Portable awk (busybox, mawk, gawk): no regex intervals, lengths are checked with length().
AWK_COMMON='
function fail(c) { err = c; exit 1 }
function word(w) { gsub(/[^A-Za-z0-9_-]/, "", w); w = substr(w, 1, 32); return w == "" ? "_" : w }
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function num(s, lo, hi) { return s ~ /^[0-9]+$/ && length(s) <= 7 && s + 0 >= lo && s + 0 <= hi }
function lre(s, re, hi) { return s ~ re && length(s) <= hi }
function host(s) { return length(s) <= 253 && s ~ /^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$/ }
function ip4(s,  a, i) {
	if (split(s, a, ".") != 4) return 0
	for (i = 1; i <= 4; i++) if (a[i] !~ /^(0|[1-9][0-9]*)$/ || a[i] + 0 > 255) return 0
	return 1
}
'
AWK_OVPN='
function proto(s) { return s ~ /^(udp|udp4|tcp|tcp4|tcp-client|tcp4-client)$/ }
# between mn and mx arguments, each a number in lo..hi
function nums(mn, mx, lo, hi,  i) {
	if (na < mn || na > mx) return 0
	for (i = 2; i <= n; i++) if (!num(a[i], lo, hi)) return 0
	return 1
}
function emit(s) { out = out s "\n" }
{
	if (length($0) > 512) fail("line")
	l = trim($0)
	if (blk != "") {
		if (l == "" || l ~ /^#/) next
		if (l == "</" blk ">") { if (!begin) fail("block:" blk); blk = ""; emit(l); next }
		if (l ~ /^-----(BEGIN|END) [A-Za-z0-9 ]+-----$/ && length(l) <= 56) { if (l ~ /^-----BEGIN/) begin = 1; emit(l); next }
		if (lre(l, "^[A-Za-z0-9+/=]+$", 76)) { emit(l); next }
		fail("block:" blk)
	}
	if (l == "" || l ~ /^[#;]/) next
	if (l ~ /^</) {
		if (l !~ /^<(ca|cert|key|tls-auth|tls-crypt)>$/) fail("block:" word(l))
		blk = substr(l, 2, length(l) - 2); begin = 0
		if (seen[blk]++) fail("block:" blk)
		emit(l); next
	}
	n = split(l, a, /[ \t]+/); d = a[1]; na = n - 1; ok = 1
	line = d; for (i = 2; i <= n; i++) line = line " " a[i]
	if (length(line) > 254) fail("line")   # openvpn aborts on a config line of 256 bytes (OPTION_LINE_SIZE, with LF)
	if (d ~ /^(client|tls-client|pull|nobind|persist-key|persist-tun|remote-random|fast-io|ping-timer-rem|auth-nocache|float|mute-replay-warnings)$/) ok = na == 0
	else if (d == "proto") ok = na == 1 && proto(a[2])
	else if (d == "remote") ok = na >= 1 && na <= 3 && host(a[2]) && (na < 2 || num(a[3], 1, 65535)) && (na < 3 || proto(a[4])) && ++nr <= 8
	else if (d == "resolv-retry") ok = na == 1 && (a[2] == "infinite" || num(a[2], 0, 86400))
	else if (d == "connect-retry") ok = nums(1, 2, 1, 3600)
	else if (d == "connect-retry-max") ok = nums(1, 1, 1, 1000)
	else if (d == "connect-timeout" || d == "server-poll-timeout") ok = nums(1, 1, 1, 3600)
	else if (d == "tun-mtu") ok = nums(1, 1, 576, 1500)
	else if (d == "tun-mtu-extra") ok = nums(1, 1, 0, 128)
	else if (d == "mssfix") ok = nums(0, 1, 576, 1500)
	else if (d == "ping" || d == "ping-restart") ok = nums(1, 1, 0, 3600)
	else if (d == "keepalive") ok = nums(2, 2, 1, 3600)
	else if (d == "reneg-sec") ok = nums(1, 2, 0, 86400)
	else if (d == "explicit-exit-notify") ok = nums(0, 1, 1, 5)
	else if (d == "remote-cert-tls") ok = na == 1 && a[2] == "server"
	else if (d == "cipher" || d == "data-ciphers-fallback") ok = na == 1 && lre(a[2], "^[A-Za-z0-9-]+$", 32)
	else if (d == "data-ciphers") ok = na == 1 && lre(a[2], "^[A-Za-z0-9:-]+$", 128)
	else if (d == "auth") ok = na == 1 && lre(a[2], "^[A-Za-z0-9-]+$", 16)
	else if (d == "tls-version-min") ok = na == 1 && a[2] ~ /^1\.[0-3]$/
	else if (d == "tls-cipher" || d == "tls-ciphersuites") ok = na == 1 && lre(a[2], "^[A-Za-z0-9:_+-]+$", 256)
	else if (d == "key-direction") ok = na == 1 && a[2] ~ /^[01]$/
	else if (d == "sndbuf" || d == "rcvbuf") ok = nums(1, 1, 0, 4194304)
	else if (d == "dhcp-option") ok = na == 2 && a[2] == "DNS" && ip4(a[3])
	else if (d == "auth-user-pass") { if (!auth++) emit(d); next }
	# script-security/route-delay: stock in some provider exports; dropped (run.conf forces script-security 1, hooks are refused)
	else if (d ~ /^(dev|dev-type|verb|mute|route-nopull|redirect-gateway|redirect-private|block-outside-dns|route|route-ipv6|route-metric|setenv|setenv-safe|script-security|route-delay)$/) next
	else fail("directive:" word(d))
	if (!ok) fail("args:" word(d))
	emit(line)
}
END {
	if (err == "" && blk != "") err = "block:" blk
	if (err == "" && !nr) err = "no_remote"
	if (err == "" && !seen["ca"]) err = "no_ca"
	if (err != "") { print "err=" err; exit 1 }
	printf "%s", out
}'
AWK_WG='
function key(s) { return length(s) == 44 && s ~ /^[A-Za-z0-9+\/]+=$/ }
# IPv4 with optional /lo..32 (none = /32); C = normalized a.b.c.d/n
function cidr4(s, lo,  q) {
	q = 32
	if (index(s, "/")) { q = substr(s, index(s, "/") + 1); s = substr(s, 1, index(s, "/") - 1); if (!num(q, lo, 32)) return 0 }
	C = s "/" (q + 0); return ip4(s)
}
function cidr6(s,  q) {
	if (index(s, "/")) { q = substr(s, index(s, "/") + 1); s = substr(s, 1, index(s, "/") - 1); if (!num(q, 0, 128)) return 0 }
	return s ~ /:/ && s ~ /^[0-9A-Fa-f:.]+$/ && length(s) <= 45
}
function out(k) { if (val[tolower(k)] != "") print k " = " val[tolower(k)] }
BEGIN {
	split("PrivateKey Address DNS MTU", k1, " "); split("PublicKey PresharedKey Endpoint AllowedIPs PersistentKeepalive", k2, " ")
	for (i in k1) { canon[tolower(k1[i])] = k1[i]; ksec[tolower(k1[i])] = "Interface" }
	for (i in k2) { canon[tolower(k2[i])] = k2[i]; ksec[tolower(k2[i])] = "Peer" }
}
{
	if (length($0) > 512) fail("line")
	l = trim($0)
	if (l == "" || l ~ /^[#;]/) next
	if (l ~ /^\[.*\]$/) {
		s = trim(substr(l, 2, length(l) - 2)); ls = tolower(s)
		if (ls == "peer") { if (np++) fail("wg_peers"); sec = "Peer" }
		else if (ls == "interface") { if (ni++) fail("wg_section:Interface"); sec = "Interface" }
		else fail("wg_section:" word(s))
		next
	}
	e = index(l, "="); k = e ? trim(substr(l, 1, e - 1)) : l; v = trim(substr(l, e + 1)); lk = tolower(k)
	if (!e || !(lk in canon) || ksec[lk] != sec || (lk in val)) fail("wg_key:" word(k))
	k = canon[lk]; ok = 1
	if (k == "PrivateKey" || k == "PublicKey" || k == "PresharedKey") ok = key(v)
	else if (k == "MTU") ok = num(v, 1280, 1500)
	else if (k == "PersistentKeepalive") ok = num(v, 0, 65535)
	else if (k == "Endpoint") { e = match(v, /:[0-9]+$/); ok = e > 1 && host(substr(v, 1, e - 1)) && num(substr(v, e + 1), 1, 65535) }
	else if (k == "Address") {
		n = split(v, p, ","); v = ""
		for (i = 1; i <= n; i++) { x = trim(p[i]); if (cidr4(x, 1)) { if (v == "") v = C } else if (!cidr6(x)) ok = 0 }
		if (v == "") ok = 0
	} else if (k == "DNS") {
		n = split(v, p, ","); v = ""; sep = ""
		for (i = 1; i <= n; i++) { x = trim(p[i]); if (ip4(x)) { v = v sep x; sep = ", " } else if (x !~ /^[A-Za-z0-9.:-]+$/) ok = 0 }
	} else if (k == "AllowedIPs") {
		n = split(v, p, ","); all = 0
		for (i = 1; i <= n; i++) { x = trim(p[i]); if (cidr4(x, 0)) { if (C == "0.0.0.0/0") all = 1 } else if (!cidr6(x)) ok = 0 }
		if (ok && !all) fail("wg_allowedips")
		v = "0.0.0.0/0"
	}
	if (!ok) fail("wg_key:" k)
	val[lk] = v
}
END {
	if (err == "" && ni != 1) err = "wg_section:Interface"
	if (err == "" && np != 1) err = "wg_peers"
	split("PrivateKey Address PublicKey Endpoint AllowedIPs", r, " ")
	for (i = 1; i <= 5 && err == ""; i++) if (!(tolower(r[i]) in val)) err = "wg_missing:" r[i]
	if (err != "") { print "err=" err; exit 1 }
	if (!("persistentkeepalive" in val)) val["persistentkeepalive"] = 25
	print "[Interface]"; out("PrivateKey"); out("Address"); out("DNS"); out("MTU")
	print "[Peer]"; out("PublicKey"); out("PresharedKey"); out("Endpoint"); out("AllowedIPs"); out("PersistentKeepalive")
}'

# sanitize <ovpn|wg> <file>: sanitized profile on stdout, or err=<code> and status 1
sanitize() {
	case "$1" in ovpn) prog=$AWK_OVPN ;; wg) prog=$AWK_WG ;; *) echo "err=type"; return 1 ;; esac
	s=$(wc -c 2>/dev/null < "$2") || s=0
	[ "$s" -ge 1 ] && [ "$s" -le 16384 ] || { echo "err=size"; return 1; }
	# control characters other than tab/CR/LF (grep would treat a NUL as a line end)
	[ "$(tr -dc '\000-\010\013\014\016-\037\177' < "$2" | wc -c)" = 0 ] || { echo "err=line"; return 1; }
	tr -d '\r' < "$2" | awk "$AWK_COMMON$prog"
}

# ---- profiles ----
ptype() { # type of profile $1 (default: the active one): ovpn | wg | empty
	n=${1-$(cfg active)}
	valid_name "$n" || return 0
	if [ -f "$P/$n.ovpn" ]; then echo ovpn; elif [ -f "$P/$n.conf" ]; then echo wg; fi
}
pfile() { [ "$(ptype "$1")" = wg ] && echo "$P/$1.conf" || echo "$P/$1.ovpn"; }

import() {
	valid_name "$1" || { echo "err=name"; return 1; }
	case "$2" in ovpn) ext=ovpn; other=conf ;; wg) ext=conf; other=ovpn ;; *) echo "err=type"; return 1 ;; esac
	mkdir -p "$P" && chmod 700 "$D" "$P" || { echo "err=write"; return 1; }
	tmp=$P/.$1.tmp
	if ! ( umask 077; sanitize "$2" "$3" > "$tmp" ); then
		head -n1 "$tmp"; rm -f "$tmp"; return 1
	fi
	if [ -z "$(ptype "$1")" ] && [ "$(ls "$P" | grep -c -e '\.ovpn$' -e '\.conf$')" -ge 3 ]; then
		rm -f "$tmp"; echo "err=limit"; return 1
	fi
	mv -f "$tmp" "$P/$1.$ext" || { rm -f "$tmp"; echo "err=write"; return 1; }
	rm -f "$P/$1.$other"
	echo ok
}

delete() {
	valid_name "$1" || { echo "err=name"; return 1; }
	[ -n "$(ptype "$1")" ] || { echo "err=not_found"; return 1; }
	enabled && [ "$(cfg active)" = "$1" ] && { echo "err=in_use"; return 1; }
	rm -f "$P/$1.ovpn" "$P/$1.conf"
	echo ok
}

list() {
	for f in "$P"/*.ovpn "$P"/*.conf; do
		[ -f "$f" ] || continue
		n=${f##*/}; n=${n%.*}
		case "$f" in
		*.ovpn)
			pr=$(sed -n 's/^proto //p' "$f" | head -n1)
			set -- $(sed -n 's/^remote //p' "$f" | head -n1)
			pr=${3:-${pr:-udp}}; case "$pr" in tcp*) pr=tcp ;; *) pr=udp ;; esac
			a=0; grep -qx 'auth-user-pass' "$f" && a=1
			echo "$n ovpn $1:${2:-1194}/$pr $a" ;;
		*) echo "$n wg $(sed -n 's/^Endpoint = //p' "$f")/udp 0" ;;
		esac
	done | sort
}

# render <name>: run.conf (+ auth.txt) or run.wg from the profile, filtered again; nothing is started
render() {
	t=$(ptype "$1"); [ -n "$t" ] || return 1
	body=$(sanitize "$t" "$(pfile "$1")") || { log "profile $1 rejected: $body"; return 1; }
	umask 077
	if [ "$t" = wg ]; then
		printf '%s\n' "$body" | grep -v -e '^Address = ' -e '^DNS = ' -e '^MTU = ' > "$D/run.wg"
		return
	fi
	auth=0; printf '%s\n' "$body" | grep -qx 'auth-user-pass' && auth=1
	{
		printf '%s\n' "$body" | grep -vx 'auth-user-pass'
		# forced last (DESIGN.md 5.7): our device, no pushed routes, no scripts
		echo "dev tun1"
		echo "dev-type tun"
		echo "route-nopull"
		echo 'pull-filter ignore "redirect-gateway"'
		echo 'pull-filter ignore "route-ipv6"'
		echo 'pull-filter ignore "ifconfig-ipv6"'
		echo "nobind"
		echo "persist-tun"
		echo "persist-key"
		echo "resolv-retry infinite"
		echo "script-security 1"
		[ $auth = 1 ] && echo "auth-user-pass auth.txt"
		echo "verb 3"
		echo "mute 20"
	} > "$D/run.conf.tmp" && mv "$D/run.conf.tmp" "$D/run.conf"
	if [ $auth = 1 ]; then
		printf '%s\n%s\n' "$(cfg username)" "$(cfg password)" > "$D/auth.txt"
	else
		rm -f "$D/auth.txt"
	fi
}

# ---- tunnels ----
# TUN device: same logic as tunvpn.sh load_module (kernel tun, tun.ko, or tunlite.ko of the one matching build)
TUNLITE_KERNEL='5.4.288+ (jenkins@sh-lin03) .* #1 SMP PREEMPT Wed Aug 19 11:26:06 UTC 2026'
load_module() {
	grep -q ' tun$' /proc/misc && return 0
	K=/lib/modules/$(uname -r)
	[ -f "$K/tun.ko" ] && insmod "$K/tun.ko" && return 0
	grep -q "$TUNLITE_KERNEL" /proc/version || { log "no TUN support in this kernel"; return 1; }
	for m in "$K/tunlite.ko" /data/tunvpn/tunlite.ko; do [ -f "$m" ] && insmod "$m" && return 0; done
	log "no TUN support: kernel without CONFIG_TUN and no tunlite.ko"; return 1
}
tun_dev() { load_module && { [ -c /dev/net/tun ] || { mkdir -p /dev/net; mknod /dev/net/tun c 10 200; }; }; }
wg_ok() {
	command -v wg >/dev/null || return 1
	[ -d /sys/module/wireguard ] || { ip link add vpnc_t type wireguard 2>/dev/null && ip link del vpnc_t; } ||
		command -v wireguard-go >/dev/null
}
# kernel WireGuard, else userspace wireguard-go on /dev/net/tun (5.4 has none in-tree); "ip link del wgcli" ends
# both. Foreground mode in the background: its errors go to $LOG (daemon mode prints a misleading kmod banner).
# 9>&-: the daemon must not keep the flock. GOMEMLIMIT: 96 MB of RAM, keep the Go heap small
wg_link() {
	ip link add wgcli type wireguard 2>/dev/null && return 0
	tun_dev || return 1
	WG_PROCESS_FOREGROUND=1 GOMEMLIMIT=12MiB LOG_LEVEL=error wireguard-go wgcli </dev/null >>$LOG 2>&1 9>&- &
	for i in 1 2 3 4 5; do [ -S /var/run/wireguard/wgcli.sock ] && return 0; sleep 1; done
	log "wireguard-go did not start"; return 1
}
devof() { [ "$1" = wg ] && echo wgcli || echo tun1; }
# the pid must still be our openvpn: after a crash the pid can belong to another process
ovpn_running() { _p=$(cat "$PIDF" 2>/dev/null) && grep -q "$D/run.conf" /proc/$_p/cmdline 2>/dev/null; }
running() { if [ "$1" = wg ]; then [ -d /sys/class/net/wgcli ]; else ovpn_running; fi; }
wg_fresh() { # latest handshake younger than 180 s
	h=$(wg show wgcli latest-handshakes 2>/dev/null | awk '{print $2; exit}')
	[ -n "$h" ] && [ "$h" -gt 0 ] && [ $(( $(date +%s) - h )) -lt 180 ]
}
connected() { # $1 = type
	running "$1" || return 1
	[ "$1" = wg ] && { wg_fresh; return; }
	grep -E "$STATE_RE" $LOG 2>/dev/null |
		tail -n1 | grep -q 'Initialization Sequence Completed' &&
		[ -n "$(ip -4 -o addr show dev tun1 2>/dev/null)" ]
}

start_tunnel() {
	n=$(cfg active); t=$(ptype "$n")
	[ -n "$t" ] || { log "no active profile"; return 1; }
	running "$t" && return 0
	mkdir -p "$D" && chmod 700 "$D"
	render "$n" || return 1
	if [ "$t" = wg ]; then
		wg_ok || { log "WireGuard is not available on this firmware (wg + kernel WireGuard or wireguard-go)"; return 1; }
		f=$P/$n.conf
		a=$(sed -n 's/^Address = //p' "$f"); m=$(sed -n 's/^MTU = //p' "$f")
		if wg_link && wg setconf wgcli "$D/run.wg" && ip addr add "$a" dev wgcli &&
			ip link set wgcli mtu "${m:-1420}" up; then
			log "wireguard up ($n)"
		else
			ip link del wgcli 2>/dev/null; log "wireguard failed to start ($n)"; return 1
		fi
	else
		tun_dev || return 1
		"$OVPN" --config "$D/run.conf" --cd "$D" --daemon vpncli --writepid "$PIDF" --log-append $LOG 9>&- ||
			{ log "openvpn failed to start ($n)"; return 1; }
		log "openvpn started ($n)"
	fi
}

stop_tunnel() {
	if ovpn_running; then
		kill "$(cat "$PIDF")"
		for i in 1 2 3 4 5; do ovpn_running || break; sleep 1; done
	fi
	# still running, or an openvpn whose pid is not in the pid file: it would keep tun1 busy
	for c in /proc/[0-9]*/cmdline; do
		case "$({ tr '\0' ' ' < "$c"; } 2>/dev/null)" in *"--config $D/run.conf "*) c=${c#/proc/}; kill -9 "${c%/cmdline}" 2>/dev/null ;; esac
	done
	rm -f "$PIDF"
	ip link del wgcli 2>/dev/null
	return 0
}

# DNS for the clients: WireGuard DNS; OpenVPN pushed dhcp-option DNS (last PUSH_REPLY), else the profile's
dns_of() { # $1 = type
	f=$(pfile "$(cfg active)")
	if [ "$1" = wg ]; then
		x=$(sed -n 's/^DNS = //p' "$f" | cut -d, -f1)
	else
		x=$(grep 'PUSH_REPLY' $LOG 2>/dev/null | tail -n1 | tr -d "'" | tr ',' '\n' | sed -n 's/^dhcp-option DNS //p' | head -n1)
		isip4 "$x" || x=$(sed -n 's/^dhcp-option DNS //p' "$f" 2>/dev/null | head -n1)
	fi
	isip4 "$x" && echo "$x"
}

# ---- routing and firewall (DESIGN.md section 5) ----
# setchain <cmd> <table> <chain> <rule>...: create the chain and refill it only when its content differs
# (rules written the way "iptables -S" prints them, so an unchanged chain is never flushed)
setchain() {
	_c=$1; _t=$2; _ch=$3; shift 3   # not c/t: ash functions share the caller's variables (apply_locked's t)
	want=$(for r in "$@"; do echo "-A $_ch $r"; done)
	[ "$($_c -t $_t -S $_ch 2>/dev/null | grep -v '^-N')" = "$want" ] && return 0
	$_c -t $_t -N $_ch 2>/dev/null; $_c -t $_t -F $_ch
	for r in "$@"; do $_c -t $_t -A $_ch $r; done
}
# tunnel side closed on INPUT whenever the feature is on, connected or not (fw3 input default is ACCEPT)
input_drop() {
	setchain iptables filter VPNCLI_IN "-m conntrack --ctstate RELATED,ESTABLISHED -j RETURN" "-j DROP"
	for d in tun1 wgcli; do iptables -C INPUT -i $d -j VPNCLI_IN 2>/dev/null || iptables -I INPUT 1 -i $d -j VPNCLI_IN; done
}
# flush conntrack once when LAN traffic changes exit, so old flows do not keep the old NAT address (as fw3 does)
newexit() {
	[ "$(cat $LASTX 2>/dev/null || echo wan)" = "$1" ] && return 0
	[ -w /proc/net/nf_conntrack ] && echo f > /proc/net/nf_conntrack
	echo "$1" > $LASTX
}
# teardown [keepin]: remove every rule (keepin: all but the INPUT drop)
teardown() {
	was=0; iptables -C FORWARD -i br-lan -j VPNCLI_FWD 2>/dev/null && was=1
	rm -f $EXITIF
	ip route flush table $TABLE 2>/dev/null
	while ip rule del priority $PRIO 2>/dev/null; do :; done
	for d in tun1 wgcli; do
		[ "$1" = keepin ] || while iptables -D INPUT -i $d -j VPNCLI_IN 2>/dev/null; do :; done
		while iptables -t nat -D POSTROUTING -o $d -j VPNCLI_NAT 2>/dev/null; do :; done
	done
	while iptables -D FORWARD -i br-lan -j VPNCLI_FWD 2>/dev/null; do :; done
	while ip6tables -D FORWARD -i br-lan -j VPNCLI_FWD 2>/dev/null; do :; done
	while ip6tables -D INPUT -i br-lan -j VPNCLI_DNS6 2>/dev/null; do :; done
	while iptables -D forwarding_rule -j VPNCLI_ACC 2>/dev/null; do :; done
	while iptables -t mangle -D FORWARD -j VPNCLI_MSS 2>/dev/null; do :; done
	while iptables -t nat -D PREROUTING -i br-lan -j VPNCLI_DNS 2>/dev/null; do :; done
	for c in filter:VPNCLI_FWD filter:VPNCLI_ACC nat:VPNCLI_NAT nat:VPNCLI_DNS mangle:VPNCLI_MSS; do
		iptables -t ${c%:*} -F ${c#*:} 2>/dev/null; iptables -t ${c%:*} -X ${c#*:} 2>/dev/null
	done
	[ "$1" = keepin ] || { iptables -F VPNCLI_IN 2>/dev/null; iptables -X VPNCLI_IN 2>/dev/null; }
	for c in VPNCLI_FWD VPNCLI_DNS6; do ip6tables -F $c 2>/dev/null; ip6tables -X $c 2>/dev/null; done
	# fastpath back on, unless the captive portal or the network parameter ("all connections") needs it off
	[ $was = 1 ] && [ -f $FP ] && [ "$(uci -q get omnicapgw.main.enabled)" != 1 ] &&
		[ ! -f /var/run/netparam.fastpath ] && echo 0 > $FP
	return 0
}

apply_locked() {
	t=$(ptype); DEV=$(devof "$t")
	if ! enabled; then mode=open
	elif [ -n "$t" ] && connected "$t"; then mode=vpn
	elif [ "$(cfg allow_down)" = 1 ]; then mode=open
	else mode=blocked; fi
	if [ $mode = open ]; then
		k=; enabled && { input_drop; k=keepin; }
		# fast path for the fw3 include on a unit where the feature is off: nothing to remove
		{ iptables -C FORWARD -i br-lan -j VPNCLI_FWD 2>/dev/null || ip rule show | grep -q "^$PRIO:" || [ -f $EXITIF ] ||
			{ [ -z "$k" ] && iptables -C INPUT -i tun1 -j VPNCLI_IN 2>/dev/null; }; } && teardown $k
		newexit wan; return 0
	fi
	# close first: kill switch, policy routing, fastpath off
	for d in tun1 wgcli; do [ $d = $DEV ] || while iptables -t nat -D POSTROUTING -o $d -j VPNCLI_NAT 2>/dev/null; do :; done; done
	setchain iptables filter VPNCLI_FWD "-o br-lan -j RETURN" "-o $DEV -j RETURN" "-j REJECT --reject-with icmp-port-unreachable"
	iptables -C FORWARD -i br-lan -j VPNCLI_FWD 2>/dev/null || iptables -I FORWARD 1 -i br-lan -j VPNCLI_FWD
	setchain ip6tables filter VPNCLI_FWD "-o br-lan -j RETURN" "-j REJECT --reject-with icmp6-port-unreachable" 2>/dev/null
	ip6tables -C FORWARD -i br-lan -j VPNCLI_FWD 2>/dev/null || ip6tables -I FORWARD 1 -i br-lan -j VPNCLI_FWD 2>/dev/null
	# DNS to the router over IPv6 would be resolved by dnsmasq over the WAN: refuse it, clients fall back to IPv4 (5.4)
	setchain ip6tables filter VPNCLI_DNS6 "-p udp -m udp --dport 53 -j REJECT --reject-with icmp6-port-unreachable" \
		"-p tcp -m tcp --dport 53 -j REJECT --reject-with tcp-reset" 2>/dev/null
	ip6tables -C INPUT -i br-lan -j VPNCLI_DNS6 2>/dev/null || ip6tables -I INPUT 1 -i br-lan -j VPNCLI_DNS6 2>/dev/null
	[ -f $FP ] && echo 1 > $FP
	[ "$(ip rule show | grep -c "^$PRIO:")" = 1 ] || {
		while ip rule del priority $PRIO 2>/dev/null; do :; done
		ip rule add iif br-lan lookup $TABLE priority $PRIO
	}
	ip route replace unreachable default metric 65535 table $TABLE 2>/dev/null ||
		{ [ -f /var/run/vpncli.nounreach ] || { : > /var/run/vpncli.nounreach; log "ip refuses unreachable routes: LAN closed by the firewall only"; }; }
	input_drop
	if iptables -S forwarding_rule >/dev/null 2>&1; then
		setchain iptables filter VPNCLI_ACC "-i br-lan -o $DEV -j ACCEPT" "-i $DEV -o br-lan -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT"
		iptables -C forwarding_rule -j VPNCLI_ACC 2>/dev/null || iptables -A forwarding_rule -j VPNCLI_ACC
	else
		log "no forwarding_rule chain: LAN stays closed"
	fi
	setchain iptables nat VPNCLI_NAT "-j MASQUERADE"
	iptables -t nat -C POSTROUTING -o $DEV -j VPNCLI_NAT 2>/dev/null || iptables -t nat -I POSTROUTING 1 -o $DEV -j VPNCLI_NAT
	setchain iptables mangle VPNCLI_MSS "-o $DEV -p tcp -m tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu" \
		"-i $DEV -p tcp -m tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu"
	iptables -t mangle -C FORWARD -j VPNCLI_MSS 2>/dev/null || iptables -t mangle -I FORWARD 1 -j VPNCLI_MSS
	dns=$(dns_of "$t"); [ $mode = blocked ] && [ -z "$dns" ] && dns=$SINK
	if [ -n "$dns" ]; then
		setchain iptables nat VPNCLI_DNS "-p udp -m udp --dport 53 -j DNAT --to-destination $dns" \
			"-p tcp -m tcp --dport 53 -j DNAT --to-destination $dns"
	else
		setchain iptables nat VPNCLI_DNS
	fi
	iptables -t nat -C PREROUTING -i br-lan -j VPNCLI_DNS 2>/dev/null || iptables -t nat -A PREROUTING -i br-lan -j VPNCLI_DNS
	if [ $mode = vpn ]; then
		ip route replace default dev $DEV table $TABLE
		[ "$(cat $EXITIF 2>/dev/null)" = $DEV ] || { echo $DEV > $EXITIF.tmp && mv $EXITIF.tmp $EXITIF; }
		newexit $DEV
	else
		rm -f $EXITIF
		for d in tun1 wgcli; do ip route del default dev $d table $TABLE 2>/dev/null; done
	fi
	return 0
}
# locked <cmd>...: cron, fw3 and the CGI may run at the same time (two unlocked starts = two openvpn on tun1)
locked() {
	if command -v flock >/dev/null; then
		( flock 9; "$@" ) 9>$LOCK
	elif command -v lock >/dev/null; then
		lock $LOCK; "$@"; lock -u $LOCK
	else
		"$@"
	fi
}
apply() { locked apply_locked; }
# apply again as soon as the tunnel connects: otherwise the LAN keeps its pre-connection mode (open with
# allow_down=1, blocked with 0) until the next cron check, up to 60 s. Background and outside the lock (never
# call it inside locked). Gives up after ~54 s without applying (a stop meanwhile must stay stopped; the next
# check takes over), so at most 2-3 waiters live at once and their applies are idempotent.
apply_when_up() {
	( t=$(ptype); i=0; while [ $i -lt 27 ]; do sleep 2; connected "$t" && { apply; break; }; i=$((i + 1)); done ) \
		</dev/null >/dev/null 2>&1 &
}

status() {
	en=0; enabled && en=1
	ad=0; [ "$(cfg allow_down)" = 1 ] && ad=1
	act=$(cfg active); valid_name "$act" || act=
	t=$(ptype "$act"); dev=; [ -n "$t" ] && dev=$(devof "$t")
	tun=no; grep -q ' tun$' /proc/misc && tun=yes
	wg=no; wg_ok && wg=yes
	if [ $en = 0 ]; then st=off
	elif [ -z "$t" ]; then st=noprofile
	elif [ "$t" = wg -a $wg = no ] || [ "$t" = ovpn -a $tun = no ]; then st=unsupported
	elif ! running "$t"; then st=down
	elif connected "$t"; then st=connected
	else st=connecting; fi
	lan=open
	if iptables -C FORWARD -i br-lan -j VPNCLI_FWD 2>/dev/null; then lan=blocked; [ -f $EXITIF ] && lan=vpn; fi
	ip= server= dns= since= rx=0 tx=0
	if [ -n "$dev" ] && [ -d /sys/class/net/$dev ]; then
		ip=$(ip -4 -o addr show dev $dev 2>/dev/null | awk '{print $4; exit}')
		rx=$(cat /sys/class/net/$dev/statistics/rx_bytes 2>/dev/null || echo 0)
		tx=$(cat /sys/class/net/$dev/statistics/tx_bytes 2>/dev/null || echo 0)
	fi
	if [ "$t" = wg ]; then
		[ -n "$dev" ] && [ -d /sys/class/net/wgcli ] && server=$(wg show wgcli endpoints 2>/dev/null | awk '$2 != "(none)" {print $2; exit}')
		[ $st = connected ] && since=$(grep 'vpncli: wireguard up' $LOG 2>/dev/null | tail -n1 | cut -c1-19)
	elif [ -n "$t" ] && ovpn_running; then
		server=$(grep -e 'link remote:' -e 'Peer Connection Initiated' $LOG 2>/dev/null | tail -n1 | sed -n 's/.*\[AF_INET\]\([0-9.]*:[0-9]*\).*/\1/p')
		[ $st = connected ] && since=$(grep 'Initialization Sequence Completed' $LOG | tail -n1 | cut -c1-19)
	fi
	[ $lan = vpn ] && dns=$(dns_of "$t")
	printf 'enabled=%s\nallow_down=%s\nactive=%s\ntype=%s\ntun=%s\nwg=%s\nstate=%s\nlan=%s\ndev=%s\nip=%s\nserver=%s\ndns=%s\nsince=%s\nrx=%s\ntx=%s\n' \
		$en $ad "$act" "$t" $tun $wg $st $lan "$dev" "$ip" "$server" "$dns" "$since" "${rx:-0}" "${tx:-0}"
}

case "$1" in
'')
	# fw3 include (no exit here: fw3 may run the includes in one shell)
	apply ;;
check)
	enabled || exit 0
	locked eval 'start_tunnel; apply_locked'
	t=$(ptype); running "$t" && ! connected "$t" && apply_when_up   # just started or reconnecting
	# stale WireGuard handshake: resolve the endpoint name again (after apply: the lookup may be slow)
	if [ "$(ptype)" = wg ] && [ -d /sys/class/net/wgcli ] && ! wg_fresh; then
		f=$(pfile "$(cfg active)")
		log "wireguard: no handshake in 180 s, resolving $(sed -n 's/^Endpoint = //p' "$f") again"
		wg set wgcli peer "$(sed -n 's/^PublicKey = //p' "$f")" endpoint "$(sed -n 's/^Endpoint = //p' "$f")" 2>/dev/null
	fi
	# rotate in place: openvpn keeps the file open (--log-append), a mv would leave it writing to a deleted file;
	# the last state line and PUSH_REPLY go first, connected() and dns_of() read them
	[ -f $LOG ] && [ "$(wc -c < $LOG)" -gt 262144 ] &&
		{ grep -E "$STATE_RE" $LOG | tail -n1; grep PUSH_REPLY $LOG | tail -n1; tail -c 65536 $LOG | sed 1d; } > $LOG.1 &&
		cat $LOG.1 > $LOG; rm -f $LOG.1
	;;
restart)
	locked eval 'stop_tunnel; enabled && start_tunnel; apply_locked'
	if enabled; then apply_when_up; fi   # without holding up the CGI (exit 0 when disabled)
	;;
stop) locked eval 'stop_tunnel; teardown; newexit wan'; log "stopped, rules removed" ;;
status) status ;;
list) list ;;
import) import "$2" "$3" "$4" ;;
delete) delete "$2" ;;
show) valid_name "$2" && [ -n "$(ptype "$2")" ] && cat "$(pfile "$2")" || { echo "err=not_found"; exit 1; } ;;
parse) sanitize "$2" "$3" ;;
render) mkdir -p "$D" && chmod 700 "$D" && render "$2" ;;
*) echo "usage: $0 check|restart|stop|status|list|import|delete|parse|render" >&2; exit 2 ;;
esac
