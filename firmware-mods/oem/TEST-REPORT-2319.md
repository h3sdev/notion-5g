# Prueba punta a punta: firmware del fabricante sobre el paquete OEM 2026-12-07-2319 (1135 + texto)

**Fecha:** 2026-12-08 04:08–04:50 · **Equipo:** Notion 5G (ASR1901) del laboratorio, kernel compilado 2026-12-08 · **Cliente:** Samsung S20+ en el Wi-Fi del router (192.168.1.208), manejado por ADB (Chrome por DevTools)
**WAN:** cable al router del ISP (`eth0.1`, 192.168.2.85) + SIM Claro (`ccinet0`)

**Método.** Se partió de un **restablecimiento de fábrica hecho por la interfaz web**. Todo lo que configura un técnico se hizo por
la interfaz web (Chromium/Playwright, `tools/e2e/`); el teléfono, por ADB. SSH solo para verificar. Guía: `TESTING-NEW-FIRMWARE.md`.

## Qué se esperaba del router

| Función | Debe |
|---|---|
| Parámetro de red | Poner TTL 64 a lo que sale por la SIM; con "Aplicar a todas las conexiones" también al tráfico acelerado, **incluso tras reiniciar** (corrección 2) |
| Portal cautivo | Bloquear al cliente sin registro, redirigirlo al formulario y darle internet tras registrarse |
| VPN de salida | Sacar la LAN por la VPN; si cae y "permitir sin VPN" está apagado, cortar sin fugas; **funcionar con Banda ancha dual** (corrección 1) |
| VPN de gestión | Aprovisionarse por la web y dar SSH remoto |
| Banda ancha dual | Pasar a la otra salida si una cae |
| General | Volver solo tras reiniciar; sin reinicios inesperados; fábrica = todo apagado |

## Resultados

| # | Prueba | Cómo | Resultado |
|---|---|---|---|
| 1 | Restablecer de fábrica | GUI | ✅ arriba en ~70 s |
| 2 | Archivos de las dos correcciones (`vpncli.sh`, `firewall.netparam.sh`, línea de cron) | md5 por SSH | ✅ iguales al paquete |
| 3 | Resto de archivos | md5 + comparación | ✅ diferencias del fabricante sin efecto: binarios sin nombres de sección (`openvpn`, `wg`, `wireguard-go`), `omnicap-gw` del 0035 (mismo código), línea propia en `index.html`, nuestra línea de `Messages_es` al final, sin `tunlite.ko` (el kernel trae `tun.ko`) |
| 4 | Estado de fábrica (`verify-firmware.sh`) | SSH | ✅ F1–F8, menú, cron, openvpn; los 2 FAIL son los del punto 3 y el bypass en 0 (correcto de fábrica; la comprobación F6 quedó desactualizada) |
| 5 | `verify-device.sh` | SSH | ✅ ALL OK |
| 6 | CGI y página del Parámetro de red (`test_cgi.py`, `test_ui.py`) | HTTP / Chromium | ✅ ALL OK |
| 7 | TTL con la opción apagada, teléfono descargando por la SIM | GUI + ADB | ✅ esperado: solo 0,4 % por la regla (18/4725), el resto va por fast path |
| 8 | Opción encendida por la GUI | GUI + ADB | ✅ **100 %** (2544/2544), bypass 1, marca creada |
| 9 | **Corrección 2:** reinicio por GUI con la opción encendida | GUI | ✅ 45 s bypass 1 → 61 s el demonio lo pone en 0 → **89 s vuelve a 1** (cron `check`) y sigue en 1 |
| 10 | Portal: registro desde los dos paneles | Chromium | ✅ 11/11 |
| 11 | Portal con el teléfono | ADB | ✅ sin internet → redirigido a cautivo.h3s-iot.com → formulario → internet (Claro) |
| 12 | VPN de salida cargada por GUI (perfil + CA/cert/clave + usuario) | GUI | ✅ "Conectada", clave no se muestra |
| 13 | Teléfono por la VPN | ADB | ✅ IP de Surfshark (EE. UU.); regla `900: iif br-lan lookup 751` |
| 14 | **Corrección 1:** Banda ancha dual "Red móvil (preferido) + Ethernet" con la VPN | GUI + ADB | ✅ el teléfono sigue por Surfshark (en 0301 se quedaba sin internet) |
| 15 | Cortar la SIM por GUI con la VPN y el modo dual | GUI + ADB | ✅ sin fuga (0 rechazos, 0 flujos fuera); ⚠️ el teléfono queda **~30–40 s sin respuesta** y vuelve por la misma IP de VPN, ahora por cable |
| 16 | Devolver la SIM | GUI + ADB | ✅ ruta por la SIM, teléfono por la VPN |
| 17 | Kill switch ("permitir sin VPN" apagado por GUI, túnel caído) | GUI + ADB | ✅ teléfono sin internet, 0 flujos fuera del túnel; reconecta ~10 s tras desbloquear y la LAN se reabre al siguiente minuto |
| 18 | VPN de gestión aprovisionada solo por GUI | GUI + SSH | ✅ 5/5; SSH desde el servidor por 10.77.88.2 |
| 19 | Reinicio por GUI con todo encendido (opción, portal, VPN, gestión, modo dual) | GUI + ADB | ✅ bypass de vuelta a los 109 s; portal y tunvpn a los 109–114 s; VPN de salida conectada a los 114 s y LAN por la VPN a los 172 s; teléfono: "Bienvenido de nuevo" → Continuar → Surfshark |
| 20 | Modo "Ethernet (preferido) + Red móvil" con la VPN | GUI + ADB | ✅ rutas cable 10 / SIM 20, reglas mwan3 1001–3002 después de la 900, teléfono por la VPN |
| 21 | Reinicios inesperados | `/data/eeh_journal.txt` | ✅ solo los 3 arranques de la prueba (04:09, 04:20, 04:40) |
| 22 | Apagar todo por GUI | GUI + SSH | ✅ bypass 0, sin reglas 900/mwan3, teléfono con internet directo |

## Novedades

1. **Las dos correcciones funcionan en el firmware del fabricante** (puntos 9 y 14).
2. Cortar la SIM con VPN + modo dual deja al cliente ~30–40 s sin servicio hasta que el túnel pasa al cable (punto 15). No hay fuga. En 0301 se vio sin corte al pasar por las mismas salidas; mirar si se repite.
3. Tras un reinicio, con "permitir sin VPN" marcado, la LAN sale **sin VPN** entre que el túnel conecta (~114 s) y el siguiente `check` del minuto (~172 s). Es lo que pide esa opción, pero conviene saberlo; no se probó el reinicio con la opción desmarcada.
4. `verify-firmware.sh` da falsos FAIL con este firmware (binarios reprocesados por el fabricante y F6 en estado de fábrica). Hay que ajustarlo.

## No probado esta vez

- Desconectar físicamente el cable WAN (requiere persona; en 0301: ~3 s y ~1–2 s).

## Estado final

Portal, VPN de salida y "Aplicar a todas las conexiones" apagados; modo WAN NINGUNO. VPN de gestión **encendida** (aprovisionada en el punto 18).
Perfil `surfsharkus` cargado y apagado; portal registrado pero apagado.
