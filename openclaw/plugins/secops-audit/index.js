// Plugin SecOps AI.
//  - secops_audit (LECTURA): /audit_network la invoca con command-dispatch; siempre el mismo script fijo.
//  - secops_fix (ESCRITURA): /secops_fix <accion> con catálogo cerrado. La propia tool pide la
//    aprobación al gateway (plugin.approval.request por la CLI, como cliente operador) y espera la
//    decisión de ESA solicitud (mismo ID). Solo con "allow-once" se aplica; cualquier otra cosa no.
//    Motivo: con command-dispatch no hay ejecución del agente y el hook before_tool_call no puede
//    pedir aprobaciones ("trusted operational run instance required").
import { execFile } from "node:child_process";

const AUDIT = "/usr/local/bin/secops-audit";
const APLICAR = "/usr/local/lib/secops/secops-aplicar"; // fuera de la allowlist de exec
const OPENCLAW = "__HOME__/.npm-global/bin/openclaw"; // credencial: gateway.auth.token de openclaw.json
const CANAL = "__DISCORD_CHANNEL_ID__";                      // canal de SecOps Lab donde sale la tarjeta
const ESPERA_MS = 120_000;                                // tiempo para pulsar el botón
const CATALOGO = {
  prueba: "Prueba del flujo de aprobación (no cambia nada en la VM).",
  "ufw-base": "ufw allow 22/tcp; ufw default deny incoming; ufw --force enable (activa el firewall).",
  ftp: "ufw deny 21/tcp (si UFW está apagado: además allow 22/tcp y enable). Cierra el FTP anónimo.",
  restaurar: "ufw --force reset: borra TODAS las reglas y apaga UFW (vuelve al estado inicial; la VM queda sin firewall).",
};
// "puerto N" = catálogo DINÁMICO pero cerrado: N debe figurar como hallazgo
// mitigable en /var/lib/secops/hallazgos.json (lo valida secops-aplicar, como root, antes y después del botón).
const USO = `/secops_fix ${Object.keys(CATALOGO).join(" | ")} | puerto <N>`;

function run(cmd, args, signal, timeout = 600_000) {
  return new Promise((resolve) => {
    execFile(cmd, args, { timeout, maxBuffer: 1024 * 1024, signal }, (err, stdout, stderr) => {
      resolve({ ok: !err, out: String(stdout).trim(), err: String(stderr || err?.message || "").slice(0, 300) });
    });
  });
}

// Pide aprobación y espera la decisión EN LA MISMA LLAMADA (twoPhase:false + --expect-final).
// tarjeta = {title, description, severity}: textos fijos o datos ya saneados por secops-aplicar.
async function pedirAprobacion(tarjeta, signal) {
  const params = {
    ...tarjeta,
    allowedDecisions: ["allow-once", "deny"],
    timeoutMs: ESPERA_MS,
    twoPhase: false,
    agentId: "main",
    sessionKey: `agent:main:discord:channel:${CANAL}`,
    turnSourceChannel: "discord",
    turnSourceTo: `channel:${CANAL}`,
  };
  const r = await run(OPENCLAW, ["gateway", "call", "plugin.approval.request", "--json", "--expect-final",
    "--timeout", String(ESPERA_MS + 30_000), "--params", JSON.stringify(params)], signal, ESPERA_MS + 45_000);
  let j = null;
  try { j = JSON.parse(r.out); } catch { /* respuesta no JSON = error */ }
  const id = typeof j?.id === "string" && /^plugin:[0-9a-f-]{36}$/.test(j.id) ? j.id : "ninguno";
  // decision null o ausente = expirada / sin ruta de aprobación
  const decision = j && Object.hasOwn(j, "decision")
    ? (j.decision === "allow-once" || j.decision === "deny" ? j.decision : "timeout")
    : "error";
  const resueltoPor = typeof j?.resolvedBy === "string" ? j.resolvedBy : "no-registrado";
  return { id, decision, resueltoPor };
}

// execFile (sin shell): los argumentos nunca se interpretan como comandos. Recorte a 100 caracteres.
const aplicar = (accion, param, ap, signal) =>
  run("sudo", ["-n", APLICAR, accion.slice(0, 100), param.slice(0, 100), ap.id, ap.decision, ap.resueltoPor],
    signal, 120_000);
