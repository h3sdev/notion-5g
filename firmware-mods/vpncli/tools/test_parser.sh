#!/bin/sh
# Offline tests of vpncli.sh (parse / import / delete / list / render): run on a PC, never on the router.
#   sh firmware-mods/vpncli/tools/test_parser.sh
# Runs the suite twice: with busybox applets (as on the device) when busybox is installed, and with the
# system tools. A copy of vpncli.sh gets a PATH with a fake uci (answers from VPNCLI_T_<key>).
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$HERE/../device/vpncli.sh
TD=$HERE/testdata
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FAILS=0; N=0

mkdir -p "$T/bin"
cat > "$T/bin/uci" <<'EOF'
#!/bin/sh
# fake uci: "uci -q get vpncli.main.<key>" -> $VPNCLI_T_<key>
[ "$1" = -q ] && shift
[ "$1" = get ] || exit 1
case "$2" in vpncli.main.*) eval "v=\${VPNCLI_T_${2#vpncli.main.}-}"; [ -n "$v" ] && echo "$v" ;; esac
EOF
chmod +x "$T/bin/uci"
for c in logger; do printf '#!/bin/sh\n:\n' > "$T/bin/$c"; chmod +x "$T/bin/$c"; done
# fake iptables / ip6tables / ip for apply: every table empty, changes logged to $T/fw
for c in iptables ip6tables ip; do
	printf '#!/bin/sh\n[ "$1" = -w ] && shift || echo "%s $*" >> "%s/nowait"\ncase " $* " in *" -C "*|*" -S "*|*" -D "*|*" del "*) exit 1 ;; *" show"*) exit 0 ;; esac\necho "%s $*" >> "%s/fw"\n' "$c" "$T" "$c" "$T" > "$T/bin/$c"
	chmod +x "$T/bin/$c"
done

ok() { N=$((N + 1)); }
bad() { N=$((N + 1)); FAILS=$((FAILS + 1)); echo "FAIL [$MODE] $*"; }
# expect <first output line> <description> <args...>
expect() {
	want=$1; what=$2; shift 2
	got=$(VPNCLI_DIR=$T/d $SH "$S" "$@" 2>&1 | head -n1)
	[ "$got" = "$want" ] && ok || bad "$what: want '$want' got '$got'"
}
# ovpn fixture with $1 inserted after line 3 (printf %b: \r \t \001 allowed)
mk() { tr -d '\r' < "$TD/surfshark-co-bog.ovpn" > "$T/g"; { sed -n 1,3p "$T/g"; printf '%b\n' "$1"; sed 1,3d "$T/g"; } > "$T/x.ovpn"; }
mkwg() { printf '%b\n' "$1" > "$T/x.conf"; }
GOODWG=$(cat "$TD/surfshark-co-bog.conf")

