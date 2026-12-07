# Outbound VPN configured by hand in the web UI (Chromium/Playwright), like a technician:
# upload the Surfshark .ovpn + CA/cert/key files, type user/password, enable, apply, wait for "Conectado".
import sys, os, time, zipfile
from playwright.sync_api import sync_playwright
user, pw, out = sys.argv[1], sys.argv[2], sys.argv[3]
os.makedirs(f"{out}/vt", exist_ok=True)
z = zipfile.ZipFile("/mnt/c/Users/diego/Downloads/h3s_router_5g_openvpn.zip")
paths = {}
for n in z.namelist():
    base = os.path.basename(n)
    if base:
        open(f"{out}/vt/{base}", "wb").write(z.read(n)); paths[base] = f"{out}/vt/{base}"
ok_all = True
def check(name, ok, detail=""):
    global ok_all; ok_all &= bool(ok); print(("OK   " if ok else "FAIL ") + name + (f"  [{detail}]" if detail else ""), flush=True)
def dismiss(pg):
    for sel in ["text=Aceptar", "text=OK", "text=x", "text=X"]:
        loc = pg.locator(sel)
        for i in range(loc.count()):
            if loc.nth(i).is_visible():
                try: loc.nth(i).click(timeout=2000); pg.wait_for_timeout(700)
                except Exception: pass
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_page(viewport={"width": 1300, "height": 1000})
    errs = []; pg.on("pageerror", lambda e: errs.append(str(e)[:150]))
    pg.goto("http://192.168.1.1/", wait_until="networkidle")
    pg.type("#tbarouter_username", "admin", delay=60); pg.type("#tbarouter_password", "admin", delay=60); pg.click("#btnSignIn")
    pg.wait_for_timeout(10000); dismiss(pg)
    for t, w in (("Router", 2500), ("Configuraciones avanzadas", 1500), ("VPN de salida", 4000)):
        pg.get_by_text(t, exact=True).first.click(); pg.wait_for_timeout(w); dismiss(pg)
    check("page 'VPN de salida' open", pg.locator("#vpncProfiles").count() == 1)
    check("starts with no profiles", "surfsharkus" not in pg.locator("#vpncProfiles").inner_text())
    pg.set_input_files("#vpncFile", paths["openvpn.ovpn"]); pg.wait_for_timeout(800)
    pg.fill("#vpncName", ""); pg.type("#vpncName", "surfsharkus", delay=50)
    for tag, f in (("ca", "ca.crt"), ("cert", "client.crt"), ("key", "client.key")):
        pg.set_input_files(f".vpncCert[data-tag={tag}]", paths[f]); pg.wait_for_timeout(500)
    pg.click("#lt_VPNC_btnUpload"); pg.wait_for_timeout(5000); dismiss(pg)
    tbl = pg.locator("#vpncProfiles").inner_text()
    check("profile uploaded with separate CA/cert/key files", "surfsharkus" in tbl, tbl.replace("\n", " ")[:120])
    pg.check("input[name=vpncActive][value=surfsharkus]"); pg.check("#vpncEnable")
    if not pg.is_checked("#vpncAllowDown"): pg.check("#vpncAllowDown")
    pg.fill("#vpncUser", ""); pg.type("#vpncUser", user, delay=50)
    pg.fill("#vpncPass", ""); pg.type("#vpncPass", pw, delay=50)
    pg.screenshot(path=f"{out}/vpn_1_form.png", full_page=True)
    pg.click("#lt_btnApply"); pg.wait_for_timeout(4000); dismiss(pg)
    st = ""
    for _ in range(20):
        st = pg.locator("#vpncState").inner_text()
        if st.startswith("Conectad"): break
        pg.wait_for_timeout(2000)
    check("status on the page: connected", st.startswith("Conectad"), st[:90])
    check("password not shown back", pg.input_value("#vpncPass") == "")
    pg.screenshot(path=f"{out}/vpn_2_connected.png", full_page=True)
    check("no JavaScript errors", not errs, "; ".join(errs))
    b.close()
print("ALL OK" if ok_all else "SOME FAILED")
