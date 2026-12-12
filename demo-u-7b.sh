#!/usr/bin/env bash
# SecOps AI — prepara la VM de la universidad para la DEMO por Discord con el 7B (v2: el LLM detecta).
# Requisitos: 'bash secops-u.sh todo' ya salio OK (OpenClaw + plugin + secops-* + 7B descargado)
#             y DISCORD_BOT_TOKEN pegado POR TI en ~/.openclaw/.env  (nano ~/.openclaw/.env)
# IMPORTANTE: un solo gateway por bot. La VM del PC debe estar apagada (o su gateway parado).
#
# Uso (en ~/secops-u, con tu usuario):
#   bash demo-u-7b.sh            # prepara todo y calienta el 7B (~5-8 min; corre en tmux "secops-demo")
#   bash demo-u-7b.sh parar      # desconecta el bot de esta VM (para pasar a la VM del PC)
#   bash demo-u-7b.sh limpiar    # al terminar: quita sudoers, FTP y HTTP de prueba
set -uo pipefail
export PATH="$HOME/.npm-global/bin:$PATH"
BASE="$(cd "$(dirname "$0")" && pwd)"
CFG="$HOME/.openclaw/openclaw.json"; ENV="$HOME/.openclaw/.env"
PATCH="$BASE/openclaw/discord.patch.json5"
M7=qwen2.5:7b-instruct-q4_K_M
SUDOERS=/etc/sudoers.d/secops-u
U=$(id -un)

paso()  { echo; echo "== $* ($(date +%T))"; }
fallo() { echo "ERROR: $*" >&2; exit 1; }
esperar_gateway() {
  for i in $(seq 1 60); do ss -tln | grep -q '127.0.0.1:18789 ' && { sleep 15; return 0; }; sleep 3; done
  fallo "el gateway no escucha en 127.0.0.1:18789 tras 3 min (mira: journalctl --user -u openclaw-gateway -n 50)"
}
reintentar() { for i in 1 2 3; do "$@" && return 0; echo "fallo (intento $i/3); reintento en 20 s"; sleep 20; done; return 1; }

case "${1:-}" in
  parar)
    systemctl --user stop openclaw-gateway; systemctl --user is-active openclaw-gateway
    echo "Bot desconectado de la VM de la universidad. Ya puedes arrancar el gateway del PC."; exit 0 ;;
  limpiar)
    sudo rm -f "$SUDOERS"; sudo systemctl disable --now vsftpd
    [ -f /tmp/secops-http.pid ] && kill "$(cat /tmp/secops-http.pid)" 2>/dev/null; rm -f /tmp/secops-http.pid
    ls "$SUDOERS" 2>/dev/null || echo "sudoers de la demo quitado"; systemctl is-active vsftpd; exit 0 ;;
  "") ;;
  *) sed -n '2,12p' "$0"; exit 2 ;;
esac

# AnyDesk corta a los ~5 min: todo corre dentro de tmux
if [ -z "${TMUX:-}" ]; then
  exec tmux new -A -s secops-demo "bash '$0'; echo; read -rp 'Pulsa Enter para cerrar. '"
fi

paso "0. Comprobaciones"
[ "$(id -u)" -ne 0 ] || fallo "ejecutalo con tu usuario (sin sudo delante)"
command -v openclaw >/dev/null || fallo "openclaw no esta instalado en ~/.npm-global/bin"
[ -f "$PATCH" ] || fallo "falta $PATCH (deja este script dentro de ~/secops-u)"
[ -x /usr/local/bin/secops-audit ] || fallo "faltan las herramientas secops-* (repite: bash secops-u.sh 4)"
ollama list | awk 'NR>1{print $1}' | grep -qxF "$M7" || fallo "el 7B no esta descargado (ollama pull $M7)"
grep -qE '^DISCORD_BOT_TOKEN=.{50,}' "$ENV" 2>/dev/null ||
  fallo "falta DISCORD_BOT_TOKEN en $ENV. Pegalo tu: nano $ENV  ->  DISCORD_BOT_TOKEN=...  y repite"
chmod 600 "$ENV"
echo "Te pido la contrasena de sudo una vez:"; sudo -v || exit 1

paso "1. sudoers minimo: el gateway no tiene terminal y no puede pedir contrasena"
# Solo los 4 comandos de LECTURA que ya usan secops-*, con los argumentos EXACTOS (nada de escritura).
P=$(sed -n 's/^PUERTOS="\(.*\)"$/\1/p' /usr/local/bin/secops-nmap)
[[ "$P" =~ ^[0-9,-]+$ ]] || fallo "no pude leer PUERTOS de /usr/local/bin/secops-nmap"
[[ "$U" =~ ^[a-z_][a-z0-9_-]*$ ]] || fallo "usuario raro: $U"
TMP=$(mktemp)
{
  echo "# SecOps AI, demo en la VM de la universidad: solo lectura y argumentos exactos. Quitar: sudo rm $SUDOERS"
  echo "$U ALL=(root) NOPASSWD: /usr/bin/nmap -sS -sV --version-light -T4 -n --open -p ${P//,/\\,} --script ftp-anon 127.0.0.1, /usr/sbin/ufw status verbose, /usr/sbin/iptables -L -n -v --line-numbers, /usr/bin/cat /var/log/auth.log"
} > "$TMP"
cat "$TMP"
sudo visudo -cf "$TMP" || { rm -f "$TMP"; fallo "sudoers con error de sintaxis: no se instala"; }
sudo install -m 440 -o root -g root "$TMP" "$SUDOERS"; rm -f "$TMP"

