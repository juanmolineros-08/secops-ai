# SecOps AI

Agente de IA **local** que audita la seguridad de red de una máquina Ubuntu desde **Discord**.
Un LLM local (Qwen2.5 7B en Ollama) **detecta** los riesgos a partir de la salida de nmap, el código **verifica** cada hallazgo y cualquier cambio en el firewall exige que un humano pulse **“Permitir una vez”** en Discord.

Proyecto final de Énfasis 3 (Aplicaciones y Servicios Telemáticos) · Universidad del Cauca · diciembre de 2026 · Opción 2: SecOps AI.

**Autores:** Juan David Molineros Reyes · Kevin Vernaza

| Documento | Contenido |
|---|---|
| [`docs/arquitectura.md`](docs/arquitectura.md) | Diagramas de componentes, de secuencia (`/audit_network`, `/secops_fix`), mapa de controles de seguridad y puertos |
| [`docs/evolucion.md`](docs/evolucion.md) | De la v1 (PC, 3B, reglas fijas) a la v2 (universidad, 7B detecta): línea de tiempo, decisiones y problemas resueltos |
| [`reporte/metricas-3b-vs-7b.ipynb`](reporte/metricas-3b-vs-7b.ipynb) | Comparación medida de los dos modelos: velocidad, tiempo, memoria y calidad de detección |
| [`docs/presentacion-secops-ai.pdf`](docs/presentacion-secops-ai.pdf) | Presentación de la sustentación |

## Cómo funciona

```mermaid
flowchart LR
    A(["Administrador"]) -- "/audit_network" --> D["Discord"] --> G["OpenClaw<br/>(skills + plugin)"]
    G --> S["secops-audit<br/>nmap · ufw · iptables · auth.log"]
    S -- "tabla de puertos" --> L["Ollama · Qwen2.5 7B"]
    L -- "JSON de hallazgos" --> V{"Verificación<br/>¿puerto abierto?<br/>¿cita literal?<br/>¿expuesto?"}
    V -- "informe + /secops_fix sugeridos" --> D
    A -- "/secops_fix puerto 21" --> D
    D -. "tarjeta con botón" .-> A
    G -- "solo con «Permitir una vez»" --> X["secops-aplicar<br/>(catálogo cerrado)"] --> F[("UFW + log")]
```

| Comando en Discord | Qué pasa |
|---|---|
| `/audit_network` | Lectura automática: nmap, UFW, iptables y auth.log. El 7B detecta servicios de riesgo y responde en JSON; el código descarta lo que no esté en nmap (puerto cerrado o cita inexistente) y marca como MITIGADO lo que UFW ya bloquea. Tarda 2-4 min en CPU sin AVX2. |
| `/audit_network rapido` | Igual, pero solo con reglas fijas (sin LLM, segundos). |
| `/secops_fix puerto N` | Propone cerrar el puerto N con UFW. Se valida (N entero, nunca 22, hallazgo CRÍTICO/ALTO/MEDIO expuesto en la última auditoría de ≤ 15 min) y aparece una tarjeta con botones que solo el usuario autorizado puede aprobar (caduca en 2 min). Toda decisión queda en `/var/log/secops-acciones.log`. |
| `/secops_fix restaurar` | Con botón: `ufw --force reset` (borra las reglas y apaga UFW) para volver al estado inicial y repetir la demo. |

Los comandos se **escriben como texto** en el canal: escribe el comando, pulsa **Esc** para cerrar el menú de autocompletado de Discord y luego **Enter**. Si eliges la sugerencia del menú “APP”, Discord la envía como comando nativo, que espera respuesta en 3 s: la auditoría tarda minutos y Discord muestra “La aplicación no ha respondido”.

## Resultados

Medidos en la VM de la universidad (8 vCPU sin AVX2), tres ejecuciones por modelo con los mismos datos. Detalle y datos crudos en el [reporte](reporte/metricas-3b-vs-7b.ipynb).

![Detección por modelo](reporte/graficas/05-deteccion.png)

