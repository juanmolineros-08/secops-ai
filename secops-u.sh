#!/usr/bin/env bash
# SecOps AI — prueba de instalacion POR FASES en la VM de la universidad (Ubuntu 22.04, sin Vagrant).
# Objetivo: validar que el proyecto se instala desde cero y medir y comparar qwen2.5:3b y qwen2.5:7b sin AVX2.
#
# AUTOMATICO (recomendado): un solo comando; pide la contrasena de sudo UNA vez y hace todo solo.
#   bash secops-u.sh todo            # fases 1-4 + resumen + paquete de evidencias (3B y 7B)
#   bash secops-u.sh todo --solo-3b  # igual, pero sin el 7B (mas rapido)
#   bash secops-u.sh todo --desde 3  # empieza en la fase 3 (las fases 1-2 ya salieron bien)
#   Corre dentro de tmux (sesion "secops-instalar"): si AnyDesk se corta, se sigue instalando.
#   Para volver a verla:  tmux attach -t secops-instalar
#
# MANUAL (por fases, para repetir una que fallo; dentro de tmux):
#   bash secops-u.sh 1             # comprobar entorno + paquetes base de apt
#   bash secops-u.sh 2             # Ollama + modelo(s) + prueba de velocidad
#   bash secops-u.sh 3             # Node 24 + OpenClaw 2026.11.10 + onboarding con Ollama local (SIN Discord)
#   bash secops-u.sh 4             # vsftpd anonimo SOLO en 127.0.0.1 + secops-* + /audit_network por CLI
#   bash secops-u.sh recoger       # empaqueta las evidencias (sin secretos) para traerlas al PC por AnyDesk
#   bash secops-u.sh limpiar-ftp   # detiene y desactiva vsftpd al terminar
#   (CON_7B=0 bash secops-u.sh 2  -> sin el 7B en la fase 2; igual en la 4)
#   (SIMULAR=1 ... -> no ejecuta nada: solo muestra lo que haria; sirve para probar el script)
#
# Reglas: solo se escanea 127.0.0.1 (nunca la LAN del laboratorio); vsftpd solo escucha en 127.0.0.1;
# no se toca UFW ni sudoers; no hay Discord ni acciones de escritura (/secops_fix) en esta prueba.
# Cada paso deja evidencia en ./evidencias/NN-nombre.txt (fecha, comandos exactos y salida).
set -uo pipefail
BASE="$(cd "$(dirname "$0")" && pwd)"; cd "$BASE"
EV="$BASE/evidencias"; mkdir -p "$EV"
export NTH; NTH=$(nproc)                       # hilos de llama.cpp = vCPU de esta VM
export PATH="$HOME/.npm-global/bin:$PATH"
M3=qwen2.5:3b; M7=qwen2.5:7b-instruct-q4_K_M
export CON_7B="${CON_7B:-1}"                   # 1 = 3B y 7B (por defecto); 0 = solo 3B (--solo-3b)
export SIMULAR="${SIMULAR:-0}"                 # 1 = no ejecuta, solo muestra los comandos
OC_VERSION=2026.11.10                          # misma version que en el PC (reproducibilidad)

# ev NN-nombre funcion: guarda fecha + cuerpo de la funcion (comandos exactos) + salida.
# Las cadenas largas tipo token/hash (>=32 caracteres) se tachan por si alguna salida mostrara un secreto,
# y la ruta del home (contiene el nombre de usuario) se escribe como ~. Devuelve el codigo de salida de la funcion.
ev() {
  local n="$1" f="$2" r
  {
    echo "# $(date '+%F %T %z') | VM de la universidad | bash secops-u.sh -> $f"
    declare -f "$f" | sed '1,2d;$d'
    echo "# --- salida ---"
    if [ "$SIMULAR" = 1 ]; then   # SIMULAR_FALLO=<funcion> simula que ese paso falla (prueba del script)
      echo "(SIMULAR=1: no se ejecuta)"; r=0; [ "$f" = "${SIMULAR_FALLO:-}" ] && r=1
    else "$f" 2>&1; r=$?; fi
    echo "# exit=$r"; echo "$r" > "$EV/.rc"
  } | sed -E -e "s#$HOME#~#g" -e 's/[A-Za-z0-9_+=-]{32,}/[TACHADO]/g' | tee "$EV/$n.txt"
  r=$(cat "$EV/.rc"); rm -f "$EV/.rc"; return "$r"
}

