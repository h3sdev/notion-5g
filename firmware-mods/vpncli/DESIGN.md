# vpncli — outbound VPN ("VPN de salida", Surfshark): interface contract

Router > Advanced Settings > "VPN de salida", below "VPN de gestión" and "Portal cautivo". LAN clients browse
through an OpenVPN or WireGuard tunnel to a commercial VPN; the router's own traffic stays on the normal WAN.
This file is the contract between three developers (A core, B web, C portal + OEM) who work in parallel.
Anything not written here is the owner's choice; anything written here is fixed. House style = `tunlite`
(tunvpn.sh / tunvpn.cgi / tunvpn.js) and `omnicap-gw` (ocgw.sh): read them first and copy their idioms.

## 0. Device facts used by this design

Router was unreachable when this was written (2026-12-02): **no live probe**. Facts below come from
`firmware-notes/*.txt` (older firmware dump, Sep 2026) and the task brief; section 9 lists what to probe.

- fw3 filter `FORWARD` (policy DROP): vendor `FORWARD_URLFILTER`, `FORWARD_DNSFILTER`, `FORWARD_PARENT_CTRL`,
  `ACCOUNTING_OUT/IN` (ccinet0), then `forwarding_rule` (fw3 custom chain, exists), then
  `ctstate RELATED,ESTABLISHED ACCEPT`, `zone_lan_forward`, `zone_wan_forward`, `reject`.
- fw3 defaults: `input ACCEPT`, `forward REJECT`. A device in no zone is **open on INPUT** -> we must drop it.
- Loaded: `xt_TCPMSS`, `xt_REDIRECT`, `xt_nat`, `xt_MASQUERADE`, `xt_connmark`, `xt_owner`, `udp_tunnel`,
  `ip6_udp_tunnel`. No `wireguard` module, no `wg` tool: we ship `wireguard-go` + `wg` (`bin/`, see 9).
- WAN candidates: `ccinet0` (mobile), `eth0.1` (Ethernet WAN, `network.wan`), Wi-Fi station (name unknown).
  Nothing here names a WAN interface: "WAN" = whatever holds the main-table default route.
- LAN = `br-lan` (192.168.1.1/24, address can be changed in the vendor UI -> never hardcode the subnet).
- omnicap-gw chains (`OCGW_FWD`, `OCGW_NAT`, ...) are inserted at position 1 and only `RETURN`/`REJECT`/`REDIRECT`;
  they never `ACCEPT`. Its fwmarks: `0x7f000000` (upload slots), `0x00800000` (excluded ports). vpncli uses **no fwmark**.
- dnsmasq: `resolvfile=/tmp/resolv.conf.d/resolv.conf.auto`; vpncli does not touch dnsmasq.

## 1. File layout

Repository (new directory `firmware-mods/vpncli/`, same shape as `firmware-mods/tunlite/`):

| Repository path | Device path (firmware) | Mode | Owner |
|---|---|---|---|
| `vpncli/DESIGN.md` | - | | architect |
| `vpncli/device/vpncli.sh` | `/usr/sbin/vpncli.sh` | 0755 | A |
| `vpncli/rootfs/system/etc/config/vpncli` | `/system/etc/config/vpncli` (= `/etc/config/vpncli`) | 0644 | A |
| `vpncli/tools/test_parser.sh`, `vpncli/tools/testdata/*` | - (offline tests, run on the i7) | | A |
| `vpncli/rootfs/system/etc/www/vpncli.cgi` | `/system/etc/www/vpncli.cgi` | 0755 | B |
| `vpncli/rootfs/system/etc/www/html/router/vpncli.html` | `/system/etc/www/html/router/vpncli.html` | 0644 | B |
| `vpncli/rootfs/system/etc/www/js/panel/router/vpncli.js` | `/system/etc/www/js/panel/router/vpncli.js` | 0644 | B |
| `vpncli/i18n/Messages_{es,en,cn}.properties` | appended to `/system/etc/www/properties/Messages_*.properties` | | B |
| `vpncli/tools/install.sh` | - (field install over SSH, like `tunlite/tools/install.sh`) | | B |
| `vpncli/tools/test_cgi.py` | - (like `omnicap-gw/tools/test_cgi.py`) | | B |
| `lib/webui.sh` (only the optional menu anchor, see 4.5) | - | | B |
| `omnicap-gw/*.go`, `omnicap-gw/README.md` | `/usr/sbin/omnicap-gw` | | C |
| `oem/make-oem-package.sh`, `oem/apply-to-rootfs.sh`, `oem/REQUIREMENTS.md`, `oem/IMPLEMENTATION.md`, `oem/tools/verify-firmware.sh` | OEM zip | | C |

Field install (no firmware image): the script lives at `/data/vpncli/vpncli.sh`. Every consumer resolves it as
`CTL=/usr/sbin/vpncli.sh; [ -x "$CTL" ] || CTL=/data/vpncli/vpncli.sh` (same as tunvpn.cgi).
`oem/factory/**` (pristine factory files) and `oem/dist/**` are edited by nobody.