paso "2. FTP anonimo de prueba (SOLO 127.0.0.1)"
grep -q '^listen_address=127.0.0.1$' /etc/vsftpd.conf || fallo "vsftpd.conf no esta limitado a 127.0.0.1"
sudo systemctl enable --now vsftpd; sleep 1
S=$(sudo ss -tlnp | awk '$4 ~ /:21$/ {print $4}')
[ "$S" = 127.0.0.1:21 ] || { sudo systemctl disable --now vsftpd; fallo "vsftpd escucha en '$S': se apaga por seguridad"; }
echo "FTP en $S"

paso "3. HTTP de control en 127.0.0.1:8080 (no esta en ninguna regla fija)"
if ! ss -tln | grep -q '127.0.0.1:8080 '; then
  mkdir -p /tmp/secops-http-vacio
  (cd /tmp/secops-http-vacio && setsid nohup python3 -m http.server 8080 --bind 127.0.0.1 >/tmp/secops-http.log 2>&1 & echo $! > /tmp/secops-http.pid)
  sleep 2
fi
ss -tln | awk '$4 ~ /:8080$/ {print "HTTP en " $4}'

paso "4. Gateway arriba"
systemctl --user start openclaw-gateway; esperar_gateway

paso "5. Modelo del agente y de /audit_network -> $M7"
if jq -e --arg m "$M7" '[.models.providers.ollama.models[].id] | index($m)' "$CFG" >/dev/null; then
  echo "el 7B ya esta en models.providers.ollama.models"
else
  ANT=$(jq -r '.models.providers.ollama.models[0].id' "$CFG")
  reintentar openclaw config set 'models.providers.ollama.models[0].id' "\"$M7\"" --strict-json --expect-current-json "\"$ANT\"" || fallo "config set id"
  reintentar openclaw config set 'models.providers.ollama.models[0].name' "\"$M7\"" --strict-json || fallo "config set name"
fi
reintentar openclaw models set "ollama/$M7" || fallo "openclaw models set"
echo "Deteccion de secops-audit: $(cat /usr/local/lib/secops/deteccion 2>/dev/null || echo reglas)"

paso "6. Canal Discord (allowlist: tu servidor y tu usuario)"
set -a; source "$ENV"; set +a   # solo para validar el SecretRef; no se imprime
openclaw plugins list 2>/dev/null | grep -qi discord ||
  reintentar openclaw plugins install npm:@openclaw/discord --accept-capabilities || fallo "no pude instalar el plugin de Discord"
reintentar openclaw config patch --file "$PATCH" || fallo "config patch de Discord"
for m in $(ollama ps | awk 'NR>1{print $1}'); do ollama stop "$m"; echo "ollama stop $m"; done
openclaw gateway restart || echo "AVISO: el reinicio no respondio a tiempo; sigo esperando el puerto"
esperar_gateway

paso "7. Prueba SIN contrasena (como lo hara el gateway desde Discord)"
sudo -k
sudo -n /usr/sbin/ufw status verbose >/dev/null && echo "OK ufw" || fallo "sudo -n ufw no funciona"
sudo -n /usr/sbin/iptables -L -n -v --line-numbers >/dev/null && echo "OK iptables" || fallo "sudo -n iptables"
sudo -n /usr/bin/cat /var/log/auth.log >/dev/null && echo "OK auth.log" || fallo "sudo -n cat auth.log"
secops-nmap | grep -E '^[0-9]+/tcp +open' || fallo "secops-nmap sin puertos (sudo -n nmap fallo?)"

paso "8. Calentamiento: /audit_network por CLI con el 7B (en frio ~4 min)"
T0=$(date +%s)
secops-audit > /tmp/demo-calentamiento.txt 2>&1
echo "duracion: $(( $(date +%s) - T0 )) s"
grep -E '^\*\*|^- ' /tmp/demo-calentamiento.txt | head -25

paso "9. Estado final"
openclaw channels status 2>&1 | head -20
ollama ps; free -m | head -2
echo
echo "== LISTO. En Discord (canal de SecOps Lab) escribe: /audit_network  (con cache ~2 min) =="
echo "Plan B: /audit_network rapido (sin LLM)  |  informe del calentamiento: /tmp/demo-calentamiento.txt"
