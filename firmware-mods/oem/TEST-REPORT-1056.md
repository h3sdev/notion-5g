# Prueba: firmware del fabricante sobre el paquete OEM 2026-12-14-1056 (2026-12-14)

Firmware: kernel `5.4.288+ #32 SMP PREEMPT Tue Dec 15 03:12:46 UTC 2026` (14-dic 22:12 hora Colombia).
Paquete: `h3s-firmware-oem-2026-12-14-1056.zip` (mismos archivos que 2124; solo instrucciones con ruta + MD5 por archivo).
Método: interfaz web (Playwright) + celular por ADB/CDP; SSH solo para verificar.

## Versión anterior del fabricante (kernel #31, 14-dic 09:27, sobre 2124): incompleta

`vpncli.sh`, `ocgw.sh`, `firewall.netparam.sh` correctos; `tunvpn.sh` a medias (faltaban las 4 líneas finales con
`locked`); los 4 `.js` seguían siendo los de 1826. Su IA aplicó la tabla a mano en vez de copiar `files/`. Por eso
se armó 1056 con "copiar, no editar" y el MD5 de cada archivo.

## Esta versión

| # | Prueba | Resultado |
|---|---|---|
| 1 | Los 8 archivos de la corrección | OK: contenido idéntico al paquete. Los 4 `.js` con fin de línea Windows (CRLF), inofensivo: 122 de los 176 archivos web propios del fabricante también lo tienen (su árbol pasa por Windows) |
| 2 | Permisos | **Observación:** los 4 scripts (`vpncli.sh`, `tunvpn.sh`, `ocgw.sh`, `firewall.netparam.sh`) quedaron 0655 en vez de 0755; los otros 47 de `/usr/sbin` están bien. Funciona igual (todo corre como root: cron, lighttpd, include del firewall, y root ejecuta con cualquier bit x). Riesgo: si un día quedan 0644 dejan de andar el cron y los botones. 0655 no sale solo: alguien hizo `chmod 655` en vez de 755. Avisar sin pedir versión nueva |
| 3 | `verify-firmware.sh` | Solo diferencias conocidas (binarios re-strippeados, `index.html`/Messages fusionados, `tunlite.ko`, F6 falso) + los `.js` por CRLF |
| 4 | Estado de fábrica tras el flasheo | OK (F1, F2, F3, F7 sin fallos); no hizo falta reset |
| 5 | VPN de gestión por la web (`test_provision_ui.py`) | OK conectada. Los 3 FAIL del portal: dato de prueba viejo (`agent_url` http en `provision-prod-vpn.json`), no el firmware |
| 6 | test_cgi netparam / vpncli / omnicap, test_ui netparam | ALL OK |
| 7 | `verify-device.sh` | Solo el FAIL de permisos de la fila 2 |
| 8 | Registro del portal (`test_register_ui.py`) | ALL OK: corriendo con login seguro, NAS y URL de omnicap, certificado descargado |
| 9 | Cuota de compartir de la SIM | **Renovada** (14-dic 23:15): con TTL 63 hacia un servidor de prueba la conexión pasa (21 MB a ~7 Mbps). Agotándola desde las 23:20, ver abajo |

## Pendiente

1. Terminar de agotar la cuota de compartir (`~/notion-build/exhaust.log` en el WSL del i7) y entonces probar el
   parámetro de red real: con la opción apagada el celular/i7 sin salida por la SIM; encendida, sale.
2. Celular (no aparece por ADB: conectarlo por USB al i7 y a la Wi-Fi del router): portal (sin registro → redirección →
   internet), VPN de salida Surfshark (IP pública = servidor VPN) y kill switch.
3. Banda ancha dual (corte de cable con persona, SIM con `gui_mobiledata.py`) con portal y VPN encendidos.
4. `test_ui_vpncli.py` (desacoplado, porque deja al i7 sin red).
5. Reinicio (fast path, portal y VPN a los 4 min; `/data/eeh_journal.txt`).
6. Restablecimiento de fábrica al final.
7. Mensaje al fabricante: nota de permisos 0755 y copia sin pasar por Windows (no urgente).