Fixed strings (used by B's install.sh and C's apply-to-rootfs.sh, must match byte for byte):

```
cron line        * * * * * /usr/sbin/vpncli.sh check
fw3 include      config include 'vpncli'
                 	option type 'script'
                 	option path '/usr/sbin/vpncli.sh'
                 	option reload '1'
                 	option family 'any'
                 (after the 'ocgw' include: ocgw.sh must run first)
menu entry       <ThirdlevelMenu id='mVpnOut' implFunction='objVpnOut' type='submenuabsent'/>
                 (right after the id='mCaptivePortal' line; if that line is absent, after id='mVPN')
index.html       <script type="text/javascript" src="js/panel/router/vpncli.js" language="javascript"></script>
                 (after the omnicapgw.js line; if absent, after js/panel/router/vpn.js)
i18n keys        mVpnOut  (menu label: "VPN de salida" / "Outbound VPN" / "出口 VPN")  and prefix lt_VPNC_
DOM ids          prefix vpnc  (e.g. #vpncEnable)
jQuery plugin    $.fn.objVpnOut
```

Field install uses `/data/vpncli/vpncli.sh` in the cron line and the include path.

## 2. Configuration and data

uci package `vpncli`, factory file (complete):

```

config vpncli 'main'
	option enabled '0'
	option allow_down '0'
	option active ''
```

| Key | Values | Meaning |
|---|---|---|
| `enabled` | 0/1 | feature on |
| `allow_down` | 0/1 | 1 = LAN uses the normal WAN while the tunnel is down; 0 (default) = fail closed |
| `active` | profile name or empty | profile in use |
| `username`, `password` | absent in factory file | VPN service credentials, shared by every OpenVPN profile; written only by the CGI |

`/data/vpncli/` (mode 700, created at run time; wiped by factory reset like `/data/tunvpn`):

```
profiles/<name>.ovpn   sanitized OpenVPN profile (0600)
profiles/<name>.conf   sanitized WireGuard profile (0600, holds the private key)
run.conf               generated OpenVPN config (0600), rewritten on every start
run.wg                 generated `wg setconf` file (0600), rewritten on every start
auth.txt               generated from uci username/password (0600), only if the profile needs it
vpncli.sh              field install only
```

`<name>`: `^[a-z0-9][a-z0-9_-]{0,23}$`. The name is the id, the file stem and the label shown in the page.
At most **3** profiles; an upload is at most **16384** bytes. A name exists once: uploading `x` as WireGuard
replaces `x.ovpn`.

Volatile: `/var/run/vpncli.pid` (openvpn), `/tmp/vpncli.log` (openvpn log + one line per script event, rotated
in place like tunvpn.sh, keeping the last connection-state line and the last `PUSH_REPLY` line first),
`/var/run/vpncli.exitif` (section 5.6), `/var/run/vpncli.lastexit` (5.8), `/var/run/vpncli.lock`.

Test hook: `VPNCLI_DIR` in the environment replaces `/data/vpncli` (used by the offline tests only).

## 3. vpncli.sh (owner A)

`export PATH=/usr/sbin:/usr/bin:/sbin:/bin` first, as tunvpn.sh. Commands:

| Command | Does | Output / exit |
|---|---|---|
| `check` | cron: disabled -> exit 0. Enabled: start the tunnel if it is not running, re-resolve a stale WireGuard endpoint, `apply`, rotate the log. If the tunnel runs but is not connected yet (just started or reconnecting), a background waiter applies again as soon as it connects (checks every 2 s, up to ~54 s), so the LAN does not keep its open/blocked mode until the next minute | silent, 0 |
| (no argument) | fw3 include: `apply` only. Must not `exit` (fw3 may source includes in one shell), must not call fw3, must return in < 2 s | silent |
| `restart` | stop the tunnel; if enabled start it; `apply`. Returns within ~3 s: the same background waiter as `check` applies as soon as the tunnel connects (up to ~54 s) | silent, 0 |
| `stop` | stop the tunnel and remove every rule, route and file of section 5 (network open). Does not touch uci | silent, 0 |
| `status` | section 3.1 | key=value lines, 0 |
| `list` | section 3.2 | one line per profile, 0 |
| `import <name> <ovpn\|wg> <file>` | validate + sanitize `<file>` into `profiles/` (atomic: tmp + mv). Never restarts anything | `ok` exit 0, or `err=<code>` exit 1 |
| `show <name>` | print the stored (sanitized) profile, for editing in the web UI | text exit 0, or `err=not_found` exit 1 |
| `delete <name>` | remove the profile | `ok` / `err=not_found` / `err=in_use` (it is `active` and `enabled=1`) |
| `parse <ovpn\|wg> <file>` | sanitize to stdout, touch nothing (no uci, no ip, no /data): the offline test entry point | sanitized text exit 0, or `err=<code>` exit 1 |