suite() {
	rm -rf "$T/d"
	S=$T/vpncli-$MODE.sh
	mkdir -p "$T/run"
	sed -e "s#^export PATH=.*#export PATH=$T/bin:$TOOLS#" -e "s#/var/run/#$T/run/#g" -e "s#^LOG=.*#LOG=$T/vpncli.log#" "$SRC" > "$S"
	OV=$TD/surfshark-co-bog.ovpn

	# --- accepted: stock Surfshark profile, meaning unchanged (only dev/verb/comments dropped, CRLF -> LF)
	out=$(VPNCLI_DIR=$T/d $SH "$S" parse ovpn "$OV")
	exp=$(tr -d '\r' < "$OV" | grep -v -e '^#' -e '^$' -e '^dev tun$' -e '^verb ')
	[ "$out" = "$exp" ] && ok || bad "surfshark ovpn changed"
	[ -d "$T/d" ] && bad "parse created VPNCLI_DIR" || ok
	printf '%s\n' "$out" > "$T/s.ovpn"
	again=$(VPNCLI_DIR=$T/d $SH "$S" parse ovpn "$T/s.ovpn")
	[ "$again" = "$out" ] && ok || bad "ovpn sanitize not idempotent"

	out=$(VPNCLI_DIR=$T/d $SH "$S" parse wg "$TD/surfshark-co-bog.conf")
	printf '%s\n' "$out" | grep -qx 'Endpoint = co-bog.prod.surfshark.com:51820' && ok || bad "wg endpoint"
	printf '%s\n' "$out" | grep -qx 'DNS = 162.252.172.57, 149.154.159.92' && ok || bad "wg dns"
	printf '%s\n' "$out" | grep -qx 'Address = 10.14.0.2/16' && ok || bad "wg address"
	printf '%s\n' "$out" | grep -qx 'PersistentKeepalive = 25' && ok || bad "wg keepalive default"
	[ "$(printf '%s\n' "$out" | grep -c ' = ')" = 7 ] && ok || bad "wg line count: $out"
	mkwg "[interface]\nprivatekey=$(printf '%s\n' "$GOODWG" | sed -n 's/^PrivateKey = //p')\naddress = 10.14.0.2, fd00::2/64\n[PEER]\npublickey = $(printf '%s\n' "$GOODWG" | sed -n 's/^PublicKey = //p')\nendpoint = 1.2.3.4:51820\nallowedips = 0.0.0.0/0, ::/0\nPresharedKey = $(printf '%s\n' "$GOODWG" | sed -n 's/^PublicKey = //p')"
	out=$(VPNCLI_DIR=$T/d $SH "$S" parse wg "$T/x.conf")
	printf '%s\n' "$out" | grep -qx 'Address = 10.14.0.2/32' && printf '%s\n' "$out" | grep -q '^PresharedKey = ' &&
		printf '%s\n' "$out" | grep -qx 'AllowedIPs = 0.0.0.0/0' && ok || bad "wg lower-case keys / ipv6 dropped: $out"

	# --- ovpn: every hook / dangerous directive rejected
	for d in up down route-up route-pre-down ipchange tls-verify auth-user-pass-verify client-connect client-disconnect \
		learn-address plugin management management-client config cd chroot user group daemon log \
		log-append status writepid iproute ifconfig ifconfig-ipv6 socks-proxy http-proxy pkcs11-providers pkcs12 \
		cryptoapicert comp-lzo compress tmp-dir lladdr engine ca cert key tls-auth tls-crypt askpass auth-user-pass-optional \
		pull-filter push route-up-delay up-delay x509-username-field; do
		mk "$d /tmp/evil.sh"; expect "err=directive:$d" "ovpn $d" parse ovpn "$T/x.ovpn"
	done
	# script-security / route-delay (Surfshark manual-setup export) are dropped, not refused
	mk "script-security 2\nroute-delay 5"; out=$(VPNCLI_DIR=$T/d $SH "$S" parse ovpn "$T/x.ovpn")
	printf '%s\n' "$out" | grep -q -e '^script-security' -e '^route-delay' -e '^err=' && bad "script-security/route-delay not dropped: $out" || ok
	# --- smuggling
	mk "remote a.example.com 1194\rup /tmp/evil.sh"; expect "err=args:remote" "CR inside a line" parse ovpn "$T/x.ovpn"
	mk "\rup /tmp/evil.sh"; expect "err=directive:up" "CR at line start" parse ovpn "$T/x.ovpn"
	mk " \t up /tmp/evil.sh"; expect "err=directive:up" "leading blanks" parse ovpn "$T/x.ovpn"
	mk "UP /tmp/evil.sh"; expect "err=directive:UP" "upper case" parse ovpn "$T/x.ovpn"
	mk "--up /tmp/evil.sh"; expect "err=directive:--up" "leading --" parse ovpn "$T/x.ovpn"
	mk "--script-security 2"; expect "err=directive:--script-security" "--script-security" parse ovpn "$T/x.ovpn"
	mk "client\001"; expect "err=line" "control character" parse ovpn "$T/x.ovpn"
	mk "client\000"; expect "err=line" "NUL byte" parse ovpn "$T/x.ovpn"
	mk "# $(head -c 600 /dev/zero | tr '\0' a)"; expect "err=line" "line > 512" parse ovpn "$T/x.ovpn"
	mk "tls-cipher $(head -c 244 /dev/zero | tr '\0' A)"; expect "err=line" "directive line > 254 (openvpn limit)" parse ovpn "$T/x.ovpn"
	mk "tls-cipher $(head -c 243 /dev/zero | tr '\0' A)"; expect "client" "directive line of 254" parse ovpn "$T/x.ovpn"
	mk "<cert>\n-----BEGIN CERTIFICATE-----\nup /tmp/evil.sh\n-----END CERTIFICATE-----\n</cert>"; expect "err=block:cert" "directive inside a block" parse ovpn "$T/x.ovpn"
	mk "<key>\n-----BEGIN PRIVATE KEY-----\n</key>x\n-----END PRIVATE KEY-----\n</key>"; expect "err=block:key" "bad close tag" parse ovpn "$T/x.ovpn"
	mk "<connection>\nremote evil.example 1194\n</connection>"; expect "err=block:connection" "<connection>" parse ovpn "$T/x.ovpn"
	mk "<extra-certs>"; expect "err=block:extra-certs" "<extra-certs>" parse ovpn "$T/x.ovpn"
	mk "<ca>\n-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n</ca>"; expect "err=block:ca" "second <ca>" parse ovpn "$T/x.ovpn"
	tr -d '\r' < "$OV" | grep -v '^</tls-auth>' > "$T/x.ovpn"; expect "err=block:tls-auth" "unclosed block" parse ovpn "$T/x.ovpn"
	tr -d '\r' < "$OV" | sed '/^<ca>/,/^<\/ca>/d' > "$T/x.ovpn"; expect "err=no_ca" "no <ca>" parse ovpn "$T/x.ovpn"
	tr -d '\r' < "$OV" | sed '/^<ca>/,/^<\/ca>/d; s#^remote-cert-tls#ca /etc/ssl/certs/ca.crt\n&#' > "$T/x.ovpn"; expect "err=directive:ca" "file-path ca" parse ovpn "$T/x.ovpn"
	tr -d '\r' < "$OV" | grep -v '^remote ' > "$T/x.ovpn"; expect "err=no_remote" "no remote" parse ovpn "$T/x.ovpn"
	# --- arguments
	for l in "proto icmp" "remote evil;reboot 1194" "remote -x 1194" "remote a.example 70000" "remote a.example 1194 sctp" \
		"remote a.example 1194 udp extra" "dhcp-option DOMAIN evil.example" "dhcp-option DNS 1.2.3.400" "dhcp-option DNS 01.2.3.4" \
		"cipher AES-256-GCM\$(reboot)" "tun-mtu 9000" "keepalive 10" "remote-cert-tls client" "client now" \
		"tls-version-min 1.2 or-highest" "auth-nocache 1" "sndbuf 99999999"; do
		mk "$l"; expect "err=args:${l%% *}" "ovpn '$l'" parse ovpn "$T/x.ovpn"
	done
	mk "remote a.example 1194\nremote b.example 1194\nremote c.example\nremote d.example 443 tcp\nremote e.example\nremote f.example\nremote g.example"
	expect "client" "8 remotes accepted" parse ovpn "$T/x.ovpn"
	mk "remote a.example 1194\nremote b.example 1194\nremote c.example\nremote d.example 443 tcp\nremote e.example\nremote f.example\nremote g.example\nremote h.example"
	expect "err=args:remote" "9 remotes" parse ovpn "$T/x.ovpn"
	mk "auth-user-pass /etc/shadow\ndhcp-option DNS 10.0.0.1\nredirect-gateway def1\nroute 0.0.0.0 0.0.0.0\nsetenv opt block-outside-dns"
	VPNCLI_DIR=$T/d $SH "$S" parse ovpn "$T/x.ovpn" > "$T/o" 2>&1
	[ "$(grep -c '^auth-user-pass$' "$T/o")" = 1 ] && ! grep -q -e shadow -e redirect -e '^route' -e setenv "$T/o" &&
		grep -qx 'dhcp-option DNS 10.0.0.1' "$T/o" && ok || bad "auth-user-pass argument / not-copied directives: $(cat "$T/o")"

	# --- wireguard
	PK=$(printf '%s\n' "$GOODWG" | sed -n 's/^PrivateKey = //p')
	for k in PostUp PreUp PreDown PostDown SaveConfig Table FwMark ListenPort; do
		printf '%s\n' "$GOODWG" | sed "s#^\[Peer\]#$k = /tmp/evil.sh\n&#" > "$T/x.conf"
		expect "err=wg_key:$k" "wg $k" parse wg "$T/x.conf"
	done
	printf '%s\n' "$GOODWG" | sed 's#^\[Interface\]#&\npostup = rm -rf /#' > "$T/x.conf"; expect "err=wg_key:postup" "wg postup lower case" parse wg "$T/x.conf"
	printf '%s\n%s\n' "$GOODWG" "$(printf '%s\n' "$GOODWG" | sed -n '/^\[Peer\]/,$p')" > "$T/x.conf"; expect "err=wg_peers" "two peers" parse wg "$T/x.conf"
	printf '%s\n' "$GOODWG" | sed '/^\[Peer\]/,$d' > "$T/x.conf"; expect "err=wg_peers" "no peer" parse wg "$T/x.conf"
	printf '%s\n' "$GOODWG" | sed 's#^AllowedIPs = .*#AllowedIPs = 10.0.0.0/8, ::/0#' > "$T/x.conf"; expect "err=wg_allowedips" "no 0.0.0.0/0" parse wg "$T/x.conf"
	printf '%s\n' "$GOODWG" | sed 's#^AllowedIPs = .*#AllowedIPs = 0.0.0.0/0, evil#' > "$T/x.conf"; expect "err=wg_key:AllowedIPs" "bad AllowedIPs" parse wg "$T/x.conf"
	printf '%s\n' "$GOODWG" | sed "s#^PrivateKey = .*#PrivateKey = ${PK#?}#" > "$T/x.conf"; expect "err=wg_key:PrivateKey" "short key" parse wg "$T/x.conf"
	printf '%s\n' "$GOODWG" | sed "s#^PublicKey = .*#&A#" > "$T/x.conf"; expect "err=wg_key:PublicKey" "long key" parse wg "$T/x.conf"
	printf '%s\n' "$GOODWG" | sed 's#^Endpoint = .*#Endpoint = [2001:db8::1]:51820#' > "$T/x.conf"; expect "err=wg_key:Endpoint" "IPv6 endpoint" parse wg "$T/x.conf"
	printf '%s\n' "$GOODWG" | sed 's#^Endpoint = .*#Endpoint = evil;reboot:51820#' > "$T/x.conf"; expect "err=wg_key:Endpoint" "bad endpoint host" parse wg "$T/x.conf"
	printf '%s\n' "$GOODWG" | grep -v '^Endpoint' > "$T/x.conf"; expect "err=wg_missing:Endpoint" "missing Endpoint" parse wg "$T/x.conf"
	printf '%s\n' "$GOODWG" | sed 's#^Address = .*#Address = fd00::2/64#' > "$T/x.conf"; expect "err=wg_key:Address" "IPv6-only Address" parse wg "$T/x.conf"
	printf '%s\n' "$GOODWG" | sed 's#^\[Peer\]#[Foo]\nBar = 1\n&#' > "$T/x.conf"; expect "err=wg_section:Foo" "unknown section" parse wg "$T/x.conf"
	printf '%s\n' "$GOODWG" | sed 's#^DNS = .*#MTU = 9000#' > "$T/x.conf"; expect "err=wg_key:MTU" "bad MTU" parse wg "$T/x.conf"
	printf '%s\n' "$GOODWG" | sed 's#^\[Peer\]#&\nPrivateKey = '"$PK"'#' > "$T/x.conf"; expect "err=wg_key:PrivateKey" "key in the wrong section" parse wg "$T/x.conf"
	printf '%s\n' "$GOODWG" | sed 's#^PrivateKey = .*#&\n&#' > "$T/x.conf"; expect "err=wg_key:PrivateKey" "duplicate key" parse wg "$T/x.conf"
	printf '%s\n' "$GOODWG" | sed 's#^DNS = .*#DNS = 1.1.1.1, 2606:4700::1111, dns.example#' > "$T/x.conf"
	VPNCLI_DIR=$T/d $SH "$S" parse wg "$T/x.conf" | grep -qx 'DNS = 1.1.1.1' && ok || bad "wg DNS: IPv6 and names dropped"

	# --- import / names / sizes / limit / list / delete
	expect "err=type" "bad type" parse vpn "$OV"
	for n in Bad ../x -a "" a.b "a b" aaaaaaaaaaaaaaaaaaaaaaaaa "$(printf 'a\nb')"; do
		expect "err=name" "name '$n'" import "$n" ovpn "$OV"
	done
	: > "$T/empty"; expect "err=size" "empty file" import e ovpn "$T/empty"
	{ tr -d '\r' < "$OV"; head -c 16384 /dev/zero | tr '\0' '\n'; } > "$T/big"; expect "err=size" "> 16384 bytes" import e ovpn "$T/big"
	expect "err=size" "missing file" import e ovpn "$T/nonexistent"
	mk "up /tmp/evil.sh"; expect "err=directive:up" "import rejects" import bad ovpn "$T/x.ovpn"
	[ -e "$T/d/profiles/bad.ovpn" ] || [ -n "$(ls -A "$T/d/profiles")" ] && bad "rejected import left a file" || ok
	expect ok "import co-bog" import co-bog ovpn "$OV"
	[ "$(stat -c %a "$T/d")" = 700 ] && [ "$(stat -c %a "$T/d/profiles/co-bog.ovpn")" = 600 ] && ok || bad "modes 700/600"
	expect "co-bog ovpn co-bog.prod.surfshark.com:1194/udp 1" "list" list
	expect ok "import wg as co-bog (replaces)" import co-bog wg "$TD/surfshark-co-bog.conf"
	[ ! -e "$T/d/profiles/co-bog.ovpn" ] && [ -f "$T/d/profiles/co-bog.conf" ] && ok || bad "wg replaced ovpn"
	expect "co-bog wg co-bog.prod.surfshark.com:51820/udp 0" "list wg" list
	expect "[Interface]" "show (edit) prints the stored profile" show co-bog
	expect "err=not_found" "show missing" show nope
	expect "err=not_found" "show bad name" show ../x
	for i in 02 03; do expect ok "import p$i" import "p$i" ovpn "$OV"; done
	expect "err=limit" "4th profile" import p04 ovpn "$OV"
	expect ok "3 profiles: replacing one (edit) is allowed" import p03 ovpn "$OV"
	[ "$(VPNCLI_DIR=$T/d $SH "$S" list | wc -l)" = 3 ] && ok || bad "list has 3 lines"
	export VPNCLI_T_enabled=1 VPNCLI_T_active=p02
	expect "err=in_use" "delete active+enabled" delete p02
	expect ok "delete other" delete p03
	VPNCLI_T_enabled=0; expect ok "delete active when disabled" delete p02
	expect "err=not_found" "delete missing" delete p02
	unset VPNCLI_T_enabled VPNCLI_T_active

	# --- generated run.conf: forced lines last, credentials only in auth.txt
	expect ok "import auth profile" import p07 ovpn "$OV"
	VPNCLI_T_username=user1 VPNCLI_T_password=pw1 VPNCLI_DIR=$T/d $SH "$S" render p07
	forced='dev tun1
dev-type tun
route-nopull
pull-filter ignore "redirect-gateway"
pull-filter ignore "route-ipv6"
pull-filter ignore "ifconfig-ipv6"
nobind
persist-tun
persist-key
resolv-retry infinite
script-security 1
auth-user-pass auth.txt
verb 3
mute 20'
	[ "$(tail -n 14 "$T/d/run.conf")" = "$forced" ] && ok || bad "forced lines not last: $(tail -n 14 "$T/d/run.conf")"
	[ "$(grep -c '^auth-user-pass' "$T/d/run.conf")" = 1 ] && ! grep -q -e user1 -e pw1 "$T/d/run.conf" && ok || bad "auth line"
	[ "$(cat "$T/d/auth.txt")" = "user1
pw1" ] && [ "$(stat -c %a "$T/d/auth.txt")" = 600 ] && [ "$(stat -c %a "$T/d/run.conf")" = 600 ] && ok || bad "auth.txt"
	VPNCLI_DIR=$T/d $SH "$S" render co-bog
	! grep -q -e '^Address' -e '^DNS' -e '^MTU' "$T/d/run.wg" && grep -q '^PrivateKey = ' "$T/d/run.wg" &&
		grep -qx 'PersistentKeepalive = 25' "$T/d/run.wg" && ok || bad "run.wg: $(cat "$T/d/run.wg")"
	# a profile tampered on disk is filtered again on render
	echo "up /tmp/evil.sh" >> "$T/d/profiles/p07.ovpn"; rm -f "$T/d/run.conf"
	VPNCLI_DIR=$T/d $SH "$S" render p07 && bad "tampered profile rendered" || ok
	[ -e "$T/d/run.conf" ] && bad "tampered profile wrote run.conf" || ok

	# --- apply (fw3 include) with the fake iptables: wg profile co-bog, not connected
	export VPNCLI_T_enabled=1 VPNCLI_T_active=co-bog
	: > "$T/fw"; VPNCLI_DIR=$T/d $SH "$S" ''
	grep -q 'iptables -t nat -A VPNCLI_DNS -p udp -m udp --dport 53 -j DNAT --to-destination 162.252.172.57' "$T/fw" &&
		ok || bad "blocked wg: DNS of the profile: $(grep VPNCLI_DNS "$T/fw")"
	grep -q 'ip6tables -I INPUT 1 -i br-lan -j VPNCLI_DNS6' "$T/fw" && ok || bad "blocked: IPv6 DNS to the router refused"
	export VPNCLI_T_allow_down=1; : > "$T/fw"; VPNCLI_DIR=$T/d $SH "$S" ''
	grep -q 'iptables -I INPUT 1 -i tun1 -j VPNCLI_IN' "$T/fw" && grep -q 'iptables -I INPUT 1 -i wgcli -j VPNCLI_IN' "$T/fw" &&
		! grep -q 'FORWARD' "$T/fw" && ok || bad "open while enabled: INPUT drop only: $(cat "$T/fw")"
	VPNCLI_T_enabled=0; : > "$T/fw"; VPNCLI_DIR=$T/d $SH "$S" ''
	[ ! -s "$T/fw" ] && ok || bad "disabled: nothing added: $(cat "$T/fw")"
	# every iptables/ip6tables call waits for the xtables lock (-w): cron runs ocgw.sh in the same second
	! grep -qE '^ip6?tables ' "$T/nowait" 2>/dev/null && ok || bad "iptables without -w: $(grep -E '^ip6?tables ' "$T/nowait")"
	# check rotates the log in place and keeps the last state line and PUSH_REPLY (connected(), dns_of())
	export VPNCLI_T_enabled=1
	{ echo 'x Initialization Sequence Completed'; echo 'x PUSH_REPLY,dhcp-option DNS 10.8.8.1'
		awk 'BEGIN { for (i = 0; i < 4000; i++) print "filler ......................................................................" }'; } > "$T/vpncli.log"
	VPNCLI_DIR=$T/d $SH "$S" check >/dev/null 2>&1
	[ "$(wc -c < "$T/vpncli.log")" -lt 70000 ] && grep -q 'Initialization Sequence Completed' "$T/vpncli.log" && grep -q PUSH_REPLY "$T/vpncli.log" &&
		ok || bad "check log rotation: $(wc -c < "$T/vpncli.log") bytes, $(grep -c -e Initialization -e PUSH_REPLY "$T/vpncli.log") key lines"
	unset VPNCLI_T_enabled VPNCLI_T_active VPNCLI_T_allow_down
}

if command -v busybox >/dev/null; then
	mkdir -p "$T/bb"
	for a in $(busybox --list); do ln -s "$(command -v busybox)" "$T/bb/$a"; done
	rm -f "$T/bb/logger"
	MODE=busybox SH="busybox ash" TOOLS=$T/bb; suite
fi
MODE=system SH=sh TOOLS=/usr/bin:/bin; suite
echo "$((N - FAILS))/$N passed"
[ $FAILS = 0 ]
