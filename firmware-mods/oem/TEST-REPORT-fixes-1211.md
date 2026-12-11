# Arreglos de errores latentes (revisión de Fable) — pruebas en el equipo, 2026-12-10

Firmware del fabricante sobre el paquete 1826. Cada script/JS corregido se montó con `mount --bind` encima del
original; cada caso se reprodujo con la versión original (`/tmp/orig`) y con la corregida (`/tmp/fix`).

| # | Error | Reproducción | Original | Corregido |
|---|---|---|---|---|
| 1 | `firewall.netparam.sh` sin `iptables -w` | otro proceso usando iptables sin parar; 15 `apply` | reglas incompletas 15/15 (y "éxito") | 0/15 |
| 2 | `ocgw.sh check` bloquea tras desactivar | portal sin configurar habilitado, `check` en curso, desactivar a 1 s | LAN bloqueada con el portal apagado | sin bloqueo |
| 3 | `tunvpn.sh` sin candado | 3 `restart` + 3 `check` a la vez | 4 openvpn, estado "no", 3 huérfanos tras stop | 1 openvpn, 0 tras stop |
| 4 | pidfile viejo (tunvpn y vpncli) | openvpn muerto, pidfile → otro proceso, `check` | tunvpn y vpncli no relanzan; restart mata el otro proceso | relanzan, no tocan el otro proceso |
| 6 | fast path al apagar el portal | portal on → off por la web | bypass queda en 1 | vuelve a 0; queda en 1 si el parámetro de red "todas las conexiones" lo necesita |
| 7 | acciones pisan lo escrito (tunvpn/omnicap) | escribir servidor, pulsar Reconectar | se pierde lo escrito | se conserva |
| 8 | Aplicar gris si falla la 1.ª carga (netparam) | abortar el primer GET con Playwright | gris | habilitado |
| 9 + conocido | `vpncli.js` `[0]` sin comprobar | — (por código) | excepción en consola | protegido |

No aplicó: #5 "TUN no soportado" (este firmware carga `tun` al arrancar).

Regresión con todo montado: `test_parser.sh` 334/334, `test_ui_vpncli.py` 33 OK + el fallo conocido del Wi-Fi del i7
(sin errores JS), `test_cgi` netparam/vpncli/omnicap ALL OK, `test_ui` netparam ALL OK, `verify-device.sh` ALL OK,
`test_register_ui.py` (portal funcionando; la descarga del certificado falló por un timeout de red transitorio),
Surfshark OpenVPN desde el celular OK (IP del servidor VPN).

Hallazgo aparte: `test_provision_ui.py` falla en el portal porque `provision-prod-vpn.json` usa `agent_url`
`http://…:8080` y el CGI exige https desde el commit c25d52f: actualizar el dato de prueba, no el firmware.
