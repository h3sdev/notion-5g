# Web UI (Chromium): set "allow traffic without VPN" to argv[1] (0/1), Apply, print the status line.
import sys
from playwright.sync_api import sync_playwright
want = sys.argv[1] == "1"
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
    print("allow_down label:", pg.locator("#lt_VPNC_allowDown").inner_text()[:80])
    (pg.check if want else pg.uncheck)("#vpncAllowDown")
    pg.click("#lt_btnApply"); pg.wait_for_timeout(5000); dismiss(pg)
    print("checked now:", pg.is_checked("#vpncAllowDown"), "| state:", pg.locator("#vpncState").inner_text()[:90])
    b.close()
