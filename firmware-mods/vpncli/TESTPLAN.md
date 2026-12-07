# Plan de pruebas en equipo: VPN de salida (vpncli) y su convivencia

Preparado 2026-12-03 (diseño: Fable, leyendo el código). Estado de cada fila al final de la tabla.

## Base común

- **Camino:** la sesión de pruebas pasa por el router. Todo bloque con riesgo corre desligado de la sesión SSH
  (en el i7: `Invoke-CimMethod Win32_Process Create` → `wsl ... script`, como `~/notion-build/run_ui_vpncli.sh`)
  y deja su salida en un archivo.
- **Hombre muerto:** HM-A (5 min en RAM: `sleep 300; enabled=0; vpncli.sh stop`); HM-B (sobrevive a un
  reinicio: línea de cron que apaga la VPN si existe `/data/dm.armed` y uptime > 480 s); HM-C (10 min:
  devuelve `/etc/config/{network,wireless,firewall}` guardados en `/data/dm/` y reinicia).
- **Foto antes/después:** `vpncli.sh status`, `ip rule`, tabla 751, rutas por defecto, `/var/run/vpncli.exitif`,
  cabeza de FORWARD, `OCGW`/`VPNCLI` en PREROUTING, número de cadenas `VPNCLI_`, fastpath, `tc qdisc | grep htb`,
  `tunvpn.sh status` + `ping 10.77.88.1`, `ocgw.sh status`, `free`, OOM en `dmesg`.
- **Criterios:** **G** VPN de gestión sigue (ping 10.77.88.1; el contador de "Initialization Sequence
  Completed" de `/tmp/tunvpn.log` no sube). **K** sin fuga (el cliente ve la IP de la VPN o nada, nunca la del
  operador). **L** limpio al apagar (0 cadenas `VPNCLI_*`, sin regla 1000, tabla 751 vacía, sin tun1/wgcli,
  sin exitif, sin proceso).

## Matriz

AHORA = desde el PC · SURF = archivos Surfshark · PERS = persona en el router · SIM · WIFI · SRV = servidor PPTP/L2TP.

| Fila | Combinación (portal y gestión activos) | Cuándo | Estado |
|---|---|---|---|
| A0 | Solo lectura: sondas del equipo + foto | AHORA | hecho 2026-12-03 (flock, ip-full, ip6t_REJECT, sin netns) |
| A1 | vpncli apagada (línea base): foto, verify-firmware, test_cgi | AHORA | test_cgi OK |
| A2 | Bloqueada (activada sin túnel), Ethernet; luego `allow_down=1` | AHORA, HM-A | hecho: LAN cortada, router y gestión OK; allow_down abre por WAN |
| A3 | Bloqueada + `fw3 reload` + `ifdown/ifup wan` | AHORA, HM-A | pendiente |
| A4 | Bloqueada + reinicio | AHORA, HM-B | pendiente |
| A5 | WireGuard local por la página (`test_ui_vpncli.py`) + foto + exitif en el portal | AHORA | página ALL OK; falta foto del portal (shaping → wgcli) |
| A6 | Portal + bloqueada / WG local: cliente **sin login** (DNS, redirección) | PERS (teléfono) | pendiente: decide C1 |
| B1 | OpenVPN Surfshark conectada, Ethernet | SURF, HM-A | pendiente |
| B2 | WireGuard Surfshark; cambio OVPN↔WG en caliente | SURF, HM-A | pendiente |
| B3 | Portal + conectada: redirección, login, conteo, límite de subida en tun1/wgcli | SURF + PERS | pendiente |
| B4 | Caída y vuelta de WAN con VPN conectada | SURF, HM-A | pendiente |
| B5 | Reinicio con VPN activada | SURF, HM-B | pendiente |
| B6 | Portal apagado + conectada (fastpath) | SURF, HM-A | pendiente |
| V1 | VPN del fabricante sola (GRE y PPTP o L2TP): referencia | SRV, HM-C | pendiente |
| V2 | VPN del fabricante + vpncli conectada (WG) | SRV + SURF, HM-C | pendiente |
| V3 | VPN del fabricante + vpncli bloqueada; encender/apagar la del fabricante | SRV, HM-C | pendiente |
| M1 | Móvil: OVPN y WG, re-enganche 4G/5G, MTU, netparam | SIM + PERS + SURF | pendiente (SIM con error) |
| W1 | Wi-Fi WAN: WG conectada, caída del Wi-Fi | WIFI + SURF, HM-C | pendiente |
| X1 | Cambio de modo WAN con VPN conectada (Ethernet→móvil→Wi-Fi) | SIM + WIFI + PERS | pendiente |