`apply` (internal, idempotent) puts section 5 in the state
that matches uci + tunnel right now. `apply`, and the stop/start part of `check`, `restart` and `stop`, run
under one lock (`flock`, else OpenWrt `lock`): cron, fw3 and the CGI may run at the same time. The web path for every change is: CGI writes uci / calls `import` /
`delete`, then `restart`.

Disabling in the web UI = uci `enabled=0` + `restart` -> tunnel stopped, all rules removed (requirement B5).

### 3.1 `status` output (exact; one `key=value` per line, this order, every key always present, no quotes)

```
enabled=0|1
allow_down=0|1
active=<name>|
type=ovpn|wg|
tun=yes|no                 /proc/misc lists tun
wg=yes|no                  WireGuard usable: `wg` in PATH and (kernel `ip link add ... type wireguard` or `wireguard-go` in PATH)
state=off|noprofile|unsupported|down|connecting|connected
lan=open|vpn|blocked
dev=tun1|wgcli|
ip=<tunnel IPv4/prefix>|
server=<ip:port the tunnel is connected to>|
dns=<IPv4> [<IPv4>]|       DNS that client queries are sent to
since=<text, may be empty>
rx=<bytes>
tx=<bytes>
```

- `state`: `off` enabled=0 · `noprofile` no/missing active profile · `unsupported` the active profile is wg and
  `wg=no`, or ovpn and `tun=no` · `down` tunnel not running · `connecting` · `connected`.
- connected: OpenVPN = the last of `Initialization Sequence Completed|process restarting|Restart pause|Connection
  reset|AUTH_FAILED|SIGUSR1|SIGTERM` in the log is the first one (tunvpn.cgi logic) and `tun1` has an IPv4;
  WireGuard = latest handshake younger than 180 s.
- `lan`: `open` = no vpncli rule in place (disabled, or `allow_down=1` and not connected) · `vpn` = connected and
  routed through the tunnel · `blocked` = enabled, not connected, fail closed.
- No public exit IP: busybox wget cannot bind to the tunnel and the router's own traffic must not use it. `server` is shown instead.

### 3.2 `list` output

One line per profile, sorted by name, four space-separated fields:

```
<name> <ovpn|wg> <host:port/proto of the first remote, or Endpoint host:port/udp> <auth: 1 if the profile has auth-user-pass, else 0>
```

### 3.3 Error codes of `import` / `parse`

`name`, `type`, `size` (empty or > 16384 bytes), `limit` (3 profiles and the name is new), `line` (line > 512
chars or a control character other than tab/CR/LF), `directive:<word>` (not in the whitelist),
`args:<word>` (whitelisted, arguments invalid), `block:<tag>` (inline block not allowed, not closed or with invalid
content), `no_remote`, `no_ca`, `wg_section:<name>`, `wg_key:<Key>` (not whitelisted or invalid value),
`wg_missing:<Key>`, `wg_peers` (not exactly one `[Peer]`), `wg_allowedips` (no `0.0.0.0/0`), `write`.
`<word>` is cut to `[A-Za-z0-9_-]{1,32}` before it is printed.

## 4. Web (owner B)

### 4.1 Rules copied from tunvpn.cgi (unchanged)

Session check first (401 `no_session`), `GET` -> JSON, other methods 405 `method`, POST without
`X-Requested-With` -> 403 `csrf`, body `1..49152` bytes else 400 `body`, same `out`/`fail`/`jstr`/`urldecode`/
`param`/`match` helpers (the newline rule of `match` included), `logger -t vpncli "web: ... (from $REMOTE_ADDR)"`
without secrets. Errors: `Status: 400`, `{"result":"fail","error":"<code>"}`. After every successful POST:
`sh "$CTL" restart`, `sleep 2`, answer the same JSON as GET.

The CGI contains **no profile parsing**: it writes the decoded `content` to `/tmp/vpncli.up.$$` (umask 077),
calls `import`, removes the file, and passes `err=<code>` through as `error` (already safe for JSON: codes are
`[A-Za-z0-9_:-]`; still run it through `jstr`).

### 4.2 GET /vpncli.cgi

```json
{"result":"ok","enabled":0,"allow_down":0,"active":"","username":"","password_set":false,
 "wg_supported":false,"tun_supported":true,"max_profiles":16,
 "profiles":[{"name":"co-bog","type":"ovpn","server":"co-bog.prod.surfshark.com:1194/udp","auth":true}],
 "status":{"state":"off","lan":"open","dev":"","ip":"","server":"","dns":"","since":"","rx":0,"tx":0,"log":[]}}
```

`profiles` from `list`, `status` and `*_supported` from `status`, `log` = last 8 lines of `/tmp/vpncli.log`
(as tunvpn.cgi). Never returned: password, private/preshared keys, profile contents.

