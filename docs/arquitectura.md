# Arquitectura de SecOps AI

Todo corre en **una sola máquina Ubuntu**: el modelo, el agente y las herramientas. Hacia afuera solo sale la conexión del bot a Discord; ningún servicio del agente escucha en la red.

## 1. Componentes

```mermaid
flowchart TB
    U(["👤 Administrador<br/>(único usuario autorizado)"]) -- "/audit_network<br/>/secops_fix puerto N" --> D["Discord<br/>servidor privado"]
    D <--> GW

    subgraph VM["Máquina Ubuntu (laboratorio)"]
        GW["OpenClaw gateway<br/>127.0.0.1:18789"]
        SK["Skills<br/>audit-network · secops-fix<br/>(command dispatch)"]
        PL["Plugin secops-audit<br/>tools: secops_audit · secops_fix"]
        GW --> SK --> PL

        subgraph RO["Solo lectura · /usr/local/bin"]
            AU["secops-audit"]
            T1["secops-nmap"]
            T2["secops-ufw"]
            T3["secops-iptables"]
            T4["secops-authlog"]
        end
        PL -- "lectura" --> AU
        AU --> T1 & T2 & T3 & T4

        OL["Ollama 127.0.0.1:11434<br/>qwen2.5:7b-instruct-q4_K_M"]
        AU -- "salida de nmap filtrada<br/>→ JSON de hallazgos" --> OL

        subgraph RW["Escritura · /usr/local/lib/secops (root vía sudo)"]
            GH["secops-guardar-hallazgos<br/>→ hallazgos.json"]
            AP["secops-aplicar<br/>catálogo cerrado"]
        end
        AU -- "hallazgos verificados" --> GH
        PL -- "solo tras «Permitir una vez»" --> AP
        AP --> FW[("UFW")]
        AP --> LOG[("/var/log/<br/>secops-acciones.log")]

        SV["Servicios de prueba<br/>FTP anónimo :21 · CUPS :631 · HTTP :8080"]
        T1 -. "escanea" .-> SV
    end
```

| Pieza | Qué es | Por qué así |
|---|---|---|
| **Ollama + Qwen2.5 7B Q4_K_M** | Servidor de inferencia local; modelo cuantizado a 4 bits (~4,7 GB de pesos) | Los datos de seguridad no salen de la máquina |
| **OpenClaw** | Framework de agentes en Node.js: canal Discord, skills, plugins y aprobaciones | Trae canal, botones y allowlist de comandos |
| **Skills con *command dispatch*** | `/audit_network` y `/secops_fix` llaman a la tool directamente | El modelo no elige qué ejecutar: no se le puede engañar para ejecutar otra cosa |
| **`secops-*` (bin)** | Envoltorios de nmap, `ufw status`, `iptables -L` y `auth.log` con PATH y argumentos fijos | Únicos comandos que permite la allowlist del agente |
| **`secops-aplicar` (lib)** | Único programa que escribe en el firewall | Fuera de la allowlist; solo lo llama el plugin tras el botón |

## 2. `/audit_network`: el modelo detecta, el código verifica

```mermaid
sequenceDiagram
    autonumber
    actor A as Administrador
    participant D as Discord
    participant G as OpenClaw + plugin
    participant S as secops-audit
    participant N as nmap / ufw / iptables
    participant L as Ollama (7B)
    participant H as hallazgos.json (root)

    A->>D: /audit_network
    D->>G: mensaje (solo del usuario y servidor autorizados)
    G->>S: tool secops_audit (sin pasar por el modelo)
    S->>N: lecturas con sudo y argumentos exactos
    N-->>S: puertos, versiones, ftp-anon, estado de UFW
    S->>L: tabla de puertos filtrada (sin las reglas fijas)
    L-->>S: JSON {puerto, servicio, nivel, evidencia, motivo}
    Note over S: Verificación determinista:<br/>¿puerto abierto en nmap?<br/>¿la cita existe literalmente?<br/>¿expuesto o solo 127.0.0.1?<br/>¿UFW ya lo bloquea? → MITIGADO
    S->>H: hallazgos mitigables (válidos 15 min)
    S-->>G: informe + /secops_fix sugeridos
    G-->>D: informe
    D-->>A: hallazgos, reglas de referencia y propuestas
```

