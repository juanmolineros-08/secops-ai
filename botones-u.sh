#!/usr/bin/env bash
# SecOps AI — botones /secops_fix en la VM de la universidad (demo con el 7B).
# Interfaz dummy "secops0" con 192.168.56.10/32 (la IP privada de la VM del PC; no se anuncia a la LAN):
# vsftpd escucha ahi, nmap la escanea y secops-audit la trata como "red" -> propone /secops_fix puerto 21.
# Instala secops-aplicar + secops-guardar-hallazgos, sudoers sin contrasena para ellos y corrige la ruta
# del plugin (se instala desde secops/lib/ de este repositorio). La escritura (UFW) solo ocurre al pulsar "Permitir una vez" en Discord.
# Uso: bash botones-u.sh            (corre en tmux "secops-botones")
#      bash botones-u.sh limpiar    (deshace todo: UFW reset, dummy, vsftpd, sudoers, secops-nmap original)
set -uo pipefail
export PATH="$HOME/.npm-global/bin:$PATH"
BASE="$HOME/secops-u"; U=$(id -un); IP=192.168.56.10; IF=secops0
SUD=/etc/sudoers.d/secops-u; LIB=/usr/local/lib/secops
paso()  { echo; echo "== $* ($(date +%T))"; }
fallo() { echo "ERROR: $*" >&2; exit 1; }
esperar_gateway() {
  for i in $(seq 1 60); do ss -tln | grep -q '127.0.0.1:18789 ' && { sleep 15; return 0; }; sleep 3; done
  fallo "el gateway no escucha en 127.0.0.1:18789 tras 3 min"
}

if [ "${1:-}" = limpiar ]; then
  sudo ufw --force reset; sudo ufw status | head -1
  sudo ip link del "$IF" 2>/dev/null; ip addr show "$IF" 2>/dev/null || echo "dummy $IF quitada"
  sudo sed -i -E 's/^listen_address=.*/listen_address=127.0.0.1/' /etc/vsftpd.conf; sudo systemctl disable --now vsftpd
  T=$(mktemp); sed 's/\r$//' "$BASE/secops/bin/secops-nmap" > "$T"; sudo install -m 755 -o root -g root "$T" /usr/local/bin/secops-nmap; rm -f "$T"
  [ -f /tmp/secops-http.pid ] && kill "$(cat /tmp/secops-http.pid)" 2>/dev/null; rm -f /tmp/secops-http.pid
  [ -f /etc/cups/cupsd.conf.secops-bak ] && sudo mv -f /etc/cups/cupsd.conf.secops-bak /etc/cups/cupsd.conf && sudo systemctl restart cups
  sudo rm -f "$SUD"; echo "sudoers quitado; vsftpd: $(systemctl is-active vsftpd)"; exit 0
fi
[ -z "${1:-}" ] || { sed -n '2,9p' "$0"; exit 2; }
if [ -z "${TMUX:-}" ]; then
  exec tmux new -A -s secops-botones "bash '$0'; echo; read -rp 'Pulsa Enter para cerrar. '"
fi
[ "$(id -u)" -ne 0 ] || fallo "ejecutalo con tu usuario (sin sudo)"
[ -f "$BASE/openclaw/plugins/secops-audit/index.js" ] || fallo "falta el plugin en $BASE"
echo "Te pido la contrasena de sudo una vez:"; sudo -v || exit 1

paso "1. Interfaz dummy $IF con $IP/32 (solo existe dentro de esta VM)"
ip -4 addr | grep -q "inet $IP/" && ! ip addr show "$IF" >/dev/null 2>&1 && fallo "$IP ya existe en otra interfaz"
ip link show "$IF" >/dev/null 2>&1 || sudo ip link add "$IF" type dummy || fallo "no pude crear la interfaz dummy"
sudo ip addr replace "$IP/32" dev "$IF"; sudo ip link set "$IF" up
ip -br addr show "$IF"

paso "2. vsftpd (FTP anonimo de prueba) escucha en $IP"
sudo sed -i -E "s/^listen_address=.*/listen_address=$IP/" /etc/vsftpd.conf
sudo systemctl enable vsftpd >/dev/null 2>&1; sudo systemctl restart vsftpd; sleep 1
S=$(sudo ss -tlnp | awk '$4 ~ /:21$/ {print $4}')
[ "$S" = "$IP:21" ] || { sudo systemctl disable --now vsftpd; fallo "vsftpd escucha en '$S' (esperado $IP:21): apagado"; }
echo "FTP en $S"

paso "2b. HTTP 8080 y CUPS 631 tambien en $IP (para poder proponer y cerrar mas puertos)"
[ -f /tmp/secops-http.pid ] && kill "$(cat /tmp/secops-http.pid)" 2>/dev/null; sleep 1
mkdir -p /tmp/secops-http-vacio
(cd /tmp/secops-http-vacio && setsid nohup python3 -m http.server 8080 --bind "$IP" >/tmp/secops-http.log 2>&1 & echo $! > /tmp/secops-http.pid)
if [ -f /etc/cups/cupsd.conf ] && ! grep -q "^Listen $IP:631" /etc/cups/cupsd.conf; then
  sudo cp -n /etc/cups/cupsd.conf /etc/cups/cupsd.conf.secops-bak
  echo "Listen $IP:631" | sudo tee -a /etc/cups/cupsd.conf >/dev/null
  sudo systemctl restart cups || echo "AVISO: CUPS no reinicio; sigo sin el 631"
