# Web UI (Chromium): "VPN de salida" enable (argv[1]=on, profile surfsharkus, stored credentials kept) or disable (off).
import sys
from playwright.sync_api import sync_playwright
on = sys.argv[1] == "on"
def dismiss(pg):
    for sel in ["text=Aceptar", "text=OK", "text=x", "text=X"]:
        loc = pg.locator(sel)
        for i in range(loc.count()):
            if loc.nth(i).is_visible():
                try: loc.nth(i).click(timeout=2000); pg.wait_for_timeout(700)
                except Exception: pass
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_page(viewport={"width": 1300, "height": 1000})
    pg.goto("http://192.168.1.1/", wait_until="networkidle")
    pg.fill("#tbarouter_username", "admin"); pg.fill("#tbarouter_password", "admin"); pg.click("#btnSignIn")
    pg.wait_for_timeout(10000); dismiss(pg)
    for t, w in (("Router", 2500), ("Configuraciones avanzadas", 1500), ("VPN de salida", 4000)):
        pg.get_by_text(t, exact=True).first.click(); pg.wait_for_timeout(w); dismiss(pg)
    if on:
        pg.check("input[name=vpncActive][value=surfsharkus]"); pg.check("#vpncEnable")
    else:
        pg.uncheck("#vpncEnable")
    pg.click("#lt_btnApply"); pg.wait_for_timeout(4000); dismiss(pg)
    st = ""
    for _ in range(20):
        st = pg.locator("#vpncState").inner_text()
        if (on and st.startswith("Conectad")) or (not on and st.startswith("Desactivad")): break
        pg.wait_for_timeout(2000)
    print("VPN", sys.argv[1], "->", st[:70])
    b.close()
