# Herramientas de auditoría (solo lectura)

Usa la herramienta `exec` solo con estos comandos (cualquier otro está bloqueado por la allowlist).
Llama a `exec` solo con el parámetro `command` (por ejemplo `{"command": "secops-ufw"}`); no pongas `host` ni `node`.

| Comando | Qué hace |
|---|---|
| `secops-nmap [IP]` | nmap a 127.0.0.1 y 192.168.56.10 (interfaz de laboratorio) |
| `secops-ufw` | `ufw status verbose` |
| `secops-iptables` | `iptables -L -n -v --line-numbers` |
| `secops-authlog [N]` | resumen de `/var/log/auth.log` y últimas N líneas |
| `secops-audit` | auditoría completa con informe (1-3 min) |

- Para una auditoría completa el usuario usa `/audit_network`.
- Escritura (`ufw`, `iptables`): no la ejecutes; propón el comando exacto y espera aprobación.
