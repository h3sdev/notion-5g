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

Tiempos medidos con un registro cada 2 s en el router más `logread` (margen ±2 s).

**Nota sobre el modo WAN.** "Banda ancha dual" está en el menú **Internet** y exige modo router. La conmutación la hace mwan3
por la caída del enlace del puerto, no por pings, por eso es tan rápida al desconectar el cable. Si el ISP falla con el cable
conectado, mwan3 depende de su tracking (no probado).

## Pendiente

1. **Nuestras funciones con el respaldo:** portal, VPN de salida y kill switch sobre la WAN que esté activa; la VPN debe reconectar al cambiar de WAN; TTL solo en `ccinet`.
2. **VPN de gestión (tunvpn)** aprovisionada por GUI; comprobar `tun0` y SSH por 10.77.88.2.
3. **Reinicios inesperados**: contar en `/data/eeh_journal.txt`.
4. **Restablecer de fábrica** por GUI; comprobar valores por defecto (`fastpath_off=0`, bypass 0, 6 reglas).
5. **Corregir el defecto de arranque (#7):** modo `check` en `firewall.netparam.sh` que vuelve a poner el bypass en 1 si la
   marca `/var/run/netparam.fastpath` existe y el valor fue reseteado, llamado cada minuto desde cron
   (`* * * * * /system/etc/firewall.netparam.sh check`). Revisar si el portal y la VPN de salida sufren lo mismo tras reiniciar.
   Actualizar docs y pruebas, revisión de Fable, nuevo zip, y preguntar al fabricante qué ajuste lee `/usr/bin/router` para su "fastpath".
6. Dejar el router usable: portal apagado, VPN apagada, modo WAN a gusto de Diego.
