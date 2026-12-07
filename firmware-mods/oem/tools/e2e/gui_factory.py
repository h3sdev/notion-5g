# Web UI (Chromium): Router > Configuración del sistema > Gestión del enrutador > factory reset button, confirm.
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
    for t, w in (("Router", 2500), ("Configuración del sistema", 1500), ("Gestión del enrutador", 3500)):
        pg.get_by_text(t, exact=True).first.click(); pg.wait_for_timeout(w); dismiss(pg)
    btn = pg.locator("#lt_rm_btnResetFactory")
    print("factory reset button:", btn.get_attribute("value"))
    btn.click(); pg.wait_for_timeout(2000)
    yes = pg.locator("#mbd #lt_btnOK, #mbd #lt_btnConfirmYes, #lt_btnOK").first
    if yes.count() and yes.is_visible():
        yes.click(); print("confirmed Yes")
    pg.wait_for_timeout(3000)
    b.close()