### 4.3 POST (application/x-www-form-urlencoded)

| `action` | Fields | Validation -> error code |
|---|---|---|
| (none) = save | `enabled` 0/1, `allow_down` 0/1, `active`, `username`, `password` | `enabled`, `allow_down`; `active` empty or an existing name else `active`; `username` empty or `^[A-Za-z0-9._@-]{1,64}$` else `username`; `password` empty (= keep) or `^[A-Za-z0-9!#$%()*+,./:;<=>?@^_{\|}~-]{1,128}$` else `password`. With `enabled=1`: no active profile -> `no_profile`; active is wg and `wg=no` -> `wg_unsupported`; active is ovpn and `tun=no` -> `tun_unsupported`; active has auth=1 and no username or no (new or stored) password -> `credentials`. Empty `username` deletes the stored password |
| `upload` | `name`, `type` ovpn/wg, `content` | `name` regex else `name`; `type` else `type`; then `import` codes. Uploading the active profile restarts the tunnel |
| `show` | `name` | `name`, `not_found`; else `{"result":"ok","name","type","content"}` (edit: saved back with `upload`) |
| `delete` | `name` | `name`; `import`-style codes `not_found`, `in_use` |
| `restart` | - | reconnect now |

Unknown action -> `action`.

### 4.4 Page (vpncli.html / vpncli.js)

Same structure as tunvpn.html/js (LoadWebPage, 5 s status poll that stops when the page is left, `showMsgBox`,
`clearAuthheader` on 401, password placeholder "saved"). Content: note box; enable checkbox; status line
(state, tunnel IP, server, DNS, traffic); "allow internet if the VPN is down" checkbox (default off) with its
warning; profile table (name, type, server, radio = active, delete); user / password; upload block (name, type
select, file input read with `FileReader` into a textarea that can also be pasted into, 16 KB limit checked in
JS too); Reconnect + Apply buttons; recent log.
Required messages: when `wg_supported` is false the WireGuard option is still visible but the page states that
WireGuard is not available on this firmware (`wg` / `wireguard-go` missing) and upload of type wg stays
allowed (profiles can be prepared), enabling it is refused (`wg_unsupported`); `lan=blocked` is shown as
"clients have no internet until the VPN connects"; `dns` empty while connected -> "DNS queries are not sent
through the VPN".
All text in es/en/cn property files, first line `mVpnOut = ...`.

### 4.5 install.sh and menu position

`vpncli/tools/install.sh` mirrors `tunlite/tools/install.sh` (install/update and `--remove`): puts vpncli.sh in
`/data/vpncli/`, the three web files, the uci config if missing, the cron line, the fw3 include
(`uci set firewall.vpncli=include` ... only if absent; no fw3 restart needed, run `vpncli.sh` once instead),
and the menu/script/strings with `webui_add mVpnOut objVpnOut js/panel/router/vpncli.js "$HERE/i18n" mVpnOut lt_VPNC_`.
`webui_add` inserts after `mVPN`, which would put the entry above "VPN de gestión"; B may add one optional
variable to `lib/webui.sh` (menu anchor id, default `mVPN`, falling back to `mVPN` when the anchor is absent)
and nothing else in that file. `--remove` runs `vpncli.sh stop` first.

## 5. Routing and firewall (owner A, all inside `apply`)

`DEV` = `tun1` (OpenVPN) or `wgcli` (WireGuard). `TABLE=751`. Rule priority `900`, ahead of mwan3 ("Banda ancha dual", 1001+; its stop deletes every rule 1000-3999), whose fwmark rules would otherwise route LAN traffic to a WAN and past the tunnel. No fwmark.

| State | When | What is in place |
|---|---|---|
| open | `enabled=0`, or `allow_down=1` and not connected | nothing (5.1-5.5 removed, exitif file removed), except `VPNCLI_IN` while enabled |
| vpn | enabled and connected | 5.1-5.6 |
| blocked | enabled, not connected, `allow_down=0` (also `noprofile`/`unsupported`) | 5.1-5.5; no `default dev` route, no exitif file |

### 5.1 Policy routing

```
ip rule add iif br-lan lookup 751 priority 900        (exactly one; re-added if the vendor flushed it)
ip route replace unreachable default metric 65535 table 751
ip route replace default dev $DEV table 751            (state vpn only; the kernel drops it when DEV goes away)
```

`iif br-lan` instead of `from 192.168.1.0/24`: it matches only packets forwarded from the LAN, so the
router's own traffic (replies sourced from 192.168.1.1, management VPN, RADIUS/omnicap, the tunnel's own
packets to the VPN server) stays on the main table whatever the WAN is, and it follows a changed LAN address.
The `local` table still comes first: the web UI, DNS, DHCP and the portal on the router stay reachable.
If busybox `ip` refuses `unreachable`, log it once and go on: 5.2 alone already closes the LAN.

