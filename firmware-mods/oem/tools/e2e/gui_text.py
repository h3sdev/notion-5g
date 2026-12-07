# Prints visible text of the dashboard and of each given top menu (argv) after login.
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
    print("=== HOME\n", pg.inner_text("body")[:2500])
    for path in sys.argv[1:]:
        for t in path.split(">"):
            pg.get_by_text(t, exact=True).first.click(); pg.wait_for_timeout(3000); dismiss(pg)
        print("===", path, "\n", pg.inner_text("body")[:2500])
    b.close()
