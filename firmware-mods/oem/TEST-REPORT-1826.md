# Prueba: firmware del fabricante sobre el paquete OEM 2026-12-09-1826 (2026-12-10)

Firmware: kernel `5.4.288+ #27 SMP PREEMPT Thu Dec 10 01:25:18 UTC 2026`, OpenWrt 24.10-SNAPSHOT r0-543d798e94.
Método: interfaz web (Playwright) + celular Samsung por ADB/CDP; SSH solo para verificar.

| # | Prueba | Resultado |
|---|---|---|
| 1 | `vpncli.sh` del paquete | OK, md5 bd062fcf… (el probado) |
| 2 | Módulo WireGuard del kernel | OK: `wireguard` + `chacha_neon`, `poly1305_arm`, `curve25519_neon`, `libchacha20poly1305`, `libcurve25519_generic` cargados al arrancar (`/etc/modules.d/wireguard`), ~164 KB en total; `ip link add wgcli type wireguard` funciona |
| 3 | vpncli usa el kernel | OK: `wgcli` de tipo `wireguard` (no tun), sin wireguard-go del cliente |
| 4 | VPN aplica al conectar (apply_when_up) | OK: handshake en t=973 s, regla `lookup 751` en t=974 s (1 s) |
| 5 | `verify-firmware.sh` | Solo las diferencias conocidas: binarios re-strippeados por el fabricante (misma revisión de Go/versión, tamaño menor), web/Messages fusionados, F6 falso; `omnicap-gw` = build de 0035 (aceptado) |
| 6 | `verify-device.sh` (parámetro de red) | ALL OK |
| 7 | `test_ui_vpncli.py` ×2 | OK salvo fallos intermitentes del entorno: "tráfico de este PC al túnel" (métrica Wi-Fi del i7) en una corrida, error JS `scrollHeight` en la otra (ver abajo) |
| 8 | test_cgi netparam / vpncli / omnicap, test_ui netparam | ALL OK |
| 9 | Registro del portal (`test_register_ui.py`) | ALL OK |
| 10 | Celular: portal sin registro → redirección → registro → internet | OK (IP pública de la SIM) |
| 11 | VPN de gestión por la web (`test_provision_ui.py`) | OK conectada; ping y SSH (dropbear) en 10.77.88.2 desde h3s-dev. Los 2 FAIL del portal son porque ya estaba provisionado |
| 12 | Reinicio por la web, a los 3-4 min | OK: fast path, portal, tunvpn, 3 reglas del parámetro de red, módulo WireGuard; `eeh_journal` sin reinicios inesperados; celular vuelve con "Continuar navegando" |
| 13 | VPN de salida real (Surfshark, OpenVPN UDP) por la web, celular | OK: IP pública del celular = servidor VPN (212.32.50.48); regla de la LAN 3 s después de "Initialization Sequence Completed" |
| 14 | Kill switch (permitir sin VPN desmarcado), túnel cortado con iptables | OK: el celular sin internet ~2 min, nunca por la SIM; OpenVPN reconectó solo a otro servidor (89.187.171.169) |
| 15 | Velocidad WireGuard con el módulo del kernel (router ↔ peer userspace netstack en el WSL del i7 por la LAN, `nc` 15 s) | **Subida 332 Mbps, bajada 273 Mbps**, CPU 40-58 % libre, ~1 MB de RAM durante la prueba. Antes con wireguard-go (GOMEMLIMIT 12 MiB): ~72 Mbps y 4-6 MB |
| 16 | Banda ancha dual "Ethernet (preferido) + Red móvil" con VPN Surfshark y portal: cable WAN quitado por una persona | OK: puerto 0 sin enlace 19:07:24 → ruta por la SIM 19:07:25 (1 s); celular siempre por la VPN (63 lecturas, ninguna por SIM/cable) |
| 17 | Cable reconectado | OK: enlace 19:30:40 → `wan` online y ruta por el cable 19:30:42-43 (2-3 s); VPN conectada y celular por la VPN |
| 18 | Repetición limpia del corte (la 1.ª tuvo el cable mal reconectado y el i7 sin red un rato) | OK: sin enlace 19:34:04 → SIM 19:34:06; enlace 19:36:43 → DHCP 192.168.2.85 en el mismo segundo → `wan` online 19:36:46; celular por la VPN en las 35 lecturas, ninguna fuera |
| 19 | Restablecimiento de fábrica por la web | OK: arranca en ~1 min; a los 4 min VPN de salida apagada sin perfiles, VPN de gestión y portal apagados, modo WAN NINGUNO (SIM métrica 10), `vpncli.sh` y módulo WireGuard presentes; `verify-firmware.sh` sección de estado de fábrica sin fallos (solo las diferencias conocidas de archivos y F6), `verify-device.sh` ALL OK; celular navega por la SIM |

Hallazgo nuestro (no del fabricante, `vpncli.js` idéntico al paquete): si la respuesta del estado llega después de salir
de la página, `$('#vpncLog')[0]` es `undefined` y salta `Cannot read properties of undefined (reading 'scrollHeight')`.
Inofensivo para el usuario. Arreglo para un próximo incremento: `if(!lg){ return; }` antes de leer `scrollHeight`.

Todo lo previsto quedó probado.
