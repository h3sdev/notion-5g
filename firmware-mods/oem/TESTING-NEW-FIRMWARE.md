# Probar rápido un firmware nuevo del fabricante

Lo que nos hizo perder tiempo al probar el firmware 0301 (2026-12-07) y cómo evitarlo la próxima vez.
Resultados de esa prueba: `TEST-REPORT-0301.md`. Scripts: `tools/e2e/`.

Regla: todo se configura por la interfaz web (Chromium/Playwright) y el celular (ADB), como un técnico.
SSH solo para verificar (reglas, contadores, md5, logs).

## 1. Antes de empezar (5 min)

| Paso | Por qué |
|---|---|
| En el i7: `route add 190.145.155.2 mask 255.255.255.255 192.168.2.1 metric 1` (se pierde al reiniciar el i7) | Con el cable del i7 en el router, el router es su puerta de enlace: si la VPN de salida corta la LAN, se cae el WireGuard de control y quedamos sin acceso (pasó el 2026-12-03; hubo que desconectar el cable). |
| Probar la VPN siempre primero con "permitir sin VPN" marcado (`allow_down=1`) | Mismo bloqueo. |
| Go está en `~/.local/go/bin` del WSL del i7 | El shell no interactivo no lo tiene en el PATH. |
| Comprobar que los archivos del firmware son los del paquete: `tools/verify-firmware.sh` y en el equipo `rsh.sh 'sh -s' < ../netparam/tools/verify-device.sh` | Así se ve en 1 minuto si el fabricante metió todo (en 0301 omnicap-gw seguía con el build anterior). |

## 2. Acceso y control: trampas conocidas

- **Comandos al router desde WSL:** mandar el script por la entrada estándar (`cat <<'EOF' | ssh i7-wg 'wsl -d Ubuntu-22.04 -- bash -s'`), no por argumento: cmd.exe rompe las comillas y `$`. Dentro, dar `</dev/null` a `rsh.sh` o se come el heredoc.
- **Scripts largos en el router:** `NOTION_PASS=... scripts/rsh.sh 'sh -s' < script.sh`. Sin eso se ejecutan en WSL, no en el router. Busybox del router no tiene `timeout` ni `base64`.
- **Procesos que deben seguir vivos** (registro de 30 min, temporizador de seguridad): en el router con `( trap "" HUP INT TERM; ... ) </dev/null >/dev/null 2>&1 &`. En WSL, `nohup` muere al cerrar la sesión SSH.
- **SSH al router a veces da timeout** en el primer intento: reintentar.
- **scp a Windows "dest open Failure":** el archivo está abierto; usar otro nombre.
- **`/usr/sbin` es squashfs (solo lectura):** para probar un cambio de `vpncli.sh` sin firmware nuevo: `mount --bind /tmp/vpncli.sh /usr/sbin/vpncli.sh`. `/system/etc` sí es escribible (el restablecimiento de fábrica lo deja como estaba).
- **Con el portal activo** el i7 no entra por SSH desde la LAN: usar la VPN de gestión (`ssh root@10.77.88.2` desde h3s-dev) o excluir el equipo.

## 3. Interfaz web con Playwright

- La página del router reemplaza `Map`: `page.evaluate`, `all_inner_texts` fallan (`this._engines.set`). Usar solo localizadores, `click`, `select_option`, `is_checked`, `inner_text`.
- Al entrar aparece "La fuerza de la contraseña es baja": cerrar con "x" (los scripts lo hacen).
- Escribir usuario/clave con `type(..., delay=60)` si `fill` no inicia sesión.
- Botón Aplicar: `#lt_btnApply`. Esperar 8 s después.
- Dónde está cada cosa:
  - Banda ancha dual: Router > Banda ancha dual, `#SelWANConnMode` (NINGUNO / Ethernet (preferido) + Red móvil / Red móvil (preferido) + Ethernet).
  - Quitar la SIM sin tocarla: Internet > Red móvil > Conexión a Internet, `#SelInterConnMode` = Desactivado / Celular.
  - VPN de salida y Portal cautivo: Router > Configuraciones avanzadas.
  - Parámetro de red: Router > Configuración del sistema > Diagnóstico.
  - Reiniciar / fábrica: Router > Configuración del sistema > Gestión del enrutador (`#lt_rm_btnReboot` + `#lt_btnOK`; `#lt_rm_btnResetFactory` + "Restaurar").
