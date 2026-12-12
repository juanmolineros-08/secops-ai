#!/usr/bin/env bash
# SecOps AI — rellena los marcadores del repositorio con TUS IDs de Discord y tu carpeta HOME.
# Ejecutalo UNA vez, justo despues de clonar y antes de secops-u.sh:
#   DISCORD_GUILD_ID=<id servidor> DISCORD_USER_ID=<tu id> DISCORD_CHANNEL_ID=<id canal> bash configurar.sh
# (En Discord: Ajustes > Avanzado > Modo desarrollador; luego clic derecho > "Copiar ID".)
# El token del bot NO va aqui: va solo en ~/.openclaw/.env de la VM (ver README).
set -euo pipefail
cd "$(dirname "$0")"
for v in DISCORD_GUILD_ID DISCORD_USER_ID DISCORD_CHANNEL_ID; do
  [[ "${!v:-}" =~ ^[0-9]{17,20}$ ]] || { echo "ERROR: falta $v (ID numerico de Discord, 17-20 cifras)" >&2; exit 1; }
done
mapfile -t FILES < <(grep -rlE '__(DISCORD_(GUILD|USER|CHANNEL)_ID|HOME)__' openclaw secops || true)
[ ${#FILES[@]} -gt 0 ] || { echo "No quedan marcadores: el repositorio ya estaba configurado."; exit 0; }
for f in "${FILES[@]}"; do
  sed -i "s#__DISCORD_GUILD_ID__#$DISCORD_GUILD_ID#g; s#__DISCORD_USER_ID__#$DISCORD_USER_ID#g; s#__DISCORD_CHANNEL_ID__#$DISCORD_CHANNEL_ID#g; s#__HOME__#$HOME#g" "$f"
  echo "configurado: $f"
done