Quitadas por repetidas: portal apagado en cada WAN (basta B6); OVPN y WG en cada WAN (las rutas no dependen del
tipo); bloqueada en cada WAN (el código no nombra la WAN); los tres protocolos del fabricante (uno con ppp + GRE).

## Criterios por fila (resumen)

- **A3:** mismas reglas tras `fw3 reload` y `ifup wan`, una sola regla 1000, `ocgw.sh status` blocked=no, G en ≤90 s.
- **A4/B5:** desde el primer minuto la LAN está cerrada (nunca abierta), G, portal arriba; B5 además reconecta solo.
- **A6:** cliente sin login: `nslookup login.h3s-iot.com 192.168.1.1` responde; `curl http://example.com/` redirige al portal.
- **B1/B2:** connected; K con IP de Surfshark; DNS de la VPN; descarga de 100 MB; memoria y OOM; G; el router sigue saliendo por la WAN. B2: al cambiar de tipo no queda NAT ni `VPNCLI_IN` huérfano, un solo túnel, sin fuga durante el cambio.
- **B3:** teléfono: portal, login, navega con IP de Surfshark, `OCGW_ACCT` cuenta, `tc -s class show dev tun1|wgcli` con su clase y límite; al apagar vpncli la clase vuelve a eth0.1 en ≤10 s.
- **B4:** en la caída no hay fuga y sale `default dev` de la 751; reconecta en ≤2 min; límite de subida sigue en el túnel.
- **V1-V3:** anotar interfaz y rutas de la VPN del fabricante; con vpncli conectada, por dónde sale la LAN, si el túnel viaja dentro de la del fabricante, MTU (`ping -f -l 1392`); K, G, sin reinicios ni OOM; reglas intactas al encender/apagar la del fabricante.
- **M1/W1/X1:** K en cada re-enganche o cambio de WAN, reglas vuelven solas, MTU con WG, exitif en el túnel, G.

## Choques encontrados en el código

- **C1 — corregido 2026-12-03:** con portal y vpncli, el DNS al router de un cliente sin login salía de
  `OCGW_NAT` (RETURN a la IP del router), lo cambiaba `VPNCLI_DNS` al DNS de la VPN y `OCGW_FWD` lo rechazaba:
  el cliente no resolvía el portal y no podía iniciar sesión. Arreglo: `omnicap-gw/main.go` redirige el puerto
  53 antes del RETURN. Verificar en A6.
- **C2 — decidir:** la regla `iif br-lan lookup 751` no tiene excepciones: con la VPN de salida activa, el
  reenvío de puertos/DMZ, LAN → 10.77.88.0/24, LAN → red remota de la VPN del fabricante y LAN → módem de arriba
  (192.168.2.1) van al túnel (o se cortan si está bloqueada).
- **C3 — medir (V1/V2):** si la VPN del fabricante es ruta por defecto, el túnel de vpncli viaja dentro y el MSS no la considera.
- **C4 — medir (M1):** MTU de WireGuard 1420 fijo sobre móvil.
- **C5 — medir (A2/B4):** `newexit` vacía conntrack en cada cambio de salida: corta todas las conexiones (no la VPN de gestión, que es del router).
- **C6 — menor:** orden entre `OCGW_ACCT`/`OCGW_FWD` y `VPNCLI_FWD`; solo cuenta de más si el `ip` no acepta `unreachable`.
- **C7 — leer (A3/M1):** si el fabricante pone fastpath a 0 en un cambio de WAN (ventana ≤60 s).
- **C8 — medir (B3):** HTB sobre tun1/wgcli; hasta 10 s sin límite tras conectar.
- **C9 — medir (B1/B2/M1):** memoria (~28 MB libres + otro OpenVPN o wireguard-go, ~5 MB).
- **C10 — sin choque:** nombres (tun0 / tun1 / wgcli / ppp / gre), tabla 751 y prioridad 1000.
- **C11 — límite:** `br0`/`lan2` queda fuera de la regla y del corte.