### 5.2 filter: kill switch and accept

```
iptables  -N VPNCLI_FWD     jump: -I FORWARD 1 -i br-lan -j VPNCLI_FWD
   -o br-lan -j RETURN
   -o $DEV   -j RETURN
   -j REJECT
ip6tables -N VPNCLI_FWD     jump: -I FORWARD 1 -i br-lan -j VPNCLI_FWD      (LAN IPv6 forwarding blocked while not open)
   -o br-lan -j RETURN
   -j REJECT
iptables  -N VPNCLI_ACC     jump: -A forwarding_rule -j VPNCLI_ACC
   -i br-lan -o $DEV -j ACCEPT
   -i $DEV -o br-lan -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
iptables  -N VPNCLI_IN      jump: -I INPUT 1 -i tun1 / -i wgcli -j VPNCLI_IN (fw3 input default is ACCEPT)
   -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN
   -j DROP
ip6tables -N VPNCLI_DNS6    jump: -I INPUT 1 -i br-lan -j VPNCLI_DNS6       (see 5.4)
   -p udp --dport 53 -j REJECT
   -p tcp --dport 53 -j REJECT --reject-with tcp-reset
```

- `VPNCLI_IN` is in place whenever `enabled=1`, in every state (also open with `allow_down=1`): the tunnel
  device may exist with its address before `apply` sees it connected. Removed only when disabled and by `stop`.

- `VPNCLI_FWD` only returns or rejects, like `OCGW_FWD`: their relative order at the top of FORWARD does not matter.
- The accept is in `forwarding_rule`, which is after every position-1 chain: **never ACCEPT in a chain jumped
  from FORWARD position 1** (it would let clients skip the captive portal). If `forwarding_rule` does not exist,
  log it and leave the LAN closed.
- Jumps: `-C ... || -I/-A ...`; chains: `-N` (ignore error), `-F`, refill. `blocked` uses the same rules with
  `DEV` of the active profile (or `tun1` when there is none).

### 5.3 nat and mangle

```
iptables -t nat    -N VPNCLI_NAT   jump: -I POSTROUTING 1 -o $DEV -j VPNCLI_NAT      -j MASQUERADE
iptables -t mangle -N VPNCLI_MSS   jump: -I FORWARD 1 -j VPNCLI_MSS
   -o $DEV -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
   -i $DEV -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
```

### 5.4 Client DNS

```
iptables -t nat -N VPNCLI_DNS   jump: -A PREROUTING -i br-lan -j VPNCLI_DNS   (appended: OCGW_NAT at position 1 stays ahead)
   -p udp --dport 53 -j DNAT --to-destination $DNS
   -p tcp --dport 53 -j DNAT --to-destination $DNS
```

Every port-53 query from the LAN (to the router or to any server) goes to `$DNS` through the tunnel (5.1 routes
it, 5.3 masquerades it). `$DNS` = first of: WireGuard `DNS`; OpenVPN pushed `dhcp-option DNS` (read from the
last `PUSH_REPLY` line of the log, which is printed at verb 3 even with route-nopull; accept only a dotted IPv4);
`dhcp-option DNS` of the profile.
- captive portal on: DNS of a client without login is answered by the router (OCGW_NAT redirects port 53
  before its router-IP RETURN, so it never reaches VPNCLI_DNS): it must resolve the portal and login hosts,
  and OCGW_FWD would reject it on the way to `$DNS`. Logged-in, bypass and excluded clients use `$DNS`.
