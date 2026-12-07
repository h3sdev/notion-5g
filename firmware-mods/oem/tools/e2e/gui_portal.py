# Web UI (Chromium): captive portal ("Portal cautivo") on|off via #ocgwEnable + Apply.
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
def open_item(pg, item):
    for t, w in (("Router", 2500), ("Configuraciones avanzadas", 1500), (item, 4000)):
        pg.get_by_text(t, exact=True).first.click(); pg.wait_for_timeout(w); dismiss(pg)
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_page(viewport={"width": 1300, "height": 1000})
    pg.goto("http://192.168.1.1/", wait_until="networkidle")
    pg.fill("#tbarouter_username", "admin"); pg.fill("#tbarouter_password", "admin"); pg.click("#btnSignIn")
    pg.wait_for_timeout(10000); dismiss(pg)
    open_item(pg, "Portal cautivo")
    (pg.check if on else pg.uncheck)("#ocgwEnable")
    pg.click("#lt_btnApply"); pg.wait_for_timeout(8000); dismiss(pg)
    print("Portal cautivo enabled:", pg.is_checked("#ocgwEnable"))
    b.close()