## 3. `/secops_fix puerto N`: nada se escribe sin el botón

```mermaid
sequenceDiagram
    autonumber
    actor A as Administrador
    participant D as Discord
    participant P as Plugin (secops_fix)
    participant X as secops-aplicar (root)
    participant F as UFW
    participant Lg as Log de acciones

    A->>D: /secops_fix puerto 21
    D->>P: comando (command dispatch)
    P->>X: validar 21
    Note over X: entero · ≠ 22 · está en hallazgos.json<br/>(root, ≤ 15 min, CRÍTICO/ALTO/MEDIO expuesto)
    alt no válido (p. ej. 22 o 9999)
        X->>Lg: rechazado
        X-->>P: motivo
        P-->>D: ❌ rechazado (sin tarjeta)
    else válido
        P->>D: tarjeta «Permitir una vez / Denegar» (caduca en 2 min)
        A->>D: pulsa un botón (solo su ID puede)
        D-->>P: decisión de ESA solicitud
        alt allow-once
            P->>X: aplicar 21 + id de aprobación
            Note over X: vuelve a validar (puede haber cambiado algo)
            X->>F: ufw allow 22/tcp · default deny · deny 21/tcp · enable
            X->>Lg: aplicado (fecha, acción, id, decisión)
            P-->>D: ✅ comandos ejecutados y estado de UFW
        else deny / timeout
            P->>X: registrar decisión
            X->>Lg: no aplicado
            P-->>D: no se aplicó
        end
    end
```

## 4. Controles de seguridad

```mermaid
mindmap
  root((SecOps AI<br/>seguro por diseño))
    Lectura
      Allowlist de exec: solo secops-*
      PATH y argumentos fijos
      nmap solo a 127.0.0.1 y 192.168.56.10
      sudoers con comandos exactos
    Modelo
      No elige herramientas: command dispatch
      Salida JSON con esquema
      Cita literal verificada en nmap
      Puerto inexistente → descartado
    Escritura
      Catálogo cerrado: puerto N, restaurar…
      Nunca el puerto 22
      Solo hallazgos de los últimos 15 min
      Revalidación antes de aplicar
      execFile sin shell
    Humano
      Botón Permitir una vez
      Un solo aprobador por ID
      Caduca en 2 minutos
    Trazabilidad
      Log de cada decisión
      Informe completo por auditoría
    Red
      Ollama y gateway en 127.0.0.1
      Servicios de prueba en interfaz virtual
      Token en .env con permisos 600
```

## 5. Estados del firewall durante la demo

```mermaid
stateDiagram-v2
    [*] --> Abierto: estado inicial
    Abierto: UFW inactivo<br/>21, 631 y 8080 alcanzables
    Protegido: UFW activo<br/>allow 22 · deny entrante · deny N
    Abierto --> Abierto: /secops_fix … → Denegar / caduca
    Abierto --> Protegido: /secops_fix puerto N → Permitir una vez
    Protegido --> Protegido: /audit_network → todo MITIGADO, sin propuestas
    Protegido --> Abierto: /secops_fix restaurar → Permitir (ufw --force reset)
```

## 6. Puertos y exposición

| Puerto | Servicio | Escucha en | Papel |
|---|---|---|---|
| 11434 | Ollama | 127.0.0.1 | Inferencia del modelo |
| 18789 | OpenClaw gateway | 127.0.0.1 | Agente y panel |
| 22 | SSH | (configuración del sistema) | Administración: `/secops_fix` nunca lo cierra |
| 21 | vsftpd con acceso anónimo | 192.168.56.10 (interfaz virtual `secops0`) | Servicio vulnerable de prueba |
| 631 | CUPS (IPP) | 127.0.0.1 y 192.168.56.10 | Servicio no previsto en las reglas |
| 8080 | HTTP de Python (carpeta vacía) | 192.168.56.10 | Servicio no previsto en las reglas |

La interfaz `secops0` (tipo *dummy*, 192.168.56.10/32) existe solo dentro de la máquina: simula una red expuesta sin publicar nada en la red real del laboratorio.
