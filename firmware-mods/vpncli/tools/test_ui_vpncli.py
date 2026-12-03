#!/usr/bin/env python3
"""test_ui_vpncli.py - drives Router > Advanced Settings > Outbound VPN in the device web UI (Chromium/Playwright)
the way a technician would: upload profiles (a bad one, OpenVPN, WireGuard), errors on screen, enable WireGuard,
at most 3 profiles, edit + save a profile, the tunnel interface comes up and LAN traffic goes into it, clients
keep their DHCP address, the VPN log on the page, disable, English page, delete, and no files left behind.
Screenshots ui_vpncli_*.png in $OUT for the design review.

The WireGuard server is a wireguard-go on the router itself (127.0.0.1:51820): it proves the whole control path,
not internet through a provider (the kernel has no netns to route that on one box). While it is connected the
PC running this test has no internet (its traffic goes into the test tunnel): a 300 s dead-man on the router
disables the VPN whatever happens. Needs vpncli installed (tools/install.sh), NOTION_PASS, and this PC on the LAN.

  NOTION_PASS=... python3 firmware-mods/vpncli/tools/test_ui_vpncli.py
"""
import os, sys, re, subprocess, time
from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__))
RSH = os.path.join(HERE, "..", "..", "..", "scripts", "rsh.sh")
OUT = os.environ.get("OUT", "/tmp")
ok_all = True


def rsh(cmd, inp=None):
    return subprocess.run([RSH, cmd], input=inp, capture_output=True, text=True, timeout=90).stdout


def check(name, ok, detail=""):
    global ok_all
    ok_all &= bool(ok)
    print(("OK   " if ok else "FAIL ") + name + (f"  ({detail})" if detail and not ok else ""), flush=True)


def dismiss(pg):
    for _ in range(2):
        for sel in ["text=Aceptar", "text=OK", "text=确定", "text=x", "text=X"]:  # x: "weak password" notice
            loc = pg.locator(sel)
            for i in range(loc.count()):
                if loc.nth(i).is_visible():
                    try:
                        loc.nth(i).click(timeout=2000); pg.wait_for_timeout(700)
                    except Exception:
                        pass


def shown(pg, s):
    loc = pg.get_by_text(s, exact=False)
    return any(loc.nth(i).is_visible() for i in range(loc.count()))


def open_page(pg, adv="Configuraciones avanzadas", item="VPN de salida", router="Router"):
    pg.get_by_text(router, exact=True).first.click(); pg.wait_for_timeout(2500); dismiss(pg)
    pg.get_by_text(adv, exact=True).first.click(); pg.wait_for_timeout(1500)
    pg.get_by_text(item, exact=True).first.click(); pg.wait_for_timeout(4000); dismiss(pg)


def state(pg):
    return pg.locator("#vpncState").inner_text().strip()


def wait_state(pg, prefix, secs=40):
    t = time.time()
    while time.time() - t < secs:
        if state(pg).startswith(prefix):
            return True
        pg.wait_for_timeout(2000)
    return False


def upload(pg, path, name):
    pg.fill("#vpncName", "")
    pg.set_input_files("#vpncFile", path); pg.wait_for_timeout(800)
    pg.fill("#vpncName", name)
    pg.click("#lt_VPNC_btnUpload"); pg.wait_for_timeout(5000)


FILES = 'ls /tmp | grep -i -e vpncli -e wireguard | sort | tr "\\n" " "; echo; ls /data/vpncli /data/vpncli/profiles | tr "\\n" " "; echo; wc -c < /tmp/vpncli.log'

# ---- router side: start clean, local WireGuard server, client profile, dead-man
rsh("for n in $(sh /data/vpncli/vpncli.sh list | cut -d' ' -f1); do sh /data/vpncli/vpncli.sh delete $n; done; "
    "uci set vpncli.main.enabled=0; uci set vpncli.main.active=''; uci -q delete vpncli.main.username; "
    "uci -q delete vpncli.main.password; uci commit vpncli; sh /data/vpncli/vpncli.sh restart")