| | qwen2.5:3b | qwen2.5:7b-instruct-q4_K_M |
|---|---|---|
| FTP anónimo (21) como CRÍTICO | 0/3 (lo marca ALTO y no cita la evidencia) | **3/3, cita verificada** |
| Servicios que no están en las reglas (CUPS 631, HTTP 8080) | 1 de 2 | **2 de 2** |
| Alucinaciones descartadas por la verificación | 0 | 0 |
| Auditoría completa: en frío / con caché | 108 s / ~50 s | 245 s / ~111 s |
| RAM del modelo con contexto de 32K | 3,4 GB | 6,9 GB |

**Conclusión:** el 3B es ~2 veces más rápido pero no sirve como detector; el 7B detecta lo que pide el enunciado y generaliza a servicios no previstos, a cambio de 2-4 minutos por auditoría en CPU.

## Estructura del repositorio

| Ruta | Contenido |
|---|---|
| `configurar.sh` | Rellena tus IDs de Discord y tu HOME en los archivos (se ejecuta una vez). |
| `secops-u.sh` | Instalador por fases: paquetes, Ollama y modelos, Node 24 + OpenClaw 2026.11.10, plugin, skills y herramientas `secops-*`. |
| `demo-u-7b.sh` | Pone el 7B como modelo, activa Discord (instala el plugin del canal) y calienta el modelo. |
| `botones-u.sh` | Activa `/secops_fix`: instala `secops-aplicar`, sudoers mínimo, y FTP, CUPS y HTTP de prueba en una interfaz virtual. |
| `openclaw/plugins/secops-audit/` | Plugin de OpenClaw (tools `secops_audit` y `secops_fix`, aprobación con botones). |
| `openclaw/workspace/` | Skills (`audit-network`, `secops-fix`) y archivos del agente (`AGENTS.md`, `TOOLS.md`, `SOUL.md`…). |
| `openclaw/*.patch.json5` | Parches de configuración de OpenClaw (tools permitidas, canal Discord, aprobadores). |
| `secops/bin/` | Herramientas de solo lectura (`secops-audit`, `secops-nmap`, `secops-ufw`, `secops-iptables`, `secops-authlog`). |
| `secops/lib/` | Ayudantes root: `secops-aplicar` (escritura), `secops-guardar-hallazgos`, `filtrar-llm`. |
| `scripts/` | Medición de velocidad, RAM y precisión del modelo. |
| `reporte/` | Notebook de métricas, datos (`datos/*.csv`) y gráficas. |
| `docs/` | Arquitectura, evolución y presentación. |

El sufijo `-u` de los scripts indica que están pensados para la VM de la universidad (Ubuntu 22.04, sin Vagrant).

## Requisitos

- **Ubuntu 22.04** (probado) con `sudo` e Internet. Usa **una máquina de laboratorio**: `botones-u.sh` y `/secops_fix` cambian sudoers y el firewall.
- **≥ 16 GB de RAM** para el 7B (el modelo usa 6,9 GB con contexto de 32K; el agente, ~1,5 GB). Al menos 10 GB de disco libres (los dos modelos ocupan 6,6 GB).
- CPU x86-64, sin GPU. Sin AVX2 el 7B tarda 2-4 min por auditoría; en el PC con AVX2 tardó ~1,5 min.
- Una cuenta de Discord y un **bot propio** (paso 1).

Antes de clonar hace falta `git` (`sudo apt-get install -y git`). Dependencias que instala `secops-u.sh`: `curl nmap jq tmux ufw vsftpd` (apt), Ollama (instalador oficial), Node.js 24 (nodejs.org, verificado con SHA256), OpenClaw 2026.11.10 (npm) y los modelos `qwen2.5:3b` y `qwen2.5:7b-instruct-q4_K_M`.

## Instalación paso a paso

