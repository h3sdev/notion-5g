#!/usr/bin/env python3
"""test_cgi.py - checks /vpncli.cgi on a unit: session/CSRF rules, field validation, profile upload filter (hook
directives refused), and that nothing secret comes back. Changes nothing on the unit unless --upload is given.

  python3 firmware-mods/vpncli/tools/test_cgi.py                          # security + validation checks only
  python3 firmware-mods/vpncli/tools/test_cgi.py --upload co-bog.ovpn co-bog  # then upload a real profile

Env: NOTION_HTTP_HOST / NOTION_HTTP_USER / NOTION_HTTP_PASS (see netparam/tools/web_login.py).
"""
import http.client, json, os, sys, urllib.parse
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '../../netparam/tools'))
from web_login import login

HOST = os.environ.get("NOTION_HTTP_HOST", "192.168.1.1")
CGI = "/vpncli.cgi"
ok_all = True


def call(method, body=None, sid=None, xrw=True, timeout=90):
    c = http.client.HTTPConnection(HOST, 80, timeout=timeout)
    h = {"Content-Type": "application/x-www-form-urlencoded"}
    if sid:
        h["Cookie"] = "CGISID=" + sid
    if xrw:
        h["X-Requested-With"] = "XMLHttpRequest"
    data = urllib.parse.urlencode(body).encode() if body is not None else None
    c.request(method, CGI, body=data, headers=h)
    r = c.getresponse()
    raw = r.read().decode(errors="replace")
    try:
        return r.status, json.loads(raw)
    except ValueError:
        return r.status, raw


def check(name, cond, extra=""):
    global ok_all
    ok_all &= bool(cond)
    print(("OK   " if cond else "FAIL ") + name + (f"  ({extra})" if extra and not cond else ""))


def err(r):
    return r.get("error", "") if isinstance(r, dict) else ""


sid = login()
st, _ = call("GET")
check("GET without session -> 401", st == 401, st)
st, _ = call("POST", {"action": "restart"}, sid, xrw=False)
check("POST without X-Requested-With -> 403", st == 403, st)
st, _ = call("PUT", {"action": "restart"}, sid)
check("PUT -> 405", st == 405, st)
st, d = call("GET", sid=sid)
check("GET with session -> ok", st == 200 and isinstance(d, dict) and d.get("result") == "ok", f"{st} {d}")
d = d if isinstance(d, dict) else {}
for k in ("enabled", "allow_down", "active", "username", "password_set", "wg_supported", "tun_supported",
          "max_profiles", "profiles", "status"):
    check(f"GET has {k}", k in d, list(d))
check("GET never returns the password", "password" not in d, list(d))
for p in d.get("profiles", []):
    check(f"profile {p.get('name')} has only name/type/server/auth", set(p) == {"name", "type", "server", "auth"}, p)
for k in ("state", "lan", "dev", "ip", "server", "dns", "since", "rx", "tx", "log"):
    check(f"status has {k}", k in d.get("status", {}), d.get("status"))
print("state:", json.dumps({k: d.get("status", {}).get(k) for k in ("state", "lan", "dev", "ip", "server", "dns")}),
      "wg_supported:", d.get("wg_supported"))

# save: every field validated before uci (the current values are not changed by a refused POST)
names = {p["name"] for p in d.get("profiles", [])}
BASE = {"enabled": "0", "allow_down": "0", "active": "", "username": "", "password": ""}
for field, bad in [("enabled", "2"), ("allow_down", "yes"), ("active", "../etc"), ("active", "zz-no-such-profile"),
                   ("username", "a b;reboot"), ("username", "user\nx"), ("password", "pa ss"),
                   ("password", "p'$(reboot)")]:
    st, r = call("POST", dict(BASE, **{field: bad}), sid)
    check(f"rejects bad {field} {bad!r}", st == 400 and err(r) == field, f"{st} {r}")
st, r = call("POST", dict(BASE, enabled="1"), sid)
check("enable without a profile -> no_profile", st == 400 and err(r) == "no_profile", f"{st} {r}")
st, r = call("POST", {"action": "nope"}, sid)
check("unknown action -> action", st == 400 and err(r) == "action", f"{st} {r}")

# upload: the CGI checks name/type, vpncli.sh the content (whitelist). Hook directives never reach the disk.
U = {"action": "upload", "name": "zz-cgitest", "type": "ovpn"}
for field, bad in [("name", "Bad/Name"), ("name", "-x"), ("name", "a" * 25), ("type", "sh")]:
    st, r = call("POST", dict(U, content="client\n", **{field: bad}), sid)
    check(f"upload rejects bad {field} {bad!r}", st == 400 and err(r) == field, f"{st} {r}")
for word, content in [("up", "client\nup /bin/sh\n"), ("script-security", "client\nscript-security 2\n"),
                      ("plugin", "client\nplugin /tmp/x.so\n"), ("route-up", "client\nroute-up /bin/sh\n"),
                      ("tls-verify", "client\ntls-verify /bin/sh\n"), ("up", "client\r\nup /bin/sh\r\n")]:
    st, r = call("POST", dict(U, content=content), sid)
    check(f"upload rejects ovpn '{word}'", st == 400 and err(r) == "directive:" + word, f"{st} {r}")
st, r = call("POST", dict(U, type="wg", content="[Interface]\nPostUp = reboot\n"), sid)
check("upload rejects wg PostUp", st == 400 and err(r) == "wg_key:PostUp", f"{st} {r}")
st, r = call("POST", dict(U, content=" \n" * 8193), sid)
check("upload rejects > 16 KB", st == 400 and err(r) == "size", f"{st} {r}")
st, r = call("POST", dict(U, content=""), sid)
check("upload rejects empty", st == 400 and err(r) == "size", f"{st} {r}")
st, d2 = call("GET", sid=sid)
check("refused uploads created no profile", "zz-cgitest" not in {p["name"] for p in d2.get("profiles", [])}
      if isinstance(d2, dict) else False, d2)

st, r = call("POST", {"action": "delete", "name": "x;reboot"}, sid)
check("delete rejects bad name", st == 400 and err(r) == "name", f"{st} {r}")
st, r = call("POST", {"action": "delete", "name": "zz-no-such-profile"}, sid)
check("delete of a missing profile -> not_found", st == 400 and err(r) == "not_found", f"{st} {r}")
st, r = call("POST", {"action": "show", "name": "../etc"}, sid)
check("show rejects bad name", st == 400 and err(r) == "name", f"{st} {r}")
st, r = call("POST", {"action": "show", "name": "zz-no-such-profile"}, sid)
check("show of a missing profile -> not_found", st == 400 and err(r) == "not_found", f"{st} {r}")

if len(sys.argv) == 4 and sys.argv[1] == "--upload":
    name = sys.argv[3]
    typ = "wg" if sys.argv[2].endswith(".conf") else "ovpn"
    st, r = call("POST", {"action": "upload", "name": name, "type": typ, "content": open(sys.argv[2]).read()}, sid)
    check(f"upload {name}", st == 200 and isinstance(r, dict) and r.get("result") == "ok", f"{st} {r}")
    if isinstance(r, dict):
        p = [p for p in r.get("profiles", []) if p["name"] == name]
        check(f"{name} listed", len(p) == 1, r.get("profiles"))
        print(json.dumps(p, indent=1))
print("ALL OK" if ok_all else "SOME CHECKS FAILED")
sys.exit(0 if ok_all else 1)
