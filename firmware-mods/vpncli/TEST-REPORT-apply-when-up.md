# Resultado: VPN de salida aplica las reglas en cuanto el túnel conecta (`apply_when_up`)

**Fecha:** 2026-12-08 · **Equipo:** firmware del fabricante sobre el paquete 2319, con `vpncli.sh` corregido montado
encima (`mount --bind`) · **Cliente:** Samsung S20+ por ADB · Plan: `TESTPLAN-apply-when-up.md` · Revisión: Fable (2 correcciones aplicadas)

Métrica: segundos entre "Initialization Sequence Completed" y `lan=vpn`, en un registro cada ~1 s en el router.

| Caso | Resultado |
|---|---|
| TC1 Arranque simulado, `allow_down=1` | ✅ conecta 10:39:02 → `lan=vpn` 10:39:04 (**2 s**; antes hasta 60) |
| TC2 Arranque simulado, `allow_down=0` | ✅ cortada mientras conecta (sin fuga); conecta 11:47:02 → `lan=vpn` 11:47:03 (**1 s**) |
| TC3 Caída real (UDP 443 bloqueado en los dos sentidos hasta el reinicio de OpenVPN) y reconexión, `allow_down=1` | ✅ reconecta 11:02:26 → `lan=vpn` 11:02:28 (**2 s**; antes salía sin VPN hasta 11:03:00) |
| TC4 Igual, `allow_down=0` | ✅ cortada sin fuga mientras cae; reconecta 10:59:12 → `lan=vpn` 10:59:13 (**1 s**) |
| TC5 Encender por la GUI (`restart`) | ✅ conecta 10:38:12 → `lan=vpn` 10:38:14 |
| TC6 Túnel que no conecta durante 5 min | ✅ como máximo 1 espera viva a la vez; CPU 92 % libre; al desbloquear `lan=vpn` en 2 s |
| TC7 Apagar por la GUI | ✅ sin regla 900, sin cadenas, sin `tun1`, 0 esperas en 2 min |
| TC8 Banda ancha dual (SIM preferida) | ✅ conecta 11:16:01 → `lan=vpn` 11:16:03; regla 900 antes de mwan3; teléfono por la VPN |
| TC9 Reinicio real con el firmware actual (sin arreglo), `allow_down=0` | ✅ sin fuga: desde el primer instante con SSH (48 s) la LAN está cortada; el defecto se ve: conecta a los 72 s y `lan=vpn` a los 129 s (57 s de corte de más) |
| TC10 Pruebas existentes | ✅ `test_parser.sh` 334/334; `test_cgi.py` ALL OK; `test_ui_vpncli.py` 33 OK, 1 FAIL igual que sin el arreglo ("this PC's traffic goes into the tunnel": el i7 sale a internet por su Wi-Fi desde el cambio de métricas del 2026-12-07) |
| TC11 (de la revisión de Fable) `stop` con una espera viva | ✅ la espera se rinde a los ~54 s **sin** volver a poner reglas (antes las habría puesto) |

**Notas.**
- Una primera corrida de `test_ui_vpncli.py` falló en WireGuard por un servidor de prueba (`wireguard-go`) que había quedado
  vivo de una corrida anterior interrumpida; limpio, pasa igual que sin el arreglo.
- Fuera de este cambio (Fable): `PersistentKeepalive = 0` en un perfil WireGuard se acepta; un túnel inactivo queda
  "no conectado" a los 180 s. Pendiente decidir si se fuerza un mínimo.