**1. Crear el bot de Discord** (en [discord.com/developers](https://discord.com/developers/applications)):
*New Application* → *Bot* → desactiva *Public Bot* → activa los intents *Message Content* y *Server Members* → *Reset Token* y guarda el token (no lo compartas).
En *OAuth2 → URL Generator* marca `bot` con los permisos: Ver canales, Enviar mensajes, Leer historial, Insertar enlaces y Adjuntar archivos (**sin Administrador**), e invítalo a un servidor tuyo.
Copia tres IDs con *Ajustes → Avanzado → Modo desarrollador* y clic derecho → *Copiar ID*: el del servidor, el de tu usuario y el del canal.

**2. Clonar y configurar** (la ruta `~/secops-u` es la que esperan los scripts; Ubuntu no siempre trae `git`):
```bash
sudo apt-get install -y git
git clone https://github.com/juanmolineros-08/secops-ai.git ~/secops-u
cd ~/secops-u
DISCORD_GUILD_ID=<id servidor> DISCORD_USER_ID=<tu id> DISCORD_CHANNEL_ID=<id canal> bash configurar.sh
```

**3. Instalar** (30-60 min, sobre todo por la descarga de los modelos; corre dentro de tmux, así que puedes desconectarte):
```bash
bash secops-u.sh todo          # al final debe decir "== OK ==" con 19 pasos en exit=0
```
Si se corta la sesión: `tmux attach -t secops-instalar`. Si falla un paso, se puede reanudar con `bash secops-u.sh todo --desde N`.

**4. Guardar el token del bot** (solo en la máquina, nunca en el repositorio):
```bash
read -rsp "Token: " T && printf 'DISCORD_BOT_TOKEN=%s\n' "$T" >> ~/.openclaw/.env && unset T && chmod 600 ~/.openclaw/.env
```

**5. Activar el 7B, Discord y la detección por el modelo** (~8 min, incluye calentar el modelo):
```bash
bash demo-u-7b.sh
```

**6. Activar los botones `/secops_fix`** y los servicios de prueba en la interfaz virtual (~8 min):
```bash
bash botones-u.sh
```

**7. Probar en Discord** (en el canal configurado; cada comando: escribir → **Esc** → **Enter**):
1. `/audit_network` → espera 2-4 min: FTP 21 **CRÍTICO**, CUPS 631 y HTTP 8080, con sus `/secops_fix puerto N`.
2. `/secops_fix puerto 22` → rechazado (SSH). `/secops_fix puerto 9999` → rechazado (no está en la auditoría).
3. `/secops_fix puerto 21` → **Denegar** → no se aplica. Repite → **Permitir una vez** → UFW activo (allow 22, deny entrante, deny 21).
4. `/audit_network` → lo que UFW bloquea sale **MITIGADO** y no se propone nada más. Registro: `sudo tail /var/log/secops-acciones.log`.
5. `/secops_fix restaurar` → **Permitir una vez** → estado inicial, listo para repetir.

**Deshacer todo** al terminar: `bash botones-u.sh limpiar` y `bash demo-u-7b.sh limpiar`.
Si `openclaw` dice *command not found*: `source ~/.profile`.

## Seguridad (resumen)

Lista blanca de comandos (`/usr/local/bin/secops-*`, solo lectura) · el modelo no elige herramientas (*command dispatch*) · escritura fuera de la lista blanca y con catálogo cerrado · validación del puerto contra la última auditoría (archivo root, ≤ 15 min) · aprobación por botón de un único usuario · revalidación justo antes de aplicar · argumentos sin shell · Ollama y gateway solo en 127.0.0.1 · log de todas las decisiones. Detalle en [`docs/arquitectura.md`](docs/arquitectura.md#4-controles-de-seguridad).

## Limitaciones conocidas

- En CPU sin AVX2 el 7B tarda 2-4 min; Discord puede mostrar “la aplicación no ha respondido” si se lanza el comando varias veces seguidas. Lánzalo una vez y espera.
- El modelo no razona bien la exposición (puede marcar ALTO un servicio que solo escucha en 127.0.0.1); por eso la exposición la calcula el código.
- Los mensajes libres (p. ej. “hola”) cargan el prompt completo del agente y tardan varios minutos; usa los comandos.
- Activar UFW deja la política de entrada en “denegar todo”: el primer cierre bloquea todos los puertos expuestos, y la auditoría siguiente los marca MITIGADO.
- El FTP vulnerable de prueba escucha en una interfaz virtual (`secops0`, 192.168.56.10/32) para no exponer nada a la red real.
- Quien tenga sesión en la máquina puede invocar los ayudantes con sudo; en producción, usar un usuario de servicio dedicado.

**Trabajo futuro:** GPU o CPU con AVX2, más acciones del catálogo (bloquear una IP), hallazgos de actualizaciones pendientes con apt y un usuario de servicio con permisos mínimos.