- Las capturas de pantalla no se pueden leer desde Claude (lo bloquea un hook): verificar con texto (`gui_text.py`) o con contadores por SSH.

| Script (`tools/e2e/`) | Hace |
|---|---|
| `gui_wanmode.py ["<modo>"]` | lee o cambia Banda ancha dual |
| `gui_mobiledata.py Desactivado\|Celular` | corta o devuelve la SIM |
| `gui_portal.py on\|off` | portal cautivo |
| `gui_vpn.py <usuario> <clave> <salida>` | carga el perfil Surfshark desde `Downloads\h3s_router_5g_openvpn.zip` y conecta |
| `gui_vpn_onoff.py on\|off` | VPN de salida con el perfil guardado |
| `gui_allow.py 0\|1` | "Permitir Internet si la VPN está caída" (kill switch) |
| `gui_np.py 0\|1` | "Aplicar a todas las conexiones" |
| `gui_reboot.py`, `gui_factory.py` | reinicio, restablecimiento de fábrica |
| `gui_text.py [menú...]` | texto visible de la página |

Los `.py` se ejecutan en el WSL del i7 desde el repo (`python3 firmware-mods/oem/tools/e2e/<script>.py`; Playwright ya está instalado ahí). Los `.bat` y `cdp.mjs` se copian a `C:\Users\diego\` y se ejecutan en Windows.

## 4. Celular (Samsung S20+, ADB en el i7)

- `adb` no está en el PATH: los `.bat` añaden `C:\Users\diego\AppData\Local\Android\Sdk\platform-tools`.
- El servidor adb muere al cerrar la sesión SSH: `adb forward` y el comando que lo usa van en la misma llamada (`ph.bat`).
- **Android desactiva la red del router** (`NETWORK_SELECTION_DISABLED_BY_WIFI_MANAGER`) tras un rato sin internet (SIM cortada, kill switch). `cmd wifi connect-network`/`enable-network` están prohibidos para el shell. Arreglo: `am start -a android.settings.WIFI_SETTINGS`, `uiautomator dump`, `tap.py "<SSID>"` y `input tap x y`.
- uiautomator no ve el contenido de Chrome. Para leer o llenar páginas: Chrome DevTools con `ph.bat "<js>"` (usa `cdp.mjs`, que debe estar en `C:\Users\diego\`).
- **IP pública del celular:** `ph.bat` con `fetch('https://1.1.1.1/cdn-cgi/trace')` (línea `ip=`). ipinfo.io devuelve 429 con las IP de Claro y una página http no puede pedir https (mixed content).
- Mantener la pantalla encendida: `svc power stayon true`.
- Para que el celular pase el portal sin registrarse: `ipset add ocgw_bypass <MAC>` (el cron del portal puede borrarlo).

## 5. Pruebas con personas (desconectar cable, etc.)

- Registrar 30 min, no 6: dos veces el registro terminó antes de que Diego desconectara el cable. `failstart30.sh` (estado del WAN cada 2 s en `/tmp/failwatch.log`) y `vpnwan.sh` (VPN y fugas cada 3 s).
- Medir tiempos con `logread` (`port 0 link down/up`) y el registro, no con el reloj de la conversación.
- Avisar a la persona solo cuando el registro ya está corriendo.

## 6. Lo que el firmware nuevo puede romper (revisar siempre)

- **Reinicio:** el demonio del fabricante `/usr/bin/router` reescribe `/sys/kernel/fastpath/fp_forward/bypass_fastpath` una vez al arrancar, después del firewall. Verificar el valor 3–4 min después de arrancar, no a los 40 s. Desde el paquete 1135 el cron `firewall.netparam.sh check` lo corrige en ≤1 min.
- **Banda ancha dual (mwan3)** pone reglas `ip rule` 1001–3002, y `/etc/init.d/mwan3 stop` borra todas las de 1000 a 3999. Cualquier regla nuestra debe ir antes de 1000 (vpncli usa 900). Probar la VPN de salida en los 3 modos.
- **TTL:** la regla solo cuenta lo que no va por fast path. Comparar el contador de la regla con `tx` de `ccinet0` con el celular descargando.
- Restablecimiento de fábrica: deja modo WAN NINGUNO y todas nuestras funciones apagadas; hay que volver a cargar el perfil de VPN.

## 6b. Cuota de compartir de la SIM (para probar el parámetro de red de verdad)

El operador detecta el uso compartido por el TTL: el tráfico del propio equipo sale con 64, el de un cliente
detrás del router con 63. Con la cuota de compartir agotada, el tráfico con 63 ni siquiera abre la conexión
(`SYN_SENT UNREPLIED`); el parámetro de red (TTL 64) lo vuelve a dejar pasar.

- **¿Se renovó?** Regla temporal en el router, DESPUÉS de la de netparam y solo hacia un servidor de prueba:
  `iptables -t mangle -A POSTROUTING -o ccinet+ -d 141.95.207.211 -m comment --comment h3stest -j TTL --ttl-set 63`
  y desde el i7 (sale por el router):
  `curl -s -m 25 -o /dev/null --resolve proof.ovh.net:443:141.95.207.211 -w "%{http_code} %{size_download}" https://proof.ovh.net/files/100Mb.dat`.
  Descarga = cuota disponible; sin respuesta = agotada. El contador de la regla (`iptables -t mangle -L POSTROUTING -v`) confirma que se aplicó.
  Solo ese servidor va con 63: el resto del i7 y el celular siguen con 64 (netparam), así que no se pierde el acceso.