## Orden y lo que hace falta

1. A3, A4, foto de A5 — ahora (~1 h).
2. A6 — con un teléfono (30 min); decide C1.
3. Surfshark: B1, B2, B4, B6, B5 (~2,5 h); B3 con teléfono (45 min).
4. V1-V3 (~2 h). 5. SIM: M1 (1,5 h); W1 (45 min); X1 (30 min). 6. Cierre: `test_ui_modules.py` + `verify-firmware.sh`.

Hace falta: `.ovpn` + usuario/clave **de servicio** + `.conf` de WireGuard de Surfshark; SIM que funcione y con
datos; un teléfono por Wi-Fi y un usuario de prueba del portal con límite de subida; una red Wi-Fi para el modo
Wi-Fi WAN; datos de un servidor PPTP/L2TP y del extremo GRE si existen; acceso a un equipo en 10.77.88.0/24;
decisión sobre C2.

---

## Resultados prueba real end-to-end — 2026-12-03 (cliente: Samsung S20 en Wi-Fi del router; Surfshark US real)

- **A1-A5 egreso real:** ✅ túnel conecta (Surfshark US Washington), IP pública del teléfono 186.81.58.238 (ISP) → 79.127.132.102 (Surfshark); DNS forzado al DNS del perfil (VPNCLI_DNS DNAT), IPv6 DNS rechazado.
- **A6 kill switch:** ✅ fail-closed (allow_down=0 → lan=blocked, sin fuga a WAN); fail-open (allow_down=1 → sale por WAN). (Túnel-caído forzado con perfil dummy remote 192.0.2.1.)
- **A7 teardown:** ✅ al deshabilitar se eliminan ip rule 751, tabla 751, cadenas VPNCLI y tun1; teléfono vuelve al ISP.
- **A8 UI (3 perfiles/editar/EN-ES/errores/log):** ✅ cubierto por tools/test_ui_vpncli.py (sesión previa) + ruta de perfil real validada. El CGI usa sesión (no basic auth) → manejar la página con Playwright (login admin/admin).
- **C portal cautivo:** ✅ coexiste (egreso VPN con omnicap activo). OCGW_FWD tiene exención `mark 0x800000 -j RETURN` (otra función del firmware). OCGW_NAT VACÍO en el equipo → el omnicap desplegado precede al redirect NAT (binario C1 no desplegado).
- **D VPN de gestión (tunvpn):** ✅ coexiste (tun0 10.77.88.2/24 route-nopull, independiente de tun1/tabla 751).
- **E modo WAN:** ⏳ no probado en vivo (requiere WAN→cliente Wi-Fi + AP upstream). vpncli es agnóstico al medio de WAN.
- **DNS familiar Cloudflare:** hoy NO hay family DNS; cautivos resuelven por dnsmasq→upstream ISP. Demostrado (y revertido) que poner upstream dnsmasq=1.1.1.3/1.0.0.3 hace que el teléfono resuelva por Family (afecta a todos los no-VPN; no llega por el script). Walled garden = lista de hosts en campo `walled_garden` → omnicap resuelve y llena ipset ocgw_wg. Gotcha: si el cautivo usa otro resolver que el demonio, los CDN del walled garden pueden quedar fuera del ipset.

### Hallazgos para el módulo
- El perfil de Surfshark trae `script-security` y `route-delay`, que AWK_OVPN rechaza (`err=directive:`): candidato a descartarlos en silencio en vez de fallar el import.
- `AUTH_FAILED` ocurre tras verificar certificados → siempre indica credenciales, no perfil.

### Pendiente
1. Modo WAN en vivo (E). 2. Family DNS por el script (campo DNS en provisioning + omnicap; para solo-cautivos, DNAT :53→1.1.1.3 en OCGW_NAT). 3. Compilar/desplegar el binario omnicap-gw con fix C1 (OCGW_NAT vacío) y probarlo. 4. Decisión C2 (ip rule sin excepciones). 5. Commit rama surfshark-vpn + paquete OEM (solo cuando el usuario lo pida).