# ---------------- Fase 1: entorno ----------------
f1_sistema() {
  lsb_release -ds; uname -r
  echo "vCPU: $(nproc)"; lscpu | grep -E 'Model name|Hypervisor vendor|Virtualization'
  echo "Flags SIMD/virtualizacion presentes:"; grep -o -w -E 'avx|avx2|avx512f|fma|vmx|svm' /proc/cpuinfo | sort | uniq -c
  free -h; df -h /
}
f1_internet() {
  for u in https://ollama.com https://nodejs.org/dist/ https://registry.npmjs.org/; do
    if wget -q --spider --timeout=20 "$u"; then echo "OK    $u"; else echo "FALLA $u"; fi
  done
}
f1_apt() {
  sudo apt-get update -y >/dev/null
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y curl ca-certificates zstd nmap jq tmux ufw
  dpkg-query -W -f='${Package} ${Version}\n' curl nmap jq tmux ufw
  echo "UFW (solo se lee, no se cambia):"; sudo ufw status
}
f1_sockets() { sudo ss -tlnp | awk '{print $4, $6}' | sed -E 's/,pid=[0-9]+,fd=[0-9]+//g'; }

# ---------------- Fase 2: Ollama + modelos ----------------
f2_ollama() {
  command -v ollama >/dev/null || curl -fsSL https://ollama.com/install.sh | sh   # instalador oficial
  sudo mkdir -p /etc/systemd/system/ollama.service.d
  printf '[Service]\nNice=10\nEnvironment=OLLAMA_KEEP_ALIVE=-1\n' | sudo tee /etc/systemd/system/ollama.service.d/cpu.conf
  sudo systemctl daemon-reload; sudo systemctl enable ollama; sudo systemctl restart ollama
  for i in $(seq 1 30); do curl -fs http://127.0.0.1:11434/api/version && break; sleep 2; done; echo
  ollama --version
  echo "Socket de Ollama (debe ser 127.0.0.1:11434, no expuesto a la LAN):"; sudo ss -tlnp | grep ':11434 ' | awk '{print $4}'
}
f2_pull() {   # sin barra de progreso (se ve en tmux con 'ollama list' al final)
  fallo=0; MODELOS=("$M3"); [ "$CON_7B" = 1 ] && MODELOS+=("$M7")
  for m in "${MODELOS[@]}"; do
    t=$(date +%s); ollama pull "$m" >/dev/null 2>&1; rc=$?; [ $rc -eq 0 ] || fallo=1
    echo "pull $m: exit=$rc en $(( $(date +%s) - t )) s"
  done
  ollama list; return $fallo
}
f2_prueba3b() { bash scripts/prueba-modelo.sh "$M3"; }
f2_prueba7b() { bash scripts/prueba-modelo.sh "$M7"; }

