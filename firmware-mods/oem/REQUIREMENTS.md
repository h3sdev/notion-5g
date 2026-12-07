# Requirements: H3S firmware features (what H3S checks on the delivered firmware)

Network parameter (TTL): already delivered in netparam-oem-2026-11-24; R0–R12 of that package must still pass
(with 16 `lt_NetParam_*` strings instead of 15, and `option fastpath_off '0'` in `config/netparam`), plus:

- **All connections option (new):** "Parámetro de red" has the checkbox "Aplicar a todas las conexiones…",
  unchecked by default. Checked and saved with the network parameter enabled,
  `/sys/kernel/fastpath/fp_forward/bypass_fastpath` reads `1`, also after a firewall reload and a reboot.
  Unchecking it, disabling the network parameter, "Como de fábrica" or "Valor recomendado" put it back to `0`,
  unless the captive portal is enabled or the outbound VPN is active.

## Factory state

- F1. `uci show tunvpn` and `uci show omnicapgw` show the files of this package: both disabled, no server, user,
  password, URL, NAS identifier, RADIUS server, secret, login name, omnicap URL or token.
- F2. `/data/tunvpn/` and `/data/omnicap-gw/` have no certificate, password or generated configuration.
- F3. No firewall rule, ipset or tc class of the captive portal exists (`iptables -S | grep OCGW` is empty): the
  network is open as in the current firmware.
- F4. `/dev/net/tun` can be created: `/proc/misc` lists `tun` after `tunvpn.sh check`/start, using the kernel TUN
  driver (`CONFIG_TUN`).
- F6. `/etc/config/firewall` has the include `ocgw` (path `/usr/sbin/ocgw.sh`, reload 1); the vendor fastpath
  bypass file is writable (`/sys/kernel/fastpath/fp_forward/bypass_fastpath`).
- F5. The captive portal's kernel support is there: `ebtables -t nat -L` and `ip6tables -S` run, and `ebt_mark`,
  `xt_mark`, `xt_mac`, `xt_multiport`, `ip_set_hash_ipmac` are loaded or loadable.
- F7. Outbound VPN: `uci show vpncli` shows the file of this package (`enabled '0'`, `allow_down '0'`, `active`
  empty, no `username`/`password`); `/data/vpncli/` is absent or empty (no profile); no `VPNCLI_*` chain in
  `iptables`/`ip6tables` (filter, nat, mangle), no `ip rule` with priority 7510 and no `/var/run/vpncli.exitif`.
  `/etc/config/firewall` has the include `vpncli` (path `/usr/sbin/vpncli.sh`, reload 1) after `ocgw`.
- F8. WireGuard for the outbound VPN: `/usr/sbin/wg` and `/usr/sbin/wireguard-go` of this package run
  (`wg --version`, `wireguard-go --version`). A kernel `wireguard` module is optional; when present it is used.
- F9. Factory reset restores `/system/etc/config/vpncli` to the file of this package and deletes `/data/vpncli/`.

## Web UI

- U1. Router → Advanced Settings shows "VPN de gestión", "Portal cautivo" and "VPN de salida" (in that order)
  right below "VPN", in Spanish, English and Chinese; the other menu entries and pages are unchanged.
- U2. The three pages work only with a logged-in web session (the CGIs answer 401 without it and 403 to a POST
  without `X-Requested-With`) and validate every value; passwords, secrets and tokens are never shown.
- U3. Management VPN: the CA certificate is installed from the page; the VPN cannot be enabled without it; after
  entering server, port, protocol, user and password it connects and shows its IP, the traffic and the log.
- U5. Captive portal registration: with the install URL of a location (omnicap panel) and an identifier, the
  page registers the device in omnicap and fills in every setting by itself; the portal runs with the secure
  login and the certificate downloaded from omnicap.
- U4. Captive portal: after entering the portal URL, NAS identifier, RADIUS server/secret and the secure login
  (name, port, certificate downloaded from omnicap or pasted), the page shows "Funcionando", the login URL
  (`https://<name>:<port>/login`), the certificate and the connected clients, and can disconnect a client.
- U6. Outbound VPN: Surfshark OpenVPN `.ovpn` (with the service user/password) and WireGuard `.conf` profiles
  are uploaded from the page (several, one active); an OpenVPN profile whose certificates come as separate files
  (`ca.crt`, `client.crt`, `client.key`, `ta.key`) is uploaded with the optional certificate fields and stored with
  them inline; a profile with a directive outside the whitelist (`up`, `plugin`, `PostUp`, ...) is refused
  (`script-security` and `route-delay` are dropped, never honored); after enabling, the page shows connected, the tunnel IP,
  the server, the DNS, the traffic and the log; the password and the private keys are never shown.

## Behavior

- B1. Provisioned values survive reboot; all enabled services are running within 2 minutes of power-on.
- B2. The VPN reconnects by itself after the mobile link drops or changes (4G/5G).
- B3. A Wi-Fi/LAN client is redirected to the portal, logs in (credential sent over HTTPS), browses with the
  time and speed limits of its package, and is reported to RADIUS (start, interim, stop).
- B4. Firewall reloads/restarts do not open the network: the LAN stays closed (excluded ports and bypass MACs
  apart) until the portal has restored its rules, within 10 seconds.
- B6. If the captive portal is enabled but cannot run, Wi-Fi/LAN clients cannot browse (fail closed) and the page
  says so; at boot the LAN is closed from the first firewall start, not open until the portal starts.
- B7. Enabling the portal or registering it from a browser on a captured port without a bypass MAC is refused
  with a message (the technician would lose the web UI).
- B5. Disabling a feature in the web UI stops it and removes all of its rules.
- B8. Outbound VPN enabled: LAN clients leave through the tunnel (their public IP is the VPN server's) and their
  DNS goes through the tunnel; the router's own traffic (management VPN, captive portal RADIUS/omnicap, the VPN
  server connection) stays on the normal WAN (mobile or Wi-Fi). The web UI stays reachable from the LAN and over
  the management VPN.
- B9. Outbound VPN fail closed: while the tunnel is down (or the profile cannot run) LAN clients have no internet,
  IPv4 nor IPv6, unless "allow internet if the VPN is down" is checked. This survives firewall reloads and 4G/5G
  changes (rules back within one minute at most, at once on a firewall reload).
- B10. Captive portal + outbound VPN: the upload speed limit of each client applies on the tunnel while the
  outbound VPN is connected and on the WAN otherwise (mobile or Wi-Fi WAN).