const SIN_APROBACION = { id: "ninguno", decision: "validar", resueltoPor: "no-aplica" };

function tarjetaFija(accion) {
  return {
    title: `SecOps: aplicar corrección "${accion}"`,
    description: accion === "prueba"
      ? CATALOGO[accion]                                   // no toca el firewall
      : `${CATALOGO[accion]} Afecta al firewall de la VM secops-ai.`,
    severity: accion === "prueba" ? "info" : "warning",
  };
}
// info = "servicio|nivel|texto" devuelto por secops-aplicar (validar), ya saneado allí
function tarjetaPuerto(n, info) {
  const [serv = "-", nivel = "-", texto = ""] = info.split("|");
  return {
    title: `SecOps: cerrar puerto ${n}/tcp (${serv})`,
    description: `ufw deny ${n}/tcp. Hallazgo [${nivel}]: ${texto.slice(0, 200)} ` +
      "Si UFW está apagado, también: allow 22/tcp, default deny incoming y enable (se cierran los demás puertos no permitidos). " +
      "Afecta al firewall de la VM secops-ai.",
    severity: "warning",
  };
}

export default {
  id: "secops-audit",
  name: "SecOps Audit",
  description: "Auditoría de red (lectura) y correcciones de firewall con aprobación (escritura) para SecOps AI.",
  register(api) {
    api.registerTool({
      name: "secops_audit",
      label: "SecOps audit",
      description:
        "Audita la red de esta VM (nmap a 127.0.0.1, ufw status, iptables -L, auth.log) " +
        "y devuelve un informe con hallazgos. Solo lectura. Tarda 1-3 minutos.",
      parameters: {
        type: "object",
        properties: {
          command: { type: "string", description: "Opcional: 'rapido' para omitir el análisis del LLM." },
        },
        additionalProperties: true,
      },
      async execute(_id, params, signal) {
        // Única opción aceptada: "rapido". Cualquier otro texto se ignora.
        const rapido = String(params?.command ?? "").trim().toLowerCase() === "rapido";
        const r = await run(AUDIT, rapido ? ["--sin-llm"] : [], signal);
        const text = r.out || `❌ secops-audit falló: ${r.err}`;
        return { content: [{ type: "text", text }], details: { status: "ok", rapido } };
      },
    });

    api.registerTool({
      name: "secops_fix",
      label: "SecOps fix",
      description:
        "Aplica UNA corrección de firewall del catálogo cerrado (prueba, ufw-base, ftp, restaurar, puerto <N> de la última auditoría). " +
        "Pide aprobación humana con botón en Discord; sin 'Permitir una vez' no hace nada.",
      parameters: {
        type: "object",
        properties: {
          command: { type: "string", description: "Acción: prueba | ufw-base | ftp | restaurar | puerto <N>." },
        },
        additionalProperties: true,
      },
      async execute(_id, params, signal) {
        const partes = String(params?.command ?? "").trim().split(/\s+/);
        const accion = (partes[0] ?? "").toLowerCase();
        const param = partes.length > 1 ? partes.slice(1).join(" ") : "-";
        const responder = (text, status) => ({ content: [{ type: "text", text }], details: { status, accion } });
        let tarjeta;
        if (Object.hasOwn(CATALOGO, accion) && param === "-") {
          tarjeta = tarjetaFija(accion);
        } else {
          // Todo lo demás (puerto N o cualquier texto) lo valida Y REGISTRA secops-aplicar como root.
          const v = await aplicar(accion, param, SIN_APROBACION, signal);
          const m = /^OK\|(.*)$/.exec(v.out);
          if (!v.ok || !m || accion !== "puerto") {
            return responder(`${v.out || "❌ Acción no válida."}\nUso: ${USO}`, "rechazada");
          }
          tarjeta = tarjetaPuerto(param, m[1]);   // param ya validado: entero 1-65535, ≠ 22, en el JSON
        }
        const ap = await pedirAprobacion(tarjeta, signal);
        const r = await aplicar(accion, param, ap, signal); // revalida; con decision != allow-once solo registra
        const text = (r.out || `❌ secops-aplicar falló: ${r.err}`) + `\nAprobación: \`${ap.id}\` → ${ap.decision}`;
        return { content: [{ type: "text", text }], details: { status: ap.decision, accion, aprobacion: ap.id } };
      },
    });
  },
};
