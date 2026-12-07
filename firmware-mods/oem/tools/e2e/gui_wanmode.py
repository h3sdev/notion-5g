# Web UI (Chromium): Router > Banda ancha dual > "Modo de conexión WAN" = argv[1] (option label), Apply.
import sys
from playwright.sync_api import sync_playwright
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
    for top in ("Router", "Internet", "Configuración de Internet", "Red", "Configuración"):
        loc = pg.get_by_text(top, exact=True)
        if loc.count() == 0: continue
        loc.first.click(); pg.wait_for_timeout(2500); dismiss(pg)
        d = pg.get_by_text("Banda ancha dual", exact=True)
        if d.count() and d.first.is_visible():
            print("menu:", top, "> Banda ancha dual"); d.first.click(); pg.wait_for_timeout(4000); break
    print("before:", pg.locator("#SelWANConnMode option:checked").inner_text())
    if len(sys.argv) < 2: b.close(); sys.exit(0)
    pg.select_option("#SelWANConnMode", label=sys.argv[1]); pg.click("#lt_btnApply"); pg.wait_for_timeout(8000)
    print("message:", pg.locator("#mbd").inner_text()[:80].replace("\n", " ") if pg.locator("#mbd").count() else "-")
    dismiss(pg)
    print("after:", pg.locator("#SelWANConnMode option:checked").inner_text())
    pg.screenshot(path="/mnt/c/Users/diego/Downloads/e2e-1207/dual_broadband_set.png", full_page=True)
    b.close()