- state vpn, no DNS known: no rule (clients use the router's dnsmasq = WAN DNS), `dns=` empty, the page warns.
- IPv6: dnsmasq would answer a query sent to the router's IPv6 address over the WAN, so while not open
  `VPNCLI_DNS6` refuses port 53 to the router over IPv6; clients fall back to the IPv4 resolver (redirected above).
- state blocked, no DNS known: `$DNS=192.0.2.53` (unroutable sink) so that queries do not leak through dnsmasq.
- With the captive portal on, not-logged-in clients are redirected to dnsmasq by `OCGW_NAT` first (needed for
  the login host name); logged-in clients get the tunnel DNS.

### 5.5 Fastpath

While not open: write `1` to `/sys/kernel/fastpath/fp_forward/bypass_fastpath` (if the file exists) on every
`apply`. Going to open: write `0` only if `uci -q get omnicapgw.main.enabled` is not `1`.

### 5.6 Exit interface for omnicap-gw

`/var/run/vpncli.exitif`: one line, the interface LAN traffic leaves through. Written (tmp + mv) by `apply`
in state vpn with `$DEV`; removed in every other state and by `stop`. Absent = "use the WAN".

### 5.7 Tunnels

OpenVPN (existing `/usr/sbin/openvpn`, else `/data/tunvpn/openvpn`; TUN device as tunvpn.sh, reuse its
`load_module` logic without tunlite changes):

```
openvpn --config /data/vpncli/run.conf --cd /data/vpncli --daemon vpncli --writepid /var/run/vpncli.pid --log-append /tmp/vpncli.log
```

`run.conf` = the sanitized profile passed through the section 6 filter again, then these forced lines **last**:

```
dev tun1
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
auth-user-pass auth.txt        (only if the profile has auth-user-pass)
verb 3
mute 20                        (link errors during a WAN drop cannot flood the log)
```

WireGuard (only if `wg=yes`; no wg-quick):

```
ip link add wgcli type wireguard          (else: wireguard-go wgcli, userspace on /dev/net/tun, 9>&- GOMEMLIMIT=12MiB)
wg setconf wgcli /data/vpncli/run.wg      ([Interface] PrivateKey; [Peer] PublicKey, PresharedKey, Endpoint, AllowedIPs = 0.0.0.0/0, PersistentKeepalive)
ip addr add <first IPv4 Address> dev wgcli
ip link set wgcli mtu <MTU or 1420> up
```

`check` with a handshake older than 180 s, after `apply`: `wg set wgcli peer <PublicKey> endpoint <host:port>` (new
DNS lookup). `WG_ENDPOINT_RESOLUTION_RETRIES=2`: without WAN data wg gives up instead of retrying for minutes.
Stop: `ip link del wgcli`. The endpoint and the OpenVPN remote are resolved and reached by the router itself
(main table, normal WAN).

### 5.8 Conntrack

When LAN traffic changes exit (`wan` in state open, `$DEV` in state vpn; blocked keeps the previous one), write
`f` to `/proc/net/nf_conntrack` once (as fw3 does), so old flows do not keep the NAT address of the old path.

## 6. Whitelists (owner A; this is the security boundary)

Common: input <= 16384 bytes; CR stripped; a line > 512 chars or with a control character other than tab ->
`line` (OpenVPN: also a normalized directive line > 254 chars, openvpn aborts on 256 bytes); blank lines and lines starting with `#` or `;` dropped; **anything not listed is rejected**, never
copied. Names are matched exactly (OpenVPN: case-sensitive, no leading `--`; WireGuard: case-insensitive).
Output is normalized: one directive per line, single spaces, canonical key spelling.

### 6.1 OpenVPN

Kept (argument rule in brackets; anything else -> `args:<word>`):

```
client  tls-client  pull  nobind  persist-key  persist-tun  remote-random  fast-io  ping-timer-rem  auth-nocache  float  mute-replay-warnings   [no argument]
proto                 [udp|udp4|tcp|tcp4|tcp-client|tcp4-client]
remote                [host [port [proto]]]  host ^[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?$, port 1-65535; 1 to 8 lines
resolv-retry          [infinite | 0-86400]
connect-retry         [1-3600 [1-3600]]
connect-retry-max     [1-1000]
connect-timeout  server-poll-timeout   [1-3600]
tun-mtu               [576-1500]
tun-mtu-extra         [0-128]
mssfix                [none or 576-1500]
ping  ping-restart    [0-3600]
keepalive             [1-3600 1-3600]
reneg-sec             [0-86400 [0-86400]]
explicit-exit-notify  [none or 1-5]
remote-cert-tls       [server]
cipher  data-ciphers-fallback   [^[A-Za-z0-9-]{1,32}$]
data-ciphers          [^[A-Za-z0-9:-]{1,128}$]
auth                  [^[A-Za-z0-9-]{1,16}$]
tls-version-min       [1.0|1.1|1.2|1.3]
tls-cipher  tls-ciphersuites   [^[A-Za-z0-9:_+-]{1,256}$]
key-direction         [0|1]
sndbuf  rcvbuf        [0-4194304]
dhcp-option           [DNS <dotted IPv4>]   (other dhcp-option types -> args)
auth-user-pass        [any argument is dropped; the line is kept bare and marks auth=1]
```

Accepted but not copied (ours are forced in 5.7): `dev dev-type verb mute route-nopull redirect-gateway
redirect-private block-outside-dns route route-ipv6 route-metric setenv setenv-safe script-security route-delay`
(the last two come in Surfshark's manual-setup export; dropping script-security is safe: run.conf sets
`script-security 1` and every hook directive is refused).

Inline blocks: only `<ca>` (required, else `no_ca`), `<cert>`, `<key>`, `<tls-auth>`, `<tls-crypt>`. Body lines
must match `^-----(BEGIN|END) [A-Za-z0-9 ]{1,40}-----$` or `^[A-Za-z0-9+/=]{1,76}$`; `#` lines inside are
dropped. Any other tag (`<connection>`, `<extra-certs>`, ...) or a file-path form of `ca/cert/key/tls-auth/
tls-crypt/askpass` -> rejected. At least one `remote` (`no_remote`).

Therefore rejected, among everything else: `up down route-up route-pre-down ipchange tls-verify
auth-user-pass-verify client-connect client-disconnect learn-address plugin management*
config cd chroot user group daemon log* status writepid iproute ifconfig* socks-proxy http-proxy
pkcs11* pkcs12 cryptoapicert comp-lzo compress tmp-dir lladdr engine`.
A stock Surfshark `.ovpn` (client, dev tun, proto, remote, resolv-retry, remote-random, nobind, tun-mtu,
tun-mtu-extra, mssfix, persist-key, persist-tun, ping, ping-restart, ping-timer-rem, reneg-sec,
remote-cert-tls server, auth-user-pass, verb, pull, fast-io, cipher, auth, `<ca>`, key-direction, `<tls-auth>`)
must import unchanged in meaning: it is test fixture number one.

### 6.2 WireGuard

Sections: exactly one `[Interface]` and exactly one `[Peer]`; other section -> `wg_section:<name>`.

```
[Interface]
PrivateKey            required   ^[A-Za-z0-9+/]{43}=$
Address               required   comma list of IPv4[/1-32] and IPv6[/n]; the first IPv4 is used, IPv6 dropped; no IPv4 -> wg_key:Address
DNS                   optional   comma list; dotted IPv4 kept, IPv6 and names dropped
MTU                   optional   1280-1500
[Peer]
PublicKey             required   ^[A-Za-z0-9+/]{43}=$
PresharedKey          optional   ^[A-Za-z0-9+/]{43}=$
Endpoint              required   host:port, host as OpenVPN remote (IPv6 literal -> wg_key:Endpoint)
AllowedIPs            required   comma list of CIDRs; must contain 0.0.0.0/0 (else wg_allowedips); applied as 0.0.0.0/0 only
PersistentKeepalive   optional   0-65535 (written as 25 when absent)
```

Any other key -> `wg_key:<Key>`: `PreUp PostUp PreDown PostDown SaveConfig Table FwMark ListenPort` included.

### 6.3 Offline tests (`tools/test_parser.sh`, runs on the i7 with `busybox ash` if present, else `sh`)

Through `vpncli.sh parse` / `import` with `VPNCLI_DIR=$(mktemp -d)`: Surfshark-shaped ovpn and wg fixtures
accepted (fixtures use made-up keys/certs, never real ones); one rejection case per hook directive above;
directive smuggled after a CR, inside an inline block, with leading spaces/tabs, in upper case and with `--`;
unclosed block; file-path `ca`; wg `PostUp`, two peers, missing `0.0.0.0/0`, bad key length; name and size
limits; 17th profile; `delete` of the active profile; forced lines are the last lines of the generated run.conf
(expose that generation to the test without starting anything).

## 7. Captive portal change (owner C)

`omnicap-gw` upload shaping (HTB + fw filter, `main.go` `applyShaping`/`removeShaping`, today `cfg.WanIf` =
`"ccinet0"`) must use the exit interface:

1. `/var/run/vpncli.exitif` if it holds one name matching `^[A-Za-z0-9._-]{1,15}$` whose `/sys/class/net/<name>` exists;
2. else the `dev` of the first `default` line of `ip -4 route show default` (main table: mobile, Ethernet or Wi-Fi WAN);
3. else keep the interface in use (first run: `ccinet0`).

Evaluated on every tick (10 s) and on `/admin/reapply`. When it changes, or when the interface in use has
lost its HTB root while sessions with an upload limit exist (tun1/wgcli recreated under the same name): remove
the upload classes/filters from the old interface (ignore errors: it may be gone) and re-apply them on the
new one. Download shaping (`br-lan`), marks (`OCGW_MARK`) and everything else stay as they are. The decision
is a pure function with Go tests (file content + route output + previous value -> interface), plus the usual
`go vet`/`go test` on the i7 (never on h3s-dev).

OEM package (C): `make-oem-package.sh` installs `vpncli/device/vpncli.sh` as `usr/sbin/vpncli.sh`, copies
`vpncli/rootfs/system`, ships `vpncli/i18n` as `merge/vpn-portal/i18n/vpncli`; `apply-to-rootfs.sh` adds the 5
new files, the fixed strings of section 1 (menu, script, i18n with `mVpnOut ` / `lt_VPNC_` cleanup, cron line,
include `vpncli` after `ocgw`), idempotent like the existing steps. `REQUIREMENTS.md` / `IMPLEMENTATION.md` /
`verify-firmware.sh`: factory state (disabled, no profile, no credentials, `/data/vpncli` empty, no `VPNCLI_*`
chain, no rule 900), web rules (401/403, es/en/cn, below "Portal cautivo"), behavior (fail closed, survives
fw3 reload and 4G/5G change, disable removes everything, router's own traffic not tunneled), factory reset
restores `/system/etc/config/vpncli` and deletes `/data/vpncli/`, and the manufacturer request:
none for WireGuard: the package ships `bin/wireguard-go` + `bin/wg` (optional `kmod-wireguard` is used when
present). Keep in the image:
`xt_TCPMSS`, `xt_nat`, `xt_MASQUERADE`, `xt_conntrack`, `ip6t_REJECT`, fw3 custom chains (`forwarding_rule`).
No new screenshot until the router is reachable.

## 8. Task split (every file has one owner; see the table in section 1)

- **A — core**: `vpncli/device/vpncli.sh` (commands of section 3, `apply` of section 5, tunnels 5.7, parsers of
  section 6, cron `check` and fw3-include modes), `vpncli/rootfs/system/etc/config/vpncli`,
  `vpncli/tools/test_parser.sh`, `vpncli/tools/testdata/*`.
- **B — web**: `vpncli/rootfs/system/etc/www/vpncli.cgi`, `.../html/router/vpncli.html`,
  `.../js/panel/router/vpncli.js`, `vpncli/i18n/Messages_{es,en,cn}.properties`, `vpncli/tools/install.sh`
  (menu entry in ui_mifi.xml + index.html script line + strings via `webui_add`, cron line, fw3 include),
  `vpncli/tools/test_cgi.py`, `lib/webui.sh` (optional anchor only).
- **C — portal + OEM**: `omnicap-gw/main.go`, new `omnicap-gw/*.go` / `*_test.go`, `omnicap-gw/README.md`,
  `oem/make-oem-package.sh`, `oem/apply-to-rootfs.sh`, `oem/REQUIREMENTS.md`, `oem/IMPLEMENTATION.md`,
  `oem/tools/verify-firmware.sh`.

Nobody commits, pushes or switches branch (`surfshark-vpn`). Nobody edits `oem/factory/**`, `oem/dist/**`,
`tunlite/**`, `netparam/**` or another owner's file. B and C code against sections 1-5 only, not against A's
implementation.

## 9. To verify on the router when it is reachable (read-only; nothing was probed)

```
ip link add vpnc_t type wireguard && ip link del vpnc_t; which wg; ls /lib/modules/$(uname -r) | grep -i -e wireguard -e tun
ip rule; ip route show table all | grep -v -e '^local' -e '^broadcast' | head -40     (table 751 / priority 900 free? vendor rules ahead of 900?)
ip route add unreachable default metric 65535 table 751; ip route del ... table 751   (busybox ip accepts the type?)  -- changes state for an instant: only with permission
iptables -S FORWARD | head -20; iptables -S forwarding_rule; iptables -t nat -S PREROUTING | head; iptables -S INPUT | head
lsmod | grep -e xt_TCPMSS -e xt_nat -e xt_MASQUERADE -e udp_tunnel; grep -e name -e driver /proc/crypto | grep -i -B1 -e aes -e chacha
free; cat /sys/kernel/fastpath/fp_forward/bypass_fastpath
uci show network | grep -e ifname -e proto; uci show wireless | grep -e mode -e ifname -e network   (Wi-Fi WAN/station interface name)
brctl show; ip -4 addr show br0                                                        (is br0/lan2 in use? it is not covered, like in the portal)
```

Known limits, to confirm on the device: vendor traffic statistics (`ACCOUNTING_OUT -o ccinet0`) no longer see
LAN traffic while it is tunneled; a vendor DNS filter that redirects port 53 ahead of `VPNCLI_DNS` would leak
DNS to the WAN; with portal + outbound VPN, logged-in clients no longer resolve the portal login host to the
router; second openvpn process on 96 MB RAM (about 27 MB free) and AES without CPU instructions: measure
memory and throughput.

## WireGuard binaries (`bin/`)

Kernel 5.4.288 has no WireGuard and a hand-built module would depend on vendor-changed structures (see
`tunlite/BUILD.md`), so WireGuard runs in userspace on the firmware's `tun.ko`, like OpenVPN. Built on the i7:

- `wireguard-go` 0.0.20250522 (`git.zx2c4.com/wireguard-go`, f333402): `CGO_ENABLED=0 GOOS=linux GOARCH=arm GOARM=7
  go build -trimpath -ldflags="-s -w"` (3.2 MB, static).
- `wg` from wireguard-tools v1.0.20250521 (e2ecaaa; v1.0.20260223 needs newer kernel headers than the toolchain's):
  OpenWrt 24.10.8 cortexa7 musl toolchain, `CFLAGS="-Os -march=armv7-a -mthumb" make -C src
  CC=arm-openwrt-linux-muslgnueabi-gcc wg` (CFLAGS in the environment: on the command line it drops the
  Makefile's defines), then `strip` (35 KB, libc + libgcc_s).

Checked on the unit (2026-12-03): two wireguard-go interfaces handshake over 127.0.0.1; vpncli with a wg
profile against a local wireguard-go server: connected, lan=vpn, `check` not blocked by the daemon, disable
leaves no interface, process or rule; ~4.8 MB RSS per interface. Throughput not measured yet.
