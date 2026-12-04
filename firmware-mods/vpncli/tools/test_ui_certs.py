#!/usr/bin/env python3
"""test_ui_certs.py - Outbound VPN page: an OpenVPN profile whose certificates come as separate files
(ca.crt, client.crt, client.key, ta.key) next to an .ovpn that references them, the way some providers and
pfSense/easy-rsa exports deliver it. The page must put them into the profile as inline blocks (file references
are refused by the router) and the router must store a valid profile. Also: a wrong file in a certificate
field, and a TLS key for a profile without tls-auth/tls-crypt. Leaves no profile behind.
Needs vpncli installed (tools/install.sh), NOTION_PASS, and this PC on the LAN (a bypass MAC if the portal is on).

  NOTION_PASS=... python3 firmware-mods/vpncli/tools/test_ui_certs.py
"""
import os, re, subprocess, sys
from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__))
RSH = os.path.join(HERE, "..", "..", "..", "scripts", "rsh.sh")
OUT = os.path.join(os.environ.get("OUT", "/tmp"), "vtc")
NAME = "certs-test"
ok_all = True


def rsh(cmd):
    return subprocess.run([RSH, cmd], capture_output=True, text=True, timeout=90).stdout


def check(name, ok, detail=""):
    global ok_all
    ok_all &= bool(ok)
    print(("OK   " if ok else "FAIL ") + name + (f"  ({detail})" if detail and not ok else ""), flush=True)


def dismiss(pg):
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


# ---- test files: the Surfshark fixture split the way a provider ships separate files
os.makedirs(OUT, exist_ok=True)
src = open(f"{HERE}/testdata/surfshark-co-bog.ovpn").read().replace("\r", "")
ca = re.search(r"<ca>\n(.*?)</ca>", src, re.S).group(1)
ta = re.search(r"<tls-auth>\n(.*?)</tls-auth>", src, re.S).group(1)
ovpn = re.sub(r"<ca>.*?</ca>\n?", "", src, flags=re.S)
ovpn = re.sub(r"<tls-auth>.*?</tls-auth>\n?", "", ovpn, flags=re.S)
ovpn = re.sub(r"^key-direction.*\n", "", ovpn, flags=re.M)
ovpn += "ca ca.crt\ncert client.crt\nkey client.key\ntls-auth ta.key 1\n"
open(f"{OUT}/prov.ovpn", "w").write(ovpn)
open(f"{OUT}/noauth.ovpn", "w").write(ovpn.replace("tls-auth ta.key 1\n", ""))
# easy-rsa style: a text dump before the PEM, Windows line ends
open(f"{OUT}/ca.crt", "w").write("Certificate:\r\n    Data:\r\n        Version: 3 (0x2)\r\n" + ca.replace("\n", "\r\n"))
open(f"{OUT}/ta.key", "w").write("#\n# 2048 bit OpenVPN static key\n#\n" + ta)
subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", "/CN=certs-test",
                "-keyout", f"{OUT}/client.key", "-out", f"{OUT}/client.crt"], check=True, capture_output=True)
check("fixture: .ovpn references the files", "ca ca.crt" in ovpn and "<ca>" not in ovpn)

rsh(f"sh /data/vpncli/vpncli.sh delete {NAME}")
with sync_playwright() as p:
    b = p.chromium.launch()
    pg = b.new_page(viewport={"width": 1280, "height": 1600})
    errors = []
    pg.on("pageerror", lambda e: errors.append(str(e)))
    pg.goto("http://192.168.1.1/", wait_until="networkidle")
    pg.fill("#tbarouter_username", os.environ.get("NOTION_HTTP_USER", "admin"))
    pg.fill("#tbarouter_password", os.environ.get("NOTION_HTTP_PASS", "admin")); pg.click("#btnSignIn")
    pg.wait_for_timeout(10000); dismiss(pg)
    pg.get_by_text("Router", exact=True).first.click(); pg.wait_for_timeout(2500); dismiss(pg)
    pg.get_by_text("Configuraciones avanzadas", exact=True).first.click(); pg.wait_for_timeout(1500)
    pg.get_by_text("VPN de salida", exact=True).first.click(); pg.wait_for_timeout(4000); dismiss(pg)
    check("page: separate-certificates section", shown(pg, "Certificados en archivos separados"))
    pg.screenshot(path=f"{OUT}/ui_vpncli_certs.png", full_page=True)

    # wrong kind of file: a private key in the CA field
    pg.set_input_files(".vpncCert[data-tag=ca]", f"{OUT}/client.key"); pg.wait_for_timeout(1000)
    check("wrong file: error shown", shown(pg, "no es del tipo esperado"))
    dismiss(pg)
    check("wrong file: field cleared", pg.locator(".vpncCert[data-tag=ca]").input_value() == "")

    # TLS key for a profile that names neither tls-auth nor tls-crypt
    pg.set_input_files("#vpncFile", f"{OUT}/noauth.ovpn"); pg.wait_for_timeout(800)
    pg.fill("#vpncName", NAME)
    pg.set_input_files(".vpncCert[data-tag=ta]", f"{OUT}/ta.key"); pg.wait_for_timeout(800)
    pg.click("#lt_VPNC_btnUpload"); pg.wait_for_timeout(2000)
    check("TLS key without tls-auth/tls-crypt: error shown", shown(pg, "no indica tls-auth ni tls-crypt"))
    dismiss(pg)
    check("TLS key without tls-auth/tls-crypt: nothing stored", NAME not in rsh("sh /data/vpncli/vpncli.sh list"))

    # the real case: .ovpn + the four separate files
    pg.set_input_files("#vpncFile", f"{OUT}/prov.ovpn"); pg.wait_for_timeout(800)
    pg.fill("#vpncName", NAME)
    for tag, f in [("ca", "ca.crt"), ("cert", "client.crt"), ("key", "client.key"), ("ta", "ta.key")]:
        pg.set_input_files(f".vpncCert[data-tag={tag}]", f"{OUT}/{f}"); pg.wait_for_timeout(500)
    pg.click("#lt_VPNC_btnUpload"); pg.wait_for_timeout(5000)
    check("upload: success message", shown(pg, "xito") or shown(pg, "uccess"))
    dismiss(pg)
    check("upload: profile in the table", NAME in pg.locator("#vpncProfiles").inner_text())
    check("upload: form cleared", all(pg.locator(".vpncCert").nth(i).input_value() == "" for i in range(4))
          and pg.input_value("#vpncContent") == "")
    stored = rsh(f"cat /data/vpncli/profiles/{NAME}.ovpn")
    for blk in ["ca", "cert", "key", "tls-auth"]:
        check(f"stored: <{blk}> block", f"<{blk}>" in stored and f"</{blk}>" in stored)
    check("stored: key-direction 1 from 'tls-auth ta.key 1'", re.search(r"^key-direction 1$", stored, re.M))
    check("stored: no file references", not re.search(r"^(ca|cert|key|tls-auth) \S+", stored, re.M))
    check("stored: easy-rsa text dump dropped", "Certificate:" not in stored)
    check("stored: client cert is ours", open(f"{OUT}/client.crt").read().strip().splitlines()[1] in stored)
    check("no JavaScript errors", not errors, "; ".join(errors))
    b.close()

rsh(f"sh /data/vpncli/vpncli.sh delete {NAME}")
check("cleanup: profile deleted", NAME not in rsh("sh /data/vpncli/vpncli.sh list"))
print("ALL OK" if ok_all else "SOME FAILED")
sys.exit(0 if ok_all else 1)
