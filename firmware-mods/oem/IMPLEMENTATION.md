# Implementation instructions: H3S firmware features

**Product:** Notion 5G CPE (H3S P52HL, ASR1901) · **Requested by:** H3S (Colombia)

## Update over package 2026-12-09-1826 (fixes for rare timing cases)

We tested your firmware built from `h3s-firmware-oem-2026-12-09-1826.zip` end to end: everything works, including
the WireGuard kernel module (thank you: WireGuard through the outbound VPN is now about 4 times faster). This package
fixes rare cases that only happen when two actions coincide in the same second, or after a crash. Each one was
reproduced on your firmware and verified fixed. **It replaces the 1826 package completely**; only the files below
differ. Nothing changes in the kernel, the modules or the build.

**Your firmware of 2026-12-14 (kernel #31, Dec 14 09:27) has only part of this package.** `vpncli.sh`, `ocgw.sh`
and `firewall.netparam.sh` are correct. Missing: the last lines of `/usr/sbin/tunvpn.sh` (the `check`, `restart`,
`start` and `stop` lines must call `locked ...`; without them the new lock is never used), and the 4 web page `.js`
files, which are still the 1826 ones. **Please copy these 8 files from `files/` byte for byte, do not edit them by
hand**, then check each one on the device with `md5sum`: it must show exactly the MD5 in the table.

| Fix | File (copy from `files/`) | MD5 on the device |
|---|---|---|
| **Network parameter:** its rules could be missing when another script was changing firewall rules in the same second (`iptables` failed on the xtables lock, and the script still reported success). It now waits for the lock (`-w`). | `/system/etc/firewall.netparam.sh` | `f30c650603dc0689eb794c22b6053715` |
| **Captive portal:** disabling it while the crontab check was restarting it could leave the LAN blocked with the portal off. Turning it off now also restores the fast path, unless the network parameter or the outbound VPN still needs it bypassed. | `/usr/sbin/ocgw.sh` | `c95d5c0a591fa4bb8053b98ecf168a3a` |
| **Management VPN:** a restart from the web page at the same moment as the crontab check could start two OpenVPN processes, and Stop did not end them. Now serialized with a lock (`flock`), and Stop also ends any leftover process. Also the pid check below. | `/usr/sbin/tunvpn.sh` | `d6a59ded913c583b2a4ca756feb44fa6` |
| **Outbound VPN:** after an OpenVPN crash, a pid file pointing to an unrelated process prevented the restart, and Restart killed that process. The pid is now checked against the OpenVPN command line (same fix in `tunvpn.sh`). | `/usr/sbin/vpncli.sh` | `f6435d3448764ab774912453a2f9ed86` |
| **Web pages:** Reconnect and Install CA no longer overwrite fields typed but not applied yet. | `/system/etc/www/js/panel/router/tunvpn.js` | `ab9dde7406b23f6fd9e78389b797c784` |
| **Web pages:** Fetch certificate, upload certificate and kick no longer overwrite fields typed but not applied yet. | `/system/etc/www/js/panel/router/omnicapgw.js` | `921e7078d7b23791a73aa74add2be2fb` |
| **Web pages:** Apply of the network parameter no longer stays grey if the first load fails. | `/system/etc/www/js/panel/router/netparam.js` | `a4e7df0ce00dbe2fdb119bfe04b0e83f` |
| **Web pages:** two harmless JavaScript console errors removed (leaving the outbound VPN page while it refreshes). | `/system/etc/www/js/panel/router/vpncli.js` | `5c8dfba492139d566ac3892d0d8b6e8d` |

Every other file is unchanged (same bytes as 1826), except `/usr/sbin/omnicap-gw`: rebuilt from the same code, only
its embedded build stamp differs; keep the one you have.

## Update over package 2026-12-07-2319 (one improvement to the outbound VPN, one optional request)

We tested your firmware built from `h3s-firmware-oem-2026-12-07-2319.zip` end to end: both fixes of that package
work. This package adds one improvement. **It replaces the 2319 package completely**; only one file differs.

| Change | Files |
|---|---|
| **Outbound VPN applies its rules as soon as the tunnel connects.** Before, the rules were checked once a minute (crontab), so after every boot or reconnect LAN clients waited up to 60 s more: with the default settings they had no internet for that time, and with "allow internet if the VPN is down" ticked their traffic kept going out without the VPN although the VPN was already connected. Now a short background wait applies the rules 1-2 s after the tunnel connects. Tested on your firmware: boot, reconnect, enable/disable from the web page, dual WAN, OpenVPN and WireGuard. | `/usr/sbin/vpncli.sh` |

Every other file is unchanged (same bytes as 2319), except `/usr/sbin/omnicap-gw`: rebuilt from the same code, only
its embedded build stamp differs; the one you already have (from 0035) is fine, keep it if you prefer.

### Optional request: WireGuard kernel module

Please add the WireGuard kernel module to this build. It only makes WireGuard profiles of the outbound VPN faster
and lighter (today they run in userspace: about 72 Mbps maximum and 4-6 MB of RAM).

**Nothing else changes.** Keep `/usr/sbin/wireguard-go` and `/usr/sbin/wg` in the image: `vpncli.sh` uses the
kernel module when it is present and `wireguard-go` otherwise, with no change to our files. **If you cannot do it,
just tell us and skip this section; everything works as today.**

1. **Kernel.** Build it from your own kernel tree (your kernel has its own structure layouts, so a module built
   elsewhere is not safe). Your kernel seems to contain the 5.4 WireGuard backport already: it exports
   `chacha_block_generic`, which only the backport adds (OpenWrt 21.02
   `target/linux/generic/backport-5.4/080-wireguard-*`). If `drivers/net/wireguard/` exists in your tree, set:

       CONFIG_WIREGUARD=m
       # CONFIG_WIREGUARD_DEBUG is not set

   (OpenWrt package `kmod-wireguard`). Build it as a module (`=m`, not `=y`). Accept what Kconfig selects with it
   (`NET_UDP_TUNNEL`, `DST_CACHE`, `CRYPTO_LIB_CURVE25519`, `CRYPTO_LIB_CHACHA20POLY1305`, `ARM_CRYPTO`,
   `CRYPTO_CHACHA20_NEON`, `CRYPTO_POLY1305_ARM`, `CRYPTO_CURVE25519_NEON`). If `curve25519-core.S` does not
   assemble with your toolchain, disable only `CRYPTO_CURVE25519_NEON`.
   If the directory does not exist: apply that OpenWrt patch series, or build `wireguard-linux-compat`
   v1.0.20220627 against your tree.
2. **Image.** `wireguard.ko` and every module it depends on (`modinfo -F depends wireguard.ko`, recursively;
   usually `libchacha`, `chacha-neon`, `libpoly1305`, `poly1305-arm`, `libchacha20poly1305`, `libcurve25519`,
   `libcurve25519-generic`, `curve25519-neon`). Keep `udp_tunnel.ko`, `ip6_udp_tunnel.ko` and the full `ip`
   (iproute2) binary, already present.
3. **Load at boot.** A file `/etc/modules.d/wireguard` listing the modules in dependency order, `wireguard` last.
4. **Check on a unit and send us the output, and which option of step 1 you used:**

       lsmod | grep wireguard
       ip link add wgtest type wireguard && ip link del wgtest && echo OK
       dmesg | grep -i -e wireguard -e oops -e BUG

H3S will then test WireGuard profiles on the new firmware (kernel module in use, speed, memory, reboots).

## Update over package 2026-12-07-0301 (two fixes found testing your new firmware)

We tested your firmware built from `h3s-firmware-oem-2026-12-07-0301.zip` end to end (web UI, a phone on Wi-Fi,
cable and SIM). Everything works except two cases, fixed in this package. **It replaces the 0301 package
completely**; only the files below differ from it.

| Fix | Files |
|---|---|
| **Outbound VPN with "Banda ancha dual" (WAN + mobile backup).** With dual WAN enabled, LAN clients had no internet while the outbound VPN was on: the dual-WAN routing rules (priority 1001 and up) ran before the VPN rule (7510) and sent the traffic to the WAN, where the VPN's kill switch blocked it (nothing leaked). The VPN rule now has priority **900**, ahead of them (not 1000-3999: stopping dual WAN deletes every rule in that range). Tested: the VPN keeps working while the unit switches between SIM and cable. | `/usr/sbin/vpncli.sh` (one line: `PRIO=900`) |
| **Network parameter option "Aplicar a todas las conexiones" after a reboot.** At boot, `/usr/bin/router` writes `bypass_fastpath` once, after the firewall applied the option, and turns it off until the next firewall reload. A crontab line now checks every minute and sets it again (only if the option set it). Tested: back on about 1-2 minutes after boot. | `/system/etc/firewall.netparam.sh` (new `check` mode); `/system/etc/crontabs/root` (+ `* * * * * /system/etc/firewall.netparam.sh check`, 1 line added, none removed) |

Every other file is unchanged (same bytes as 0301), except `/usr/sbin/omnicap-gw`: rebuilt from the same code, only its embedded build stamp (commit) differs. Optional question, **no change needed on your side** (do not modify `/usr/bin/router`): which setting does it read when it
writes `bypass_fastpath` at boot? The package works without the answer; knowing it would only let us remove the 1-2 minute gap after boot.

## Update over package 2026-12-07-0035 (network parameter: new option)

This package **replaces `h3s-firmware-oem-2026-12-07-0035.zip` completely**. If you have not built that one
yet, use this one instead: it contains everything from it.

**What we found.** The network parameter works, but some long-lived connections, such as VPNs, drop every few
minutes. The cause is the hardware fast path (`mfp.ko`): it forwards most packets without passing through
netfilter, so the network parameter is not applied to them. On a 1.199.022 unit only about 7% of the packets
leaving the mobile interface went through the network parameter rule. With the fast path bypassed, all
traffic goes through the firewall and the drops stop (35 minutes without a drop, versus one every 7-11 minutes). (While the captive portal or the
outbound VPN is running the fast path is already bypassed, so this happens only when neither is in use.)

**What we changed.** "Parámetro de red" has a new checkbox, "Aplicar a todas las conexiones…". While the network
parameter is enabled, it bypasses the fast path with the same global switch the captive portal and the outbound
VPN already use (`/sys/kernel/fastpath/fp_forward/bypass_fastpath` = `1`). It does not touch the `ccinet*`
interfaces. **It is off by default**: units leave the factory with the fast path on, exactly as today, because
without the fast path the CPU forwards all traffic and speed can drop.

| Change | Files |
|---|---|
| **Changed:** outbound VPN | `/usr/sbin/vpncli.sh`: when it stops, it keeps the fast path bypassed if the network parameter option needs it (one condition added) |
| **Changed:** network parameter | `/system/etc/firewall.netparam.sh`, `/system/etc/www/netparam.cgi`, `/system/etc/www/html/router/netparam.html`, `/system/etc/www/js/panel/router/netparam.js`, `/system/etc/config/netparam` (+ `option fastpath_off '0'`) |
| **Lines added, none removed** | `/system/etc/www/properties/Messages_{es,en,cn}.properties` (+ `lt_NetParam_fastpath`, 1 line each) |
| **Unchanged** (same bytes as 2026-12-07-0035) | every other file, except `/usr/sbin/omnicap-gw`: rebuilt from the same code, only its embedded build stamp (commit) differs |

No kernel or build change is needed: the option only writes to `/sys/kernel/fastpath`, which your firmware
already has. If you prefer to fix this inside the fast path instead (apply the network parameter to the packets it
forwards), tell us; then this option is not needed.

## Update over package 2026-11-26 (your firmware 1.199.022_20261201)

You already built `h3s-firmware-oem-2026-11-26.zip` into firmware **1.199.022_20261201** (network parameter,
management VPN and captive portal). **This package replaces that one completely**: apply all of it over your
current sources, as described in the steps below. Nothing is removed and there is no file to delete.

What changed since 2026-11-26:

| Change | Files |
|---|---|
| **New:** outbound VPN | `/system/etc/config/vpncli`, `/system/etc/www/vpncli.cgi`, `/system/etc/www/html/router/vpncli.html`, `/system/etc/www/js/panel/router/vpncli.js`, `/usr/sbin/vpncli.sh`, `/usr/sbin/wg`, `/usr/sbin/wireguard-go` (+ strings in `merge/vpn-portal/i18n/vpncli/`) |
| **Fixed:** the captive portal could stay open after a firewall reload | `/usr/sbin/omnicap-gw`, `/usr/sbin/ocgw.sh` (replace both) |
| **Lines added, none removed** | `/system/etc/config/firewall` (+ `config include 'vpncli'`, 6 lines), `/system/etc/crontabs/root` (+ `vpncli.sh check`, 1 line), `/system/etc/www/index.html` (+ 1 `<script>` line), `/system/etc/www/xml/ui_mifi.xml` (+ 1 menu entry), `/system/etc/www/properties/Messages_{es,en,cn}.properties` (+ strings) |
| **Unchanged** (same bytes as 2026-11-26) | every other file, including the management VPN (`tunlite.ko`, `openvpn`, `tunvpn.*`); the network parameter changes only in the update above |

Your 1.199.022 kernel (built 2026-12-01) already has TUN (`tun.ko`, checked on a unit): keep it (Step 1). WireGuard needs nothing to build (Step 1b).
If you merge instead of replacing (`merge/` scripts), running them on your 1.199.022 sources only adds what is
missing; nothing is duplicated.

The rest of this document describes the full package.

This package adds **three** features to the firmware: the **management VPN**, the **captive portal** and the
**outbound VPN**.

The network parameter (TTL) was first delivered in `netparam-oem-2026-11-24.zip`. This package adds one option to
it (see the update at the top); everything else in it works as before. The shared web UI files (`index.html`,
`config/firewall`, `Messages_*.properties`) are the ones you already have with lines **added and none removed**.

| Feature | Where in the web UI | What it does |
|---|---|---|
| Network parameter | Router → System Settings → Diagnostics, section "Parámetro de red" | already delivered; new option "Aplicar a todas las conexiones" (off by default) |
| Management VPN | Router → Advanced Settings → "VPN de gestión" (below "VPN") | OpenVPN client to a management server chosen by the operator (empty by default) |
| Captive portal | Router → Advanced Settings → "Portal cautivo" (below "VPN") | Wi-Fi/LAN clients must log in on the H3S portal (RADIUS) before browsing |
| Outbound VPN | Router → Advanced Settings → "VPN de salida" (below "Portal cautivo") | Wi-Fi/LAN clients browse through a commercial VPN (OpenVPN or WireGuard profile, e.g. Surfshark); the router's own traffic stays on the WAN |

Provisioning of the captive portal is one step in the web UI: the technician pastes the install URL of the
location (from the H3S omnicap panel) and the device identifier, presses "Registrar en omnicap", and the device
registers itself and receives all its settings (this needs the omnicap version with OpenWrt support).

**Default state: all features disabled and empty.** A unit leaves the factory with the management VPN, the
captive portal and the outbound VPN off and without profiles, so the LAN works exactly as today. H3S enables and provisions them from the web UI
only on the units of customers who ask for them.

The firmware must ship **without any H3S data**: no VPN server, user, password or CA certificate, and no portal
URL, RADIUS server, secret or certificate, and no outbound VPN profile or credentials. H3S enters all of that in
the web UI when the unit is provisioned.
The default configuration files of the three features (`tunvpn`, `omnicapgw`, `vpncli`) are already empty; do not
fill them in. `netparam` is as delivered before (enabled, TTL 64), with the new option off.

Everything was tested on a unit with the firmware built 2026-08-17 (kernel built 2026-08-19): provisioning from
an empty configuration using only the web UI, client logins, reboots, firewall reloads and 4G/5G changes. The
outbound VPN and the captive portal fix were also tested on a unit with your firmware 1.199.022_20261201.
Screenshots of the network parameter, management VPN and captive portal pages (after provisioning) are in
`screenshots/`.

## Step 1 — kernel: enable TUN (required)

The management VPN needs the kernel TUN driver (`/dev/net/tun`), which the kernel of the
factory 2026-08-17 firmware does not have. Please enable it (your 1.199.022 kernel already has it: keep it):

```
CONFIG_TUN=m        (or =y)
```

and include the module in the image (`kmod-tun` in OpenWrt). Nothing else in the kernel changes.

The package also contains `tunlite.ko`, a small TUN driver H3S built for the **factory** kernel only
(`5.4.288+ #1 SMP PREEMPT Wed Aug 19 11:26:06 UTC 2026`). It is used only if the kernel has no TUN driver and
the running kernel is exactly that build; on any other kernel it is never loaded. If you enable `CONFIG_TUN`,
you may leave `tunlite.ko` out.

**Keep in the image (already present in the current firmware, do not remove):** `/usr/sbin/ebtables`,
`ip6tables`, and the modules `ebtables`, `ebtable_nat`, `ebt_mark`, `xt_mark`, `xt_mac`, `xt_multiport`,
`xt_conntrack`, `ip_set_hash_ipmac`, `ip6t_REJECT`. The captive portal uses them to apply the portal only on
the LAN ports chosen in the web UI (the kernel has no `br_netfilter`/`physdev`), to bind each client's access
to its IP and MAC, and to close the router's admin services (web UI, SSH) to hotspot clients.

## Step 1b — WireGuard for the outbound VPN (nothing to build)

WireGuard profiles work with this package as it is, like OpenVPN: it ships `/usr/sbin/wireguard-go` (userspace
WireGuard 0.0.20250522; it uses the TUN device of Step 1) and `/usr/sbin/wg` (wireguard-tools 1.0.20250521, `wg`
only, no wg-quick), both built by H3S. Nothing else is needed.

Optional, faster: the WireGuard kernel module; see "Optional request: WireGuard kernel module" at the top.
`vpncli.sh` uses it automatically when present. Not required.

**Keep in the image** (already present): `xt_TCPMSS`, `xt_nat`, `xt_MASQUERADE`, `xt_conntrack`, `ip6t_REJECT`,
and the fw3 custom chains (`forwarding_rule`): the outbound VPN uses them.

## Step 2 — copy `files/` into the image

`files/` mirrors the device filesystem: `files/X` must end up as `/X` on the device, with the same mode.

```
files/usr/sbin/omnicap-gw                                new       0755   captive portal daemon (static ARM binary)
files/usr/sbin/openvpn                                   new       0755   OpenVPN 2.6.23 (mbed TLS 3.6.8, needs only libc and libgcc_s)
files/usr/sbin/ocgw.sh                                   new       0755   start/stop/watchdog of the captive portal
files/usr/sbin/tunvpn.sh                                 new       0755   start/stop/watchdog of the management VPN
files/usr/sbin/vpncli.sh                                 new       0755   profiles, start/stop/watchdog and rules of the outbound VPN
files/usr/sbin/wireguard-go                              new       0755   userspace WireGuard 0.0.20250522 (static ARM binary), see Step 1b
files/usr/sbin/wg                                        new       0755   wireguard-tools 1.0.20250521 (needs only libc and libgcc_s)
files/lib/modules/5.4.288+/tunlite.ko                    new       0644   only for the current kernel, see Step 1
files/system/etc/config/omnicapgw                        new       0644   captive portal settings (empty)
files/system/etc/config/tunvpn                           new       0644   management VPN settings (empty)
files/system/etc/config/vpncli                           new       0644   outbound VPN settings (disabled, no profile)
files/system/etc/config/netparam                         new       0644   network parameter (+ fastpath_off '0')
files/system/etc/config/firewall                         replaces  0644   network parameter (as before) + captive portal and outbound VPN includes
files/system/etc/firewall.netparam.sh                    new       0755   network parameter (+ fast path option)
files/system/etc/crontabs/root                           replaces  0644   + 4 lines
files/system/etc/www/omnicapgw.cgi                       new       0755
files/system/etc/www/tunvpn.cgi                          new       0755
files/system/etc/www/vpncli.cgi                          new       0755
files/system/etc/www/netparam.cgi                        new       0755
files/system/etc/www/html/router/omnicapgw.html          new       0644
files/system/etc/www/html/router/tunvpn.html             new       0644
files/system/etc/www/html/router/vpncli.html             new       0644
files/system/etc/www/html/router/netparam.html           new       0644
files/system/etc/www/js/panel/router/omnicapgw.js        new       0644
files/system/etc/www/js/panel/router/tunvpn.js           new       0644
files/system/etc/www/js/panel/router/vpncli.js           new       0644
files/system/etc/www/js/panel/router/netparam.js         new       0644
files/system/etc/www/index.html                          replaces  0644   + 4 <script> lines
files/system/etc/www/xml/ui_mifi.xml                     replaces  0644   + 3 menu entries
files/system/etc/www/properties/Messages_es.properties   replaces  0644   + strings
files/system/etc/www/properties/Messages_en.properties   replaces  0644   + strings
files/system/etc/www/properties/Messages_cn.properties   replaces  0644   + strings
```

In an OpenWrt buildroot, copy it into the top-level `files/` directory, whose contents go into the root
filesystem of the image as they are:

```
cp -a files/. <openwrt>/files/
```

Or copy it into your root filesystem staging directory before the image is packed.

The files marked "replaces" are the files of package 2026-11-26 (factory 2026-08-17 files plus additions) with
more lines added. **If your current sources of any of them are different** from the 2026-11-26 package files,
do not replace them: run the two scripts in `merge/`
on your root filesystem tree instead. They add the new files and merge the same additions into your versions:

```
merge/netparam/apply-to-rootfs.sh   <rootfs>
merge/vpn-portal/apply-to-rootfs.sh <rootfs>
```

Run them in the order shown. Both scripts are idempotent: on your current tree they only add what is missing,
and running them again changes nothing. (On its own, `merge/netparam` may move its strings to the end of the
`Messages_*.properties` files; `merge/vpn-portal` run after it restores the package order.)

The additions are:

- `index.html`: 4 `<script>` lines (netparam.js after `sipalg.js`; tunvpn.js, omnicapgw.js and vpncli.js after
  `vpn.js`);
- `xml/ui_mifi.xml`: 3 lines after the `mVPN` entry:
  `<ThirdlevelMenu id='mMgmtVPN' implFunction='objMgmtVPN' type='submenuabsent'/>`,
  `<ThirdlevelMenu id='mCaptivePortal' implFunction='objCaptivePortal' type='submenuabsent'/>` and
  `<ThirdlevelMenu id='mVpnOut' implFunction='objVpnOut' type='submenuabsent'/>`;
- `Messages_*.properties`: the lines from `merge/*/i18n` at the end;
- `config/firewall`: 3 include sections at the end: `netparam` (network parameter, as before), `ocgw`
  (`option type 'script'`, `option path '/usr/sbin/ocgw.sh'`, `option reload '1'`, `option family 'any'`): while
  the captive portal is enabled, it keeps the LAN closed at boot and after each firewall reload until the
  portal's rules are back (it does nothing in the factory state); and, after it, `vpncli` (same options, path
  `/usr/sbin/vpncli.sh`): while the outbound VPN is enabled, it puts its routing and firewall rules back after
  each firewall reload (it does nothing in the factory state);
