# Cómo evolucionó el proyecto

Dos versiones en dos máquinas. La v1 dejó lista la base segura (canal, herramientas y botón de aprobación); la v2 movió la **detección** de las reglas fijas al modelo, que es lo que pide el enunciado.

```mermaid
timeline
    title SecOps AI · desarrollo por días de trabajo
    section v1 · VM del PC (Vagrant, 3B)
        Día 1 : VM Ubuntu 24.04 con Vagrant : Ollama + qwen2.5 3B
        Día 2 : OpenClaw + canal Discord : Hipervisor de Windows desactivado, generación de 4,1 a 13,3 tok/s
        Día 3 : /audit_network con command dispatch : herramientas secops-* de solo lectura
        Día 4 : Botón de aprobación en Discord : FTP anónimo de prueba : log de acciones
        Día 5 : Prompt corto, auditoría de 40 a 26 s : /secops_fix puerto N (catálogo dinámico cerrado) : 7B en el PC descartado por RAM
    section v2 · VM de la universidad (7B)
        Día 5 : Primera instalación desde cero (falla la fase 3)
        Día 6 : El modelo detecta solo con nmap : el código verifica cada cita
        Día 7 : Instalación desde cero 19/19 pasos OK : 7B detecta FTP anónimo 3/3 : Demo por Discord con botones
```

## v1 → v2 en una tabla

| | v1 (PC) | v2 (universidad) |
|---|---|---|
| Máquina | VM VirtualBox + Vagrant: 6 vCPU con AVX2, 7,8 GiB | VM del datacenter: 8 vCPU sin AVX2, 58 GiB |
| Modelo | qwen2.5:3b | qwen2.5:7b-instruct-q4_K_M |
| Quién detecta | Reglas fijas en bash; el modelo solo explica | **El modelo**, a partir de la salida de nmap; las reglas quedan como referencia |
| Control de alucinaciones | Filtro de viñetas (el 3B entraba en bucle) | JSON con esquema + cita literal verificada en nmap |
| Auditoría | 26 s (en caliente) | ~2 min con caché, ~4 min en frío |
| Instalación | Vagrantfile + scripts | Un instalador por fases (`secops-u.sh`), probado desde cero |

## Decisiones clave (con el dato que las justificó)

1. **Discord en lugar de Telegram.** Telegram cobraba el SMS de registro; OpenClaw ofrece los mismos botones de aprobación en Discord.
2. **Command dispatch.** La documentación de OpenClaw advierte que los modelos de menos de 7B fallan más al llamar herramientas; con *command dispatch* el comando llama a la tool directamente y el modelo no decide qué se ejecuta.
3. **7B descartado en el PC.** Con el agente arrancado quedaban **345 MiB libres y 688 MiB de swap** en la VM de 7,8 GiB (ver [reporte](../reporte/metricas-3b-vs-7b.ipynb)).
4. **El 3B no sirve como detector.** Sin las reglas, omitió el FTP anónimo en **2 de 3** pruebas en el PC; en la universidad lo vio pero sin citar la evidencia.
5. **7B en la universidad.** Detectó el FTP anónimo como **CRÍTICO en 3/3** y además CUPS y un HTTP que no estaban en ninguna regla, **sin alucinaciones**.
6. **El modelo no decide la exposición.** Marcó ALTO un servicio que solo escucha en 127.0.0.1; desde entonces el código calcula la exposición y el estado de UFW (MITIGADO).

## Problemas encontrados y cómo se resolvieron

| Síntoma | Causa | Solución |
|---|---|---|
| Turnos del agente de más de 8 min y VM colgada | VirtualBox corría sobre el hipervisor de Windows (modo NEM) | Hipervisor desactivado → AMD-V: generación de 4,1 a 13,3 tok/s y turno en frío de 2 min 38 s |
| `ufw` fallaba al ejecutarlo con sudo desde el agente | El PATH del gateway no incluye `/usr/sbin` | PATH fijo en cada script `secops-*` |
| El plugin no se instalaba en la universidad | OpenClaw 2026.11.10 exige `--accept-capabilities` | Flag añadido y gateway arrancado antes del `config patch` |
| El bot no respondía en la universidad | El canal Discord es un plugin aparte | `openclaw plugins install npm:@openclaw/discord` |
| “La aplicación no ha respondido” en Discord | Los comandos elegidos del menú APP no llegan al gateway | Escribir los comandos como texto; comandos nativos desactivados |
| El 7B volvía a marcar el FTP tras cerrarlo | El modelo no veía el firewall | La auditoría consulta UFW: lo bloqueado sale MITIGADO |