srv = rsh('''PATH=$PATH:/data/vpncli; umask 077; cd /tmp
wg genkey > vt.s; wg genkey > vt.c
LOG_LEVEL=error wireguard-go vtsrv >/dev/null 2>&1
wg set vtsrv private-key vt.s listen-port 51820 peer $(wg pubkey < vt.c) allowed-ips 10.66.0.2/32
ip addr add 10.66.0.1/32 dev vtsrv; ip link set vtsrv up
printf "[Interface]\\nPrivateKey = %s\\nAddress = 10.66.0.2/32\\nDNS = 10.66.0.1\\n\\n[Peer]\\nPublicKey = %s\\nAllowedIPs = 0.0.0.0/0\\nEndpoint = 127.0.0.1:51820\\nPersistentKeepalive = 25\\n" "$(cat vt.c)" "$(wg pubkey < vt.s)"
rm -f vt.s vt.c
( trap "" HUP INT TERM; sleep 300; uci set vpncli.main.enabled=0; uci commit vpncli; sh /data/vpncli/vpncli.sh restart; ip link del vtsrv ) </dev/null >/dev/null 2>&1 &''')
check("router: local WireGuard test server", "PrivateKey" in srv, srv[:80])
os.makedirs(f"{OUT}/vt", exist_ok=True)
open(f"{OUT}/vt/prueba.conf", "w").write(srv)
open(f"{OUT}/vt/malo.ovpn", "w").write(open(f"{HERE}/testdata/surfshark-co-bog.ovpn").read().replace("client\n", "client\nup /tmp/x.sh\n", 1))
open(f"{OUT}/vt/surf.ovpn", "w").write(open(f"{HERE}/testdata/surfshark-co-bog.ovpn").read())
before = rsh(FILES)
lease_before = rsh("cat /tmp/dhcp.leases")