- `crontabs/root`: 4 lines: `* * * * * /usr/sbin/tunvpn.sh check`, `* * * * * /usr/sbin/ocgw.sh check` and
  `* * * * * /usr/sbin/vpncli.sh check`. These start the services at boot (within one minute) and restart them
  if they stop. They do nothing while
  the feature is disabled in the web UI, which is the factory state. The fourth,
  `* * * * * /system/etc/firewall.netparam.sh check`, puts the network parameter's fast path option back if
  something else turned it off (it does nothing while the option is off, which is the factory state).

## Step 3 — do not change anything else

- Do not edit, rebuild or translate the files of this package (the UI strings are already in es/en/cn).
- Do not put any server, user, password, certificate, URL or secret in the image.
- The services write only to `/data/tunvpn/`, `/data/omnicap-gw/` and `/data/vpncli/` (created at run time) and
  to `/tmp` / `/var/run`.
- The captive portal, the outbound VPN and the network parameter ("Aplicar a todas las conexiones") write `1` to
  `/sys/kernel/fastpath/fp_forward/bypass_fastpath` while they need every forwarded packet to go through
  netfilter. Keep that file writable by root.
- Factory reset must restore `/system/etc/config/tunvpn`, `/system/etc/config/omnicapgw` and
  `/system/etc/config/vpncli` to the files of this package and delete `/data/tunvpn/`, `/data/omnicap-gw/` and
  `/data/vpncli/` (they hold the provisioned certificates, VPN profiles and keys).

## Step 4 — build and send us the version

Build the firmware as usual and send H3S the new firmware version. H3S will verify it with its own test tools.
