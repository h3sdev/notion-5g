# Plan de pruebas: VPN de salida aplica las reglas en cuanto el túnel conecta (`apply_when_up`)

**Defecto (prueba 2319, novedad 2):** `vpncli.sh check` (cron, cada minuto) arranca el túnel y aplica las reglas en el
mismo instante, antes de que conecte. La LAN queda en el modo previo hasta el siguiente minuto:
- con "Permitir Internet si la VPN está caída" (`allow_down=1`), sale **sin VPN** hasta 60 s con el túnel ya conectado;
- con la opción desmarcada (valor de fábrica), queda **cortada** hasta 60 s de más.
Pasa tras cada arranque y tras cada reconexión del túnel. `restart` (la GUI) ya esperaba, hasta 30 s.

**Arreglo:** función `apply_when_up` (espera en segundo plano, fuera del bloqueo, a que el túnel conecte, cada 2 s, hasta 54 s,
y aplica). La llaman `check` (si el túnel corre pero no está conectado) y `restart` (antes esperaba solo 30 s).

**Cómo se prueba sin firmware nuevo:** `vpncli.sh` corregido montado encima del original (`mount --bind`, se pierde al
reiniciar). El arranque real se simula con `vpncli.sh stop` y esperando al cron, que es el mismo camino que tras el arranque.
Medición: registro en el router cada 1 s de `state`, `lan` y regla 900; el teléfono por ADB comprueba su IP pública.
Métrica principal: **segundos entre "Initialization Sequence Completed" y `lan=vpn`** (antes: hasta 60; esperado: ≤ 3).

| Caso | Situación | Pasos | Esperado |
|---|---|---|---|
| TC1 | Arranque simulado, `allow_down=1` | `stop`, esperar al cron | LAN abierta mientras conecta; `lan=vpn` ≤ 3 s después de conectar; teléfono con IP de la VPN |
| TC2 | Arranque simulado, `allow_down=0` (fábrica) | igual | LAN cortada mientras conecta (sin fuga); `lan=vpn` ≤ 3 s después de conectar |
| TC3 | Caída y reconexión, `allow_down=1` | bloquear UDP 443 + matar openvpn; desbloquear | mientras cae: según `check`; al reconectar `lan=vpn` ≤ 3 s |
| TC4 | Caída y reconexión, `allow_down=0` | igual | cortada sin fuga mientras cae (kill switch); `lan=vpn` ≤ 3 s al reconectar |
| TC5 | Encender y apagar por la GUI (`restart`) | GUI on/off | "Conectada" y `lan=vpn` sin esperar al cron; al apagar se quitan reglas y cadenas |
| TC6 | Servidor que nunca conecta | perfil con `remote` inalcanzable, 4 min | nunca más de 1–2 esperas vivas a la vez; LAN según `allow_down`; CPU normal |
| TC7 | VPN apagada | 3 min | `check` sale sin crear esperas |
| TC8 | Banda ancha dual (SIM preferida) | modo por GUI, TC1 de nuevo | regla 900 antes de mwan3; teléfono por la VPN |
| TC9 | Reinicio real con el firmware actual, `allow_down=0` | reinicio por GUI, muestreo desde que responde SSH | ver si hay algún momento con la LAN saliendo sin VPN antes del primer `check` (pregunta de Fable; no depende del arreglo) |
| TC10 | Pruebas existentes | `test_parser.sh`, `test_cgi.py`, `test_ui_vpncli.py` | sin cambios |

Resultado: ver `TEST-REPORT-apply-when-up.md`.