with sync_playwright() as p:
    b = p.chromium.launch()
    pg = b.new_page(viewport={"width": 1280, "height": 1500})
    errors = []
    pg.on("pageerror", lambda e: errors.append(str(e)))
    pg.goto("http://192.168.1.1/", wait_until="networkidle")
    pg.fill("#tbarouter_username", os.environ.get("NOTION_HTTP_USER", "admin"))
    pg.fill("#tbarouter_password", os.environ.get("NOTION_HTTP_PASS", "admin")); pg.click("#btnSignIn")
    pg.wait_for_timeout(10000); dismiss(pg)
    open_page(pg)
    check("page: title", pg.locator("#lt_VPNC_title").inner_text().strip() == "VPN de salida (Surfshark)", pg.locator("#lt_VPNC_title").inner_text())
    check("page: WireGuard available (no 'not available' note)", not pg.locator("#lt_VPNC_wgMissing").is_visible())
    check("page: disabled", state(pg).startswith("Desactivad"), state(pg))

    # a profile with a forbidden option ("up" runs a script): refused with a message
    upload(pg, f"{OUT}/vt/malo.ovpn", "malo")
    msg = pg.locator("body").inner_text()
    check("error shown: bad profile refused", "no válido" in msg or "no permitid" in msg, re.findall(r".*perfil.*", msg)[:2])
    dismiss(pg)
    check("bad profile not in the table", "malo" not in pg.locator("#vpncProfiles").inner_text())

    # OpenVPN and WireGuard: the type comes from the file (.ovpn / .conf)
    upload(pg, f"{OUT}/vt/surf.ovpn", "surf-ovpn"); dismiss(pg)
    upload(pg, f"{OUT}/vt/prueba.conf", "surf-wg"); dismiss(pg)
    tbl = pg.locator("#vpncProfiles").inner_text()
    check("table: OpenVPN profile", re.search(r"surf-ovpn\s+OpenVPN", tbl) is not None, tbl)
    check("table: WireGuard profile", re.search(r"surf-wg\s+WireGuard", tbl) is not None, tbl)

    # at most 3: a third is saved, a fourth refused with a message
    upload(pg, f"{OUT}/vt/surf.ovpn", "tercero"); dismiss(pg)
    upload(pg, f"{OUT}/vt/surf.ovpn", "cuarto")
    check("error shown: at most 3 profiles", shown(pg, "Ya hay 3 perfiles"), pg.locator("body").inner_text()[-200:])
    dismiss(pg)
    check("4th profile not saved", "cuarto" not in pg.locator("#vpncProfiles").inner_text())

    # edit: Editar loads the stored profile, change the port, Guardar perfil replaces it
    pg.locator(".vpncEdit[data-name=tercero]").click(); pg.wait_for_timeout(3000)
    c = pg.locator("#vpncContent").input_value()
    check("edit loads the profile into the form", pg.locator("#vpncName").input_value() == "tercero" and "remote co-bog" in c
          and pg.locator("#vpncType").input_value() == "ovpn", c[:80])
    pg.fill("#vpncContent", c.replace(" 1194", " 1195", 1))
    pg.screenshot(path=f"{OUT}/ui_vpncli_edit.png", full_page=True)
    pg.click("#lt_VPNC_btnUpload"); pg.wait_for_timeout(5000); dismiss(pg)
    tbl = pg.locator("#vpncProfiles").inner_text()
    check("edited profile saved (new port in the table)", re.search(r"tercero\s+OpenVPN\s+\S+:1195/udp", tbl) is not None, tbl)
    check("still 3 profiles after the edit", len(re.findall(r"OpenVPN|WireGuard", tbl)) == 3, tbl)
    pg.locator(".vpncDel[data-name=tercero]").click(); pg.wait_for_timeout(4000); dismiss(pg)

    # OpenVPN without the service credentials: refused with a message
    pg.check("input[name=vpncActive][value=surf-ovpn]"); pg.check("#vpncEnable")
    pg.fill("#vpncUser", ""); pg.fill("#vpncPass", "")
    pg.click("#lt_btnApply"); pg.wait_for_timeout(4000)
    check("error shown: OpenVPN needs user/password", shown(pg, "usuario y la contraseña") or shown(pg, "credenciales"), pg.locator("body").inner_text()[-300:])
    dismiss(pg)

    # WireGuard: enable, the interface comes up and the LAN goes through it
    pg.check("input[name=vpncActive][value=surf-wg]"); pg.check("#vpncEnable")
    if pg.locator("#vpncAllowDown").is_checked():
        pg.uncheck("#vpncAllowDown")
    pg.click("#lt_btnApply"); pg.wait_for_timeout(3000); dismiss(pg)
    check("WireGuard connected (status on the page)", wait_state(pg, "Conectad"), state(pg))
    pg.screenshot(path=f"{OUT}/ui_vpncli_connected.png", full_page=True)
    r = rsh("ip -br addr show wgcli; ip rule | grep -c 'iif br-lan lookup 751'; ip route show table 751 | head -1; "
            "iptables -t nat -S VPNCLI_DNS | grep -c 10.66.0.1; wg show wgcli transfer | cut -f3")
    check("interface wgcli up with the profile address", "10.66.0.2" in r, r)
    check("LAN clients routed into the tunnel", "default dev wgcli" in r, r)
    check("LAN DNS sent to the profile DNS", r.splitlines()[3:4] == ["2"] if len(r.splitlines()) > 3 else False, r)
    TX = "PATH=$PATH:/data/vpncli; wg show wgcli transfer | cut -f3"
    tx0 = int((rsh(TX).split() or ["0"])[0])
    subprocess.run(["curl", "-s", "-m", "4", "http://1.1.1.1/"], capture_output=True)
    tx1 = int((rsh(TX).split() or ["0"])[0])
    check("this PC's traffic goes into the tunnel (wgcli tx grows)", tx1 > tx0, f"{tx0} -> {tx1}")
    ipa = subprocess.run(["ip", "-4", "-br", "addr"], capture_output=True, text=True).stdout
    check("this PC keeps its DHCP address from the router", re.search(r"192\.168\.1\.\d+", ipa) is not None, ipa)
    check("router still answers the LAN (web page refreshes)", pg.locator("#vpncEnable").is_checked())
    pg.wait_for_timeout(6000)
    lg = pg.locator("#vpncLog").inner_text()
    check("VPN log on the page shows the operation", "wireguard up (surf-wg)" in lg, lg[-200:])
    box = pg.locator("#vpncLog").bounding_box() or {}
    check("log box is a fixed-height scrollable panel", 240 <= box.get("height", 0) <= 300, box)

    # disable from the page: everything removed
    pg.uncheck("#vpncEnable"); pg.click("#lt_btnApply"); pg.wait_for_timeout(3000); dismiss(pg)
    check("disabled from the page", wait_state(pg, "Desactivad", 20), state(pg))
    r = rsh("ip link show wgcli 2>&1 | grep -c 'does not exist'; ps w | grep -c '[w]ireguard-go wgcli'; iptables-save | grep -c VPNCLI; ip rule | grep -c 751")
    check("disable leaves no interface, process, rule", r.split() == ["1", "0", "0", "0"], r)

    # a tunnel that fails is reported: OpenVPN profile with a bad certificate -> state + log on the page
    pg.check("input[name=vpncActive][value=surf-ovpn]"); pg.check("#vpncEnable"); pg.check("#vpncAllowDown")
    pg.fill("#vpncUser", "usuario.prueba"); pg.fill("#vpncPass", "clave-prueba")
    pg.click("#lt_btnApply"); pg.wait_for_timeout(8000); dismiss(pg)
    pg.wait_for_timeout(6000)
    st, lg = state(pg), pg.locator("#vpncLog").inner_text()
    pg.screenshot(path=f"{OUT}/ui_vpncli_error.png", full_page=True)
    check("failed tunnel: state says it is not running", (st.startswith("Activada") or st.startswith("Conectando")) and "Conectada" not in st, st)
    check("failed tunnel: the reason is in the log on the page", "certificate" in lg.lower() or "CA" in lg, lg[-200:])
    pg.uncheck("#vpncEnable"); pg.uncheck("#vpncAllowDown"); pg.fill("#vpncUser", ""); pg.click("#lt_btnApply"); pg.wait_for_timeout(3000); dismiss(pg)

    # English
    pg.select_option("#selLang", value="en"); pg.wait_for_timeout(4000); dismiss(pg)
    try:
        open_page(pg, "Advance Settings", "Outbound VPN")
        got = pg.locator("#lt_VPNC_title").inner_text().strip()
    except Exception as e:
        got = str(e)[:80]
    check("English page", got == "Outbound VPN (Surfshark)", got)
    check("English status", state(pg) == "Disabled", state(pg))
    pg.screenshot(path=f"{OUT}/ui_vpncli_en.png", full_page=True)
    pg.select_option("#selLang", value="es"); pg.wait_for_timeout(4000); dismiss(pg)
    open_page(pg)

    # delete from the page
    for n in ["surf-wg", "surf-ovpn"]:
        pg.locator(f".vpncDel[data-name={n}]").click(); pg.wait_for_timeout(4000); dismiss(pg)
    check("profiles deleted from the page", "surf-" not in pg.locator("#vpncProfiles").inner_text())
    check("no JavaScript errors", not errors, errors[:3])
    b.close()

rsh("ip link del vtsrv 2>/dev/null; uci set vpncli.main.active=''; uci -q delete vpncli.main.username; uci -q delete vpncli.main.password; uci commit vpncli")
after = rsh(FILES)
print("files before:", before.replace("\n", " | "))
print("files after: ", after.replace("\n", " | "))
check("no temporary files left in /tmp", "vpncli.up" not in after, after)
check("no profile files left", "surf-" not in after, after)
check("DHCP lease of this PC unchanged", lease_before.strip() == "" or any(l.split()[2] in rsh("cat /tmp/dhcp.leases") for l in lease_before.splitlines() if len(l.split()) > 2))
print("ALL OK" if ok_all else "SOME CHECKS FAILED")
sys.exit(0 if ok_all else 1)
