# Web UI: Internet > Red móvil > Conexión a Internet: "Modo de conexión a Internet" = argv[1] ("Desactivado"|"Celular"), Apply.
# Without argv: only lists the page's selects and buttons.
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
    pg.get_by_text("Internet", exact=True).first.click(); pg.wait_for_timeout(3000); dismiss(pg)
    sels = pg.locator("select")
    for i in range(sels.count()):
        s = sels.nth(i)
        if s.is_visible(): print("select", s.get_attribute("id"), "=", s.locator("option:checked").inner_text())
    btns = pg.locator("input[type=button], button")
    for i in range(btns.count()):
        x = btns.nth(i)
        if x.is_visible(): print("button", x.get_attribute("id"), x.get_attribute("value") or x.inner_text())
    if len(sys.argv) > 1:
        sel = None
        for i in range(sels.count()):
            s = sels.nth(i)
            if s.is_visible() and s.locator("option", has_text="Desactivado").count() and s.locator("option", has_text="Celular").count():
                sel = s; break
        sel.select_option(label=sys.argv[1]); pg.wait_for_timeout(1000)
        pg.locator("#lt_btnApply:visible, input[value='Aplicar']:visible").first.click(); pg.wait_for_timeout(8000)
        print("message:", [t for t in pg.inner_text("body").split("\n") if "xito" in t or "rror" in t][:3])
        dismiss(pg); print("after:", sel.locator("option:checked").inner_text())
    b.close()