fi
sleep 2; sudo ss -tlnp | awk -v ip="$IP" '$4 ~ ("^" ip ":") {print "escucha en " $4}'

paso "3. secops-nmap: objetivos 127.0.0.1 y $IP"
T=$(mktemp)
cat > "$T" <<'NMAP_FIN'
#!/usr/bin/env bash
# SecOps AI (solo lectura): nmap de los servicios locales de la VM de la universidad (127.0.0.1 y la dummy 192.168.56.10).
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
OBJ=("$@"); [ ${#OBJ[@]} -eq 0 ] && OBJ=(127.0.0.1 192.168.56.10)
for ip in "${OBJ[@]}"; do
  case "$ip" in 127.0.0.1|192.168.56.10) ;; *) echo "Objetivo no permitido: $ip (VM de la universidad: 127.0.0.1 y 192.168.56.10)" >&2; exit 2 ;; esac
done
PUERTOS="1-1024,1433,2049,3306,3389,5432,5900-5901,6379,8000,8080,8443,9200,11434,18789-18791,27017"
exec sudo -n /usr/bin/nmap -sS -sV --version-light -T4 -n --open -p "$PUERTOS" --script ftp-anon "${OBJ[@]}"
NMAP_FIN
sudo install -m 755 -o root -g root "$T" /usr/local/bin/secops-nmap; rm -f "$T"

paso "4. Escritura: secops-aplicar y secops-guardar-hallazgos en $LIB (fuera de la allowlist de exec)"
sudo install -d -m 755 -o root -g root "$LIB" /var/lib/secops
for f in secops-aplicar secops-guardar-hallazgos; do
  T=$(mktemp); sed 's/\r$//' "$BASE/secops/lib/$f" > "$T"; sudo install -m 755 -o root -g root "$T" "$LIB/$f"; rm -f "$T"
done
ls -l "$LIB"

paso "5. sudoers: lectura con argumentos exactos + los 2 ayudantes root (validan todo lo que reciben)"
P="1-1024\\,1433\\,2049\\,3306\\,3389\\,5432\\,5900-5901\\,6379\\,8000\\,8080\\,8443\\,9200\\,11434\\,18789-18791\\,27017"
T=$(mktemp)
{
  echo "# SecOps AI, demo en la VM de la universidad. Quitar: bash ~/secops-u/botones-u.sh limpiar"
  echo "$U ALL=(root) NOPASSWD: /usr/bin/nmap -sS -sV --version-light -T4 -n --open -p $P --script ftp-anon 127.0.0.1 $IP, /usr/bin/nmap -sS -sV --version-light -T4 -n --open -p $P --script ftp-anon 127.0.0.1, /usr/sbin/ufw status verbose, /usr/sbin/iptables -L -n -v --line-numbers, /usr/bin/cat /var/log/auth.log, $LIB/secops-aplicar, $LIB/secops-guardar-hallazgos"
} > "$T"
sudo visudo -cf "$T" || { rm -f "$T"; fallo "sudoers con error: no se instala"; }
sudo install -m 440 -o root -g root "$T" "$SUD"; rm -f "$T"

paso "6. Plugin secops-audit con la ruta de openclaw de esta VM"
SRC="$HOME/.secops-plugin-src/secops-audit"; rm -rf "$SRC"; mkdir -p "$SRC"
cp "$BASE"/openclaw/plugins/secops-audit/* "$SRC/"; sed -i 's/\r$//' "$SRC"/*
sed -i "s#/home/vagrant/#$HOME/#g; s#nmap a 127.0.0.1,#nmap a 127.0.0.1 y $IP,#" "$SRC/index.js"
grep -n 'const OPENCLAW' "$SRC/index.js"
chmod 755 "$HOME/.secops-plugin-src" "$SRC"; chmod 644 "$SRC"/*
openclaw plugins install "$SRC" --force --accept-capabilities 2>&1 | grep -v 'runtime-code-generation\|Plugin runtime compat\|emitted JavaScript\|parser\.' || true
openclaw plugins enable secops-audit >/dev/null 2>&1 || true
ls "$HOME/.openclaw/workspace/skills"
openclaw gateway restart || echo "AVISO: el reinicio no respondio a tiempo; sigo esperando"
esperar_gateway

paso "7. Pruebas sin contrasena (como el gateway)"
sudo -k
sudo -n "$LIB/secops-aplicar" prueba - ninguno validar x && echo "OK secops-aplicar (validar)" || fallo "sudo -n secops-aplicar"
secops-nmap | grep -E '^(Nmap scan report|21/tcp)' || fallo "secops-nmap fallo"

paso "8. Auditoria de calentamiento con el 7B (2-4 min): debe proponer /secops_fix puerto 21"
T0=$(date +%s); secops-audit > /tmp/demo-botones.txt 2>&1; echo "duracion: $(( $(date +%s) - T0 )) s"
grep -E 'CRITICO|ALTO|secops_fix|No se pudieron' /tmp/demo-botones.txt | head -15
ls -l /var/lib/secops/hallazgos.json
openclaw channels status 2>&1 | grep -i discord
echo
echo "== LISTO. En Discord: /audit_network -> /secops_fix puerto 22 (rechazo) -> /secops_fix puerto 21 (Denegar y luego Permitir)"
echo "   -> /audit_network (21, 631 y 8080 MITIGADO) -> /secops_fix restaurar (Permitir: vuelve al estado inicial)"
echo "   Cada /secops_fix vale 15 min desde el ultimo /audit_network. Al terminar: bash ~/secops-u/botones-u.sh limpiar"
