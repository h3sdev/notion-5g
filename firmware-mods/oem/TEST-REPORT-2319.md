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
| 15 | Cortar la SIM por GUI con la VPN y el modo dual | GUI + ADB | ✅ sin fuga (0 rechazos, 0 flujos fuera); ⚠️ el teléfono queda **~40 s sin respuesta**, igual que sin VPN (novedad 1: mwan3) |
| 16 | Devolver la SIM | GUI + ADB | ✅ ruta por la SIM, teléfono por la VPN |
| 17 | Kill switch ("permitir sin VPN" apagado por GUI, túnel caído) | GUI + ADB | ✅ teléfono sin internet, 0 flujos fuera del túnel; reconecta ~10 s tras desbloquear y la LAN se reabre al siguiente minuto |
| 18 | VPN de gestión aprovisionada solo por GUI | GUI + SSH | ✅ 5/5; SSH desde el servidor por 10.77.88.2 |
| 19 | Reinicio por GUI con todo encendido (opción, portal, VPN, gestión, modo dual) | GUI + ADB | ✅ bypass de vuelta a los 109 s; portal y tunvpn a los 109–114 s; VPN de salida conectada a los 114 s y LAN por la VPN a los 172 s; teléfono: "Bienvenido de nuevo" → Continuar → Surfshark |
| 20 | Modo "Ethernet (preferido) + Red móvil" con la VPN | GUI + ADB | ✅ rutas cable 10 / SIM 20, reglas mwan3 1001–3002 después de la 900, teléfono por la VPN |
| 21 | Reinicios inesperados | `/data/eeh_journal.txt` | ✅ solo los 3 arranques de la prueba (04:09, 04:20, 04:40) |
| 22 | Apagar todo por GUI | GUI + SSH | ✅ bypass 0, sin reglas 900/mwan3, teléfono con internet directo |

## Novedades (revisadas con Fable y repetidas con registro cada 1 s)

1. **Corte de ~40 s al perder la SIM con Banda ancha dual: es de mwan3 del fabricante, no de la VPN.**
   - **Con VPN:** la SIM cae a las 09:57:52 y la ruta por defecto pasa al cable en 1 s. OpenVPN recibe "Network unreachable" hasta que mwan3track declara la SIM "offline" a las 09:58:41, y el teléfono vuelve a las 09:58:40.
   - **Sin VPN pasa lo mismo:** la SIM cae a las 10:01:22, el teléfono vuelve a las ~10:02:00 y mwan3 la declara offline a las 10:02:06.
   - **Por qué:** al caer `ccinet0` la interfaz `wan0` no baja ("link connectivity loss"), así que mwan3 sigue mandando conexiones a la SIM hasta que fallan 4–5 rondas de ping (cada ~10 s a 8.8.4.4, 8.8.8.8, 208.67.222.222 y 208.67.220.220).
   - Con el cable no pasa (~3 s), porque al desconectar baja la interfaz.
   - La nota "en el acto" de la prueba 17 del 0301 medía la ruta, no el teléfono.
   - **Posible mejora del fabricante (opcional):** bajar `wan0` cuando cae `ccinet0`, o acortar `interval`/`down` en mwan3.
2. **VPN de salida: hasta ~60 s sin VPN tras conectar el túnel (defecto real, menor).**
   - **Causa:** `vpncli.sh check` (cron) arranca el túnel y aplica las reglas en el acto, antes de que conecte. Con "permitir sin VPN" marcado deja la LAN abierta y no vuelve a mirar hasta el minuto siguiente. Solo `restart` espera a que conecte.
   - **Cuándo pasa:** tras cada arranque y tras cada reconexión.
   - **Con "permitir sin VPN" desmarcado** no hay fuga: es un corte de hasta 60 s.
   - **Arreglo propuesto por Fable:** sacar la espera de `restart` a una función y llamarla también desde `check`. Va en segundo plano, fuera del bloqueo y hasta ~54 s. No aplicado aún.
   - **Pendiente medir:** si en el arranque hay algún momento sin protección antes del primer `check` con la opción desmarcada.
3. `verify-firmware.sh` da falsos FAIL con este firmware (binarios reprocesados por el fabricante y F6 en estado de fábrica). Hay que ajustarlo.

## No probado esta vez

- Desconectar físicamente el cable WAN (requiere persona; en 0301: ~3 s y ~1–2 s).

## Estado final

Portal, VPN de salida y "Aplicar a todas las conexiones" apagados; modo WAN NINGUNO. VPN de gestión **encendida** (aprovisionada en el punto 18).
Perfil `surfsharkus` cargado y apagado; portal registrado pero apagado.