- **Agotarla:** `~/notion-build/exhaust.sh` en el WSL del i7, lanzado desacoplado
  (`Invoke-CimMethod Win32_Process Create` con `wsl -d Ubuntu-22.04 -- bash /home/ubudev/notion-build/exhaust.sh`):
  repite 1Gb.dat de OVH, anota en `~/notion-build/exhaust.log` y para con 3 vueltas sin datos (BLOCKED) o 30 GB.
- **Después:** quitar la regla (`-D` igual que `-A`), probar con el celular/i7 con la opción apagada (sin salida) y encendida (sale).
- Con la VPN de salida encendida la descarga va dentro del túnel (TTL 64 del router) y no gasta cuota: apagarla. El kill switch también corta al i7 (es cliente del router): el lazo marca un falso BLOCKED, y el acceso que queda es la VPN de gestión (`root@10.77.88.2` desde h3s-dev).
- Trampas: el `wget`/`nc` de BusyBox del router no sirven (sin `-w`, falla con redirecciones); tele2 (90.130.70.73) no responde por esta SIM; OVH por http redirige a https.

## 7. Orden recomendado (≈2 h con el celular)

1. Verificar archivos (`verify-firmware.sh`, `verify-device.sh`) y pruebas de interfaz (`netparam/tools/test_cgi.py`, `test_ui.py`, `vpncli/tools/test_ui_vpncli.py`, `lib/test_register_ui.py`).
2. Parámetro de red: activar por la web, el celular descarga, comparar contadores.
3. Portal con el celular (sin registro → redirección → registro → internet).
4. VPN de salida: IP pública del celular = servidor VPN; kill switch.
5. Banda ancha dual en los 2 modos: corte y regreso (cable con persona, SIM con `gui_mobiledata.py`), con portal y VPN encendidos.
6. VPN de gestión (tunvpn) por la web y entrar por SSH a 10.77.88.2.
7. Reinicio: revisar fast path, portal y VPN a los 4 min; `/data/eeh_journal.txt` para reinicios inesperados.
8. Restablecimiento de fábrica al final: valores por defecto y `verify-device.sh` ALL OK.
