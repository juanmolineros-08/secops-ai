---
name: audit-network
description: Auditoría de red de la VM (nmap, ufw, iptables, auth.log) con análisis del LLM. Solo lectura.
user-invocable: true
disable-model-invocation: true
command-dispatch: tool
command-tool: secops_audit
command-arg-mode: raw
metadata: { "openclaw": { "requires": { "bins": ["secops-audit", "nmap"] }, "emoji": "🛡️" } }
---

# /audit_network

Ejecuta la herramienta `secops_audit` directamente (command dispatch: el modelo no decide nada).

- Escanea con nmap (SYN, versiones, script `ftp-anon`) `127.0.0.1` y, si existe la interfaz de laboratorio, `192.168.56.10`.
- Lee `ufw status verbose`, `iptables -L -n -v` y un resumen de `/var/log/auth.log`.
- El LLM local detecta los servicios de riesgo a partir de la salida de nmap (JSON) y el código verifica cada hallazgo (puerto abierto, cita literal, exposición, estado de UFW). Las reglas fijas se muestran como referencia.
- `/audit_network rapido` usa solo las reglas fijas (sin LLM).
- No modifica nada: las reglas `ufw` se proponen y requieren aprobación del usuario.