# ---------------- Fase 3: Node + OpenClaw (sin Discord) ----------------
f3_node() {
  if ! node -v 2>/dev/null | grep -q '^v24\.'; then
    BASE_N=https://nodejs.org/dist/latest-v24.x; TMP=$(mktemp -d)
    curl -fsSL "$BASE_N/SHASUMS256.txt" -o "$TMP/SHASUMS256.txt"
    ARCHIVO=$(grep -oE 'node-v24\.[0-9.]+-linux-x64\.tar\.xz' "$TMP/SHASUMS256.txt" | head -1)
    curl -fsSL "$BASE_N/$ARCHIVO" -o "$TMP/$ARCHIVO"
    (cd "$TMP" && grep " $ARCHIVO\$" SHASUMS256.txt | sha256sum -c -) || { echo "SHA256 no coincide"; return 1; }
    sudo rm -rf /opt/node && sudo mkdir -p /opt/node
    sudo tar -xJf "$TMP/$ARCHIVO" -C /opt/node --strip-components=1
    sudo ln -sf /opt/node/bin/node /opt/node/bin/npm /opt/node/bin/npx /usr/local/bin/
    rm -rf "$TMP"
  fi
  node -v; npm -v
}
f3_openclaw() {
  mkdir -p "$HOME/.npm-global"; npm config set prefix "$HOME/.npm-global"
  LINEA='export PATH="$HOME/.npm-global/bin:$PATH"'
  grep -qxF "$LINEA" "$HOME/.profile" || echo "$LINEA" >> "$HOME/.profile"
  if ! openclaw --version 2>/dev/null | grep -q "$OC_VERSION"; then
    if npm install --help 2>/dev/null | grep -q -- '--allow-scripts'; then
      npm install -g "openclaw@$OC_VERSION" --allow-scripts=openclaw
    else
      npm install -g "openclaw@$OC_VERSION"
    fi
  fi
  openclaw --version
}
f3_onboard() {   # opciones verificadas en docs/providers/ollama/setup.md y 'openclaw onboard --help' (2026.11.10)
  if [ ! -f "$HOME/.openclaw/openclaw.json" ]; then
    openclaw onboard --non-interactive --accept-risk --skip-health \
      --auth-choice ollama --custom-base-url "http://127.0.0.1:11434" --custom-model-id "$M3" \
      --gateway-bind loopback --gateway-auth token --install-daemon --skip-channels \
      --suppress-gateway-token-output
  else
    echo "openclaw.json ya existe: no se repite el onboarding"
  fi
  sudo loginctl enable-linger "$(id -un)"     # el gateway sigue vivo al cerrar la sesion (docs/gateway/index.md)
}
# Espera a que el gateway escuche en 127.0.0.1:18789 (arranque ~60 s; en la U puede tardar mas)
esperar_gateway() {
  for i in $(seq 1 60); do ss -tln | grep -q '127.0.0.1:18789 ' && { sleep 15; echo "gateway escuchando (${i}x3 s + 15 s)"; return 0; }; sleep 3; done
  echo "ERROR: el gateway no escucha en 127.0.0.1:18789 tras 3 min"; return 1
}
# Reintenta un comando de OpenClaw que necesita el gateway (ECONNREFUSED mientras el gateway arranca)
reintentar() { for i in 1 2 3; do "$@" && return 0; echo "fallo (intento $i/3); reintento en 20 s"; sleep 20; done; return 1; }
f3_config() {   # = configurar-openclaw.sh + instalar-auditoria.sh (parte OpenClaw) del PC
  # El plugin exige --accept-capabilities y config patch necesita el gateway respondiendo:
  # gateway arriba antes, reintentos y cada paso comprobado.
  WS="$HOME/.openclaw/workspace"; mkdir -p "$WS/skills"
  cp openclaw/workspace/*.md "$WS/"; cp -r openclaw/workspace/skills/. "$WS/skills/"; rm -f "$WS/BOOTSTRAP.md"
  systemctl --user restart openclaw-gateway; esperar_gateway || return 1
  SRC="$HOME/.secops-plugin-src/secops-audit"; rm -rf "$SRC"; mkdir -p "$SRC"
  cp openclaw/plugins/secops-audit/* "$SRC/"; chmod 755 "$HOME/.secops-plugin-src" "$SRC"; chmod 644 "$SRC"/*
  openclaw plugins install "$SRC" --force --accept-capabilities || return 1
  openclaw plugins enable secops-audit || true
  reintentar openclaw config patch --file openclaw/config.patch.json5 || return 1
  # num_thread en TODOS los modelos (antes solo quedaba en models[0], que era el 7B)
  N=$(jq '.models.providers.ollama.models | length' "$HOME/.openclaw/openclaw.json")
  for i in $(seq 0 $((N - 1))); do
    reintentar openclaw config set "models.providers.ollama.models[$i].params" "{\"num_thread\":$NTH}" --strict-json || return 1
  done
  openclaw approvals allowlist add "/usr/local/bin/secops-*" --agent main || true
  openclaw automations list --json 2>/dev/null | jq -r '(.jobs // .automations // .)[] | select(.enabled) | .id' |
    while read -r ID; do openclaw automations disable "$ID"; done
  touch "$HOME/.openclaw/.env"; chmod 600 "$HOME/.openclaw/.env"
  openclaw gateway restart; esperar_gateway || return 1
  systemctl --user is-active openclaw-gateway
  echo "Socket del gateway (debe ser 127.0.0.1:18789):"; sudo ss -tlnp | grep ':18789 ' | awk '{print $4}'
  python3 - <<'EOF'
import json, os
c = json.load(open(os.path.expanduser("~/.openclaw/openclaw.json")))
p = c.get("models", {}).get("providers", {}).get("ollama", {})
print("modelo:", c.get("agents", {}).get("defaults", {}).get("model"), "| baseUrl:", p.get("baseUrl"), "| api:", p.get("api"))
for m in p.get("models", []):
    print("  ", m.get("id"), "| contextWindow:", m.get("contextWindow"), "| contextTokens:", m.get("contextTokens"), "| params:", m.get("params"))
print("gateway.bind:", c.get("gateway", {}).get("bind"), "| tools.profile:", c.get("tools", {}).get("profile"))
EOF
  echo "Plugins:"; openclaw plugins list 2>&1 | head -40
  openclaw plugins list 2>/dev/null | grep -qi secops || { echo "ERROR: el plugin secops-audit no aparece en la lista"; return 1; }
  jq -e '.tools.profile == "minimal"' "$HOME/.openclaw/openclaw.json" >/dev/null || { echo "ERROR: el parche de configuracion no se aplico (tools.profile)"; return 1; }
  echo "OK: plugin instalado y parche aplicado"
}
f3_agente() {   # un turno del agente por CLI (prompt de OpenClaw ~3.400 tokens: en esta CPU puede tardar varios minutos)
  t=$(date +%s)
  openclaw agent --agent main --session-id prueba-u -m "Responde solo con la palabra OK."
  echo "duracion del turno (s): $(( $(date +%s) - t ))"
}

# ---------------- Fase 4: servicio vulnerable (solo loopback) + auditoria ----------------
f4_ftp() {
  CONF=/etc/vsftpd.conf
  command -v vsftpd >/dev/null || sudo DEBIAN_FRONTEND=noninteractive apt-get install -y vsftpd
  sudo cp -n "$CONF" "$CONF.orig"
  opt() { if sudo grep -qE "^#?$1=" "$CONF"; then sudo sed -i -E "s|^#?$1=.*|$1=$2|" "$CONF"; else echo "$1=$2" | sudo tee -a "$CONF" >/dev/null; fi; }
  opt listen YES; opt listen_ipv6 NO; opt listen_address 127.0.0.1      # SOLO loopback
  opt anonymous_enable YES; opt local_enable NO; opt write_enable NO; opt anon_upload_enable NO
  sudo systemctl restart vsftpd; sleep 1
  grep -E '^(listen|listen_ipv6|listen_address|anonymous_enable|local_enable|write_enable|anon_upload_enable)=' "$CONF"
  S=$(sudo ss -tlnp | awk '$4 ~ /:21$/ {print $4}'); echo "Sockets en el puerto 21: ${S:-ninguno}"
  if [ "$S" != "127.0.0.1:21" ]; then
    echo "ERROR: vsftpd no esta solo en 127.0.0.1 -> se detiene por seguridad"; sudo systemctl disable --now vsftpd; return 1
  fi
}
f4_secops() {
  TMP=$(mktemp)
  for f in secops/bin/secops-*; do sed 's/\r$//' "$f" > "$TMP"; sudo install -m 755 -o root -g root "$TMP" "/usr/local/bin/$(basename "$f")"; done
  sudo install -d -m 755 -o root -g root /usr/local/lib/secops
  sed 's/\r$//' secops/lib/filtrar-llm > "$TMP"; sudo install -m 755 -o root -g root "$TMP" /usr/local/lib/secops/filtrar-llm
  rm -f "$TMP"
  # v2: en la U el LLM DETECTA (las reglas quedan como referencia). En el PC el archivo no existe -> modo reglas.
  echo llm | sudo tee /usr/local/lib/secops/deteccion >/dev/null; sudo chmod 644 /usr/local/lib/secops/deteccion
  ls -l /usr/local/bin/secops-* /usr/local/lib/secops/; echo "Modo de deteccion: $(cat /usr/local/lib/secops/deteccion)"
  echo "Objetivos por defecto de secops-nmap:"; grep -n '^OBJ=' /usr/local/bin/secops-nmap
}
# Servicio que NO esta en ninguna regla fija: servidor HTTP de desarrollo de Python, solo en 127.0.0.1:8080,
# sirviendo una carpeta vacia. Sirve para ver si el modelo detecta algo que nadie le predefinio.
f4_http_on() {
  mkdir -p /tmp/secops-http-vacio
  (cd /tmp/secops-http-vacio && nohup python3 -m http.server 8080 --bind 127.0.0.1 >/tmp/secops-http.log 2>&1 & echo $! > /tmp/secops-http.pid)
  sleep 2; S=$(ss -tln | awk '$4 ~ /:8080$/ {print $4}'); echo "Sockets en 8080: ${S:-ninguno}"
  [ "$S" = "127.0.0.1:8080" ] || { echo "ERROR: el servidor de prueba no esta solo en 127.0.0.1"; f4_http_off; return 1; }
}
f4_http_off() { [ -f /tmp/secops-http.pid ] && kill "$(cat /tmp/secops-http.pid)" 2>/dev/null; rm -f /tmp/secops-http.pid; sleep 1; ss -tln | grep ':8080 ' || echo "8080 cerrado"; }
f4_audit3b() { sudo -v && SECOPS_DETECCION=llm REPETICIONES=3 bash scripts/medir-audit-llm.sh "$M3"; }
f4_audit7b() { sudo -v && SECOPS_DETECCION=llm REPETICIONES=3 bash scripts/medir-audit-llm.sh "$M7"; }

# ---------------- Utilidades ----------------
recoger() {
  if grep -rEl 'DISCORD_BOT_TOKEN=|"token" *: *"[^"$]{16,}' "$EV" >/dev/null 2>&1; then
    echo "Posible secreto en evidencias: revisa antes de copiar"; return 1; fi
  OUT="$HOME/secops-u-evidencias-$(date +%Y%m%d-%H%M).tar.gz"
  tar -czf "$OUT" -C "$BASE" evidencias && echo "Listo: $OUT  (copialo al PC con la transferencia de AnyDesk)"
}

# ---------------- Fases (&& = si un paso falla, la fase se detiene ahi; los pasos se pueden repetir) ----------------
fase1() { ev 01-sistema f1_sistema; ev 02-internet f1_internet; ev 03-apt f1_apt && ev 04-sockets-antes f1_sockets; }
fase2() {
  ev 05-ollama f2_ollama && ev 06-pull f2_pull && ev 07-prueba-3b f2_prueba3b || return 1
  [ "$CON_7B" = 1 ] && { ev 08-prueba-7b f2_prueba7b || return 1; }; return 0
}
fase3() { ev 09-node f3_node && ev 10-openclaw f3_openclaw && ev 11-onboard f3_onboard && ev 12-config f3_config && ev 13-agente f3_agente; }
fase4() {
  local r=0
  ev 14-vsftpd-loopback f4_ftp && ev 15-secops f4_secops && ev 16-http-8080 f4_http_on || r=1
  # 7B primero: es la prueba principal (v2: el LLM detecta)
  [ $r = 0 ] && [ "$CON_7B" = 1 ] && { ev 17-audit-7b f4_audit7b || r=1; }
  [ $r = 0 ] && { ev 18-audit-3b f4_audit3b || r=1; }
  f4_http_off; ev 19-sockets-despues f1_sockets; return $r
}

# ---------------- Modo automatico ----------------
# Fuera de tmux: instala tmux si falta y se relanza dentro de la sesion "secops-instalar".
todo() {
  [ "$(id -u)" -ne 0 ] || { echo "Ejecutalo con tu usuario normal (sin sudo delante)."; exit 1; }
  if [ -z "${TMUX:-}" ]; then
    if ! command -v tmux >/dev/null; then
      echo "Instalando tmux (pide tu contrasena de sudo)..."; sudo apt-get install -y tmux || exit 1
    fi
    exec tmux new -A -s secops-instalar \
      "CON_7B=$CON_7B DESDE=${DESDE:-1} SIMULAR=$SIMULAR SIMULAR_FALLO=${SIMULAR_FALLO:-} bash '$BASE/secops-u.sh' todo-dentro; echo; read -rp 'Pulsa Enter para cerrar esta ventana de tmux. '"
  fi
  todo_dentro
}
# Dentro de tmux: pide la contrasena de sudo una vez y la mantiene viva (sudo -n true cada 50 s) mientras dura
# la instalacion; al terminar (o si falla) se detiene. No cambia sudoers.
todo_dentro() {
  echo "== Instalacion automatica de SecOps AI en la VM de la universidad ($(date '+%F %T')) | 7B: $CON_7B | simulacion: $SIMULAR =="
  echo "Te pido la contrasena de sudo UNA vez; luego puedes dejarlo solo (si AnyDesk se corta, sigue)."
  sudo -v || exit 1
  ( while sleep 50; do sudo -n true 2>/dev/null || exit; done ) & KA=$!   # global: la trampa corre al salir del script
  trap 'kill "$KA" 2>/dev/null' EXIT
  local t0 estado="OK" n
  t0=$(date +%s)
  for n in $(seq "${DESDE:-1}" 4); do
    echo; echo "########## FASE $n ($(date +%T)) ##########"
    if ! "fase$n"; then estado="FALLO en la fase $n"; break; fi
  done
  {
    echo "# $(date '+%F %T %z') | VM de la universidad | resumen de 'bash secops-u.sh todo' (7B: $CON_7B, simulacion: $SIMULAR)"
    echo "Resultado: $estado | duracion total: $(( ($(date +%s) - t0) / 60 )) min"
    echo "Pasos (codigo de salida de cada evidencia):"
    for f in "$EV"/[0-9][0-9]-*.txt; do [ "$(basename "$f")" != 00-resumen.txt ] && [ -e "$f" ] && echo "  $(basename "$f"): $(grep -m1 '^# exit=' "$f" | cut -d= -f2)"; done
  } | tee "$EV/00-resumen.txt"
  recoger
  echo; echo "== $estado =="
  [ "$estado" = OK ] && echo "Siguiente: trae el .tar.gz al PC con AnyDesk. Al terminar las pruebas: bash secops-u.sh limpiar-ftp"
  [ "$estado" = OK ] || echo "Revisa el ultimo .txt de evidencias/, corrige y repite:  bash secops-u.sh todo  (lo ya hecho no se rompe)"
}

case "${1:-}" in
  todo)        shift
               while [ $# -gt 0 ]; do case "$1" in
                 --solo-3b) CON_7B=0 ;;
                 --desde) DESDE="${2:?--desde N}"; shift ;;
                 *) echo "Opcion desconocida: $1"; exit 2 ;; esac; shift; done
               [[ "${DESDE:-1}" =~ ^[1-4]$ ]] || { echo "--desde debe ser 1-4"; exit 2; }
               export DESDE; todo ;;
  todo-dentro) todo_dentro ;;
  1|comprobar) fase1 ;;
  2|ollama)    fase2 ;;
  3|openclaw)  fase3 ;;
  4|auditoria) fase4 ;;
  recoger)     recoger ;;
  limpiar-ftp) sudo systemctl disable --now vsftpd; systemctl is-active vsftpd ;;
  *) sed -n '2,24p' "$0"; exit 2 ;;
esac
