---
name: secops-fix
description: Aplica una corrección de firewall del catálogo SecOps (prueba, ufw-base, ftp, restaurar, puerto N). Escritura: requiere aprobación con botón.
user-invocable: true
disable-model-invocation: true
command-dispatch: tool
command-tool: secops_fix
command-arg-mode: raw
metadata: { "openclaw": { "emoji": "🔧" } }
---

# /secops_fix <accion>

Ejecuta la herramienta `secops_fix` directamente (command dispatch: el modelo no decide nada).

- Catálogo fijo: `prueba` (no cambia nada), `ufw-base` (permite 22/tcp, deniega el resto de entrada, activa UFW), `ftp` (`ufw deny 21/tcp`; si UFW está apagado, permite 22 y lo activa), `restaurar` (`ufw --force reset`: deshace todo y apaga UFW).
- Catálogo dinámico: `puerto <N>` → `ufw deny N/tcp`. Solo si N es entero 1-65535, N ≠ 22 y figura como hallazgo mitigable (CRITICO, ALTO o MEDIO expuesto a la red) en `/var/lib/secops/hallazgos.json` de la última `/audit_network` (≤ 15 min). Si UFW está apagado, además `allow 22/tcp`, `default deny incoming` y `enable`.
- Antes de ejecutar, la tool pide aprobación al gateway (`plugin.approval.request`) y sale una tarjeta en Discord (Permitir una vez / Denegar, 2 minutos). Solo se aplica si ESA solicitud vuelve con `allow-once`; `secops-aplicar` vuelve a validar justo antes de aplicar.
- Toda decisión (aprobada, denegada, expirada o rechazada por validación) queda en `/var/log/secops-acciones.log` dentro de la VM.
