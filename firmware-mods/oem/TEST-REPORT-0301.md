# Prueba punta a punta: firmware del fabricante sobre el paquete OEM 2026-12-07-0301

**Fecha:** 2026-12-07 · **Equipo:** Notion 5G (ASR1901) del laboratorio, conectado al i7 · **Cliente:** Samsung S20+ en el Wi-Fi del router (192.168.1.208), manejado por ADB
**WAN:** cable Ethernet al router del ISP (`eth0.1`, 192.168.2.85, Telmex) + SIM Claro (`ccinet0`)

**Método.** Todo lo que configura un técnico se hizo **por la interfaz web**, con Chromium (Playwright), escribiendo en los
formularios y pulsando los botones como lo haría una persona. El teléfono se manejó por ADB (Chrome por DevTools, ping).
Por SSH **solo se verificó**: integridad de archivos, permisos, reglas de iptables, contadores, rutas y logs.

## Resultados

| # | Prueba | Cómo | Resultado |
|---|---|---|---|
| 1 | Integridad: netparam y `vpncli.sh` del equipo = los del zip 0301 | md5 por SSH | ✅ iguales |
| 2 | `verify-device.sh` (archivos, permisos, 16 cadenas) | SSH | ✅ ALL OK |
| 3 | CGI de netparam (`tools/test_cgi.py`) | HTTP | ✅ 29 OK |
| 4 | Interfaz web de netparam (`tools/test_ui.py`) | Chromium | ✅ 51 OK |
| 5 | Opción "Aplicar a todas las conexiones" activada por GUI, teléfono navegando por la SIM | GUI + ADB | ✅ 99,5 % del tráfico pasa por la regla de TTL (1,3 % con la opción apagada); CPU 1-2 %; 32 MB libres |
| 6 | Recarga del firewall (`fw3 reload`, como en cada cambio 4G/5G) | SSH (verificación) | ✅ el bypass sigue en 1 |
| 7 | Reinicio desde la GUI con la opción activada | GUI | ❌ **defecto**: el demonio del fabricante `/usr/bin/router` pone `bypass_fastpath` en 0 al arrancar y anula la opción (ver "Pendiente") |
| 8 | Portal cautivo: registro de nuevo y teléfono recibe "Bienvenido de nuevo" | GUI + ADB | ✅ |
| 9 | Opción apagada con el portal activo | GUI | ✅ el bypass sigue en 1 (lo mantiene el portal) |
| 10 | Convivencia opción / portal / VPN de salida en los órdenes A, B y caso C (12 pasos) | GUI | ✅ los 12 pasos dan el valor esperado |
| 11 | VPN de salida (Surfshark) + kill switch | GUI + ADB | ✅ teléfono sin internet mientras cae el túnel (sin fuga); reconecta en 31 s y la LAN se reabre a los 81 s; 41 flujos por la VPN, 0 por fuera |
| 12 | Banda ancha dual: modo "Ethernet (preferido) + Red móvil" | GUI, sin reiniciar | ✅ se aplica sin reinicio; ruta por cable (métrica 10) y SIM de respaldo (métrica 20); teléfono sale con 186.81.58.238 (Telmex) |
| 13 | Respaldo: desconectar el cable WAN | físico + ADB | ✅ cambio a la SIM en **~3 s** (enlace caído 09:27:29 → mwan3 offline 09:27:30 → ruta por `ccinet0` 09:27:32); el teléfono sigue navegando con 191.156.56.88 (Claro), ping ~100 ms sin pérdida |
| 14 | Respaldo: volver a conectar el cable | físico + ADB | ✅ regreso al cable en **~1-2 s** (enlace 09:26:27 → IP por DHCP y `wan` arriba 09:26:28); conexiones nuevas salen otra vez por Telmex; las que ya estaban abiertas siguen por la SIM hasta cerrarse (comportamiento normal de mwan3, no corta nada) |
| 15 | TTL tras cada cambio de WAN | log | ✅ netparam vuelve a aplicar `value=64 on ccinet+` en cada evento de red |
| 16 | Banda ancha dual: modo "Red móvil (preferido) + Ethernet" | GUI, sin reiniciar | ✅ ruta por la SIM (métrica 10) y cable de respaldo (20); teléfono sale con 191.156.61.142 (Claro) |
| 17 | Respaldo: perder la SIM (Internet > Red móvil > Conexión a Internet = "Desactivado") | GUI + ADB | ✅ la ruta pasa al cable en el acto (09:34:09); el teléfono sale con 186.81.58.238 (Telmex), ping sin pérdida; una sola petición que estaba en curso falló |
| 18 | Respaldo: volver la SIM ("Celular") | GUI + ADB | ✅ ~3 s después de aplicar la ruta vuelve a la SIM (nueva IP del operador); el teléfono sale con 191.156.57.84 (Claro); mwan3 se reinicia y por ~3 s muestra ambas salidas `unknown` |
| 19 | TTL con el respaldo | SSH (verificación) | ✅ las 3 reglas son `-o/-i ccinet+`: el tráfico por cable no se toca; netparam las reaplica en cada cambio |
| 20 | Portal cautivo con el respaldo | GUI + ADB | ✅ el teléfono pasa el portal ("Bienvenido de nuevo, Prueba" → Continuar) y sigue autorizado al pasar SIM → cable (186.81.58.238) → SIM (191.156.55.129) |
| 21 | VPN de salida + kill switch con modo dual activo (firmware 0301) | GUI + ADB | ❌ **defecto**: el teléfono queda sin internet. Las reglas de mwan3 (prioridad 1001-3002) van antes que la de vpncli (7510) y mandan el tráfico de la LAN a la SIM; el kill switch lo rechaza (1514 paquetes), así que **no hay fuga**, pero la VPN no sirve con "Banda ancha dual". Con modo NINGUNO funciona (prueba 11) |
| 22 | VPN de salida con la corrección (regla en prioridad 1000) | GUI + ADB | ✅ el teléfono sale por Surfshark (79.127.132.96, EE. UU.); al pasar SIM → cable → SIM la sesión OpenVPN (UDP) cambia de camino sola, sin reconectar; 0 flujos fuera del túnel; 73 paquetes rechazados por el kill switch durante la transición |
| 23 | VPN de gestión (tunvpn) aprovisionada solo por GUI | GUI + SSH | ✅ `test_provision_ui` (parte VPN): 5/5 OK; `tun0` 10.77.88.2; SSH desde el servidor por 10.77.88.2 |
| 24 | tunvpn con el respaldo | GUI + SSH | ✅ SIM → cable: SSH vuelve en ~65 s (la reconecta `tunvpn.sh check` del minuto); cable → SIM: sin corte |
| 25 | Reinicios inesperados | `/data/eeh_journal.txt` | ✅ 3 arranques desde el flasheo (03:53, 04:13, 04:37), todos de la actualización y la prueba de reinicio; luego 5 h 19 min continuos con todos los cambios de WAN/SIM |
| 26 | Reinicio por GUI con el portal activo | GUI | ✅ omnicap-gw arranca solo por `ocgw.sh check` y deja el bypass en 1 (el portal no sufre el defecto #7); el teléfono debe volver a pasar el portal |
| 27 | Corrección del defecto #7: `firewall.netparam.sh check` cada minuto (cron) | GUI (reinicio) | ✅ con el portal activo: netparam aplica a las 10:55:57, el demonio lo pone en 0 y `check` lo devuelve a 1 a las 10:57:00 (log "fast path bypass reset by another process, set again") |
| 28 | Corrección #27 aislada (portal y VPN apagados) | GUI (reinicio) | ✅ el demonio deja el bypass en 0 y `check` lo devuelve a 1 a las 11:16:00, ~2,5 min tras el arranque |
| 29 | Restablecer de fábrica por GUI (Gestión del enrutador > Restaurar) | GUI + SSH (verificación) | ✅ netparam activo, 64, `fastpath_off=0`, bypass 0, sin marca, 6 reglas; archivos = 0301 (md5); cron del fabricante; portal, VPN de salida y tunvpn apagados; `verify-device` ALL OK; Banda ancha dual = NINGUNO |
| 30 | VPN de salida con prioridad **900** (tras la revisión de Fable), perfil cargado de nuevo por GUI tras el reset | GUI + ADB | ✅ teléfono por Surfshark (79.127.132.54) con SIM preferida, luego por cable, luego con modo NINGUNO; la regla 900 sobrevive al reinicio y al stop de mwan3 (la 1000 no lo haría); 0 rechazos; al apagar la VPN no queda ninguna regla ni cadena |

Tiempos medidos con un registro cada 2 s en el router más `logread` (margen ±2 s).

**Nota sobre el modo WAN.** "Banda ancha dual" está en el menú **Internet** y exige modo router. La conmutación la hace mwan3
por la caída del enlace del puerto, no por pings, por eso es tan rápida al desconectar el cable. Si el ISP falla con el cable
conectado, mwan3 depende de su tracking (no probado).

## Novedades

1. **VPN de salida y "Banda ancha dual" (nuevo, #21):** con mwan3 activo la VPN no pasa tráfico (no hay fuga gracias al kill switch). Corregido en `vpncli.sh`: la regla va antes de las de mwan3. Probado en el equipo con prioridad 1000 (#22); la revisión de Fable mostró que `/etc/init.d/mwan3` borra al detenerse toda regla 1000-3999 (verificado en el equipo), así que el paquete usa **900**.
2. **Arranque (#7):** corregido con el modo `check` de netparam y una línea de cron (#27).
3. El portal y la VPN de salida no necesitan esa corrección: omnicap-gw escribe el bypass al arrancar y `vpncli.sh check` lo reescribe cada minuto.
4. Tras un reinicio, el teléfono no volvió solo al Wi-Fi del router: Android había marcado la red como deshabilitada mientras estuvo sin internet (portal/kill switch). Se reconectó tocándola en Ajustes > Wi-Fi. Es comportamiento de Android, no del router.
5. `/usr/sbin` es de solo lectura en el equipo: la corrección de vpncli se probó con un `mount --bind` temporal; llega al equipo con el paquete nuevo.

## Pendiente

1. Paquete nuevo con las dos correcciones (sobre 0301) y mensaje al fabricante (preguntar qué ajuste lee `/usr/bin/router` para su "fastpath").
2. Router: tras el reset y las pruebas quedó en estado de fábrica (portal, VPN de salida y tunvpn apagados, modo WAN NINGUNO, datos móviles "Celular"). El perfil Surfshark de prueba sigue cargado (apagado).
