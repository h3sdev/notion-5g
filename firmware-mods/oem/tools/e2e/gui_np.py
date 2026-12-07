# Web UI (Chromium): Router > Configuración del sistema > Diagnóstico > "Parámetro de red":
# set "Aplicar a todas las conexiones" to argv[1] (0/1) by clicking the checkbox, Apply, print what the page shows.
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
    for t, w in (("Router", 2500), ("Configuración del sistema", 1500), ("Diagnóstico", 3500)):
        pg.get_by_text(t, exact=True).first.click(); pg.wait_for_timeout(w); dismiss(pg)
    if pg.is_checked("#NetParamFastpath") != want:
        pg.click("#NetParamFastpath"); pg.click("#lt_btnApply"); pg.wait_for_timeout(3000)
        print("dialog:", pg.evaluate("() => document.body.innerText").count("¡Datos modificados con éxito!") > 0); dismiss(pg)
    print("checkbox now:", pg.is_checked("#NetParamFastpath"), "| label:", pg.locator("#lt_NetParam_fastpath").inner_text()[:60])
    b.close()
