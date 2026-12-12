#!/usr/bin/env bash
# Prueba controlada de un modelo FUERA de OpenClaw (velocidad, RAM y swap).
# Requisito: gateway parado (systemctl --user stop openclaw-gateway) para no tener dos modelos cargados.
# Uso: bash scripts/prueba-modelo.sh <modelo>
#  1) ollama run --verbose dos veces (frio y con el modelo ya cargado), mismo prompt que en la VM de la universidad.
#  2) carga por la API con num_ctx 32768 y 16384 (como OpenClaw: num_thread 6) y mide RAM con ollama ps / free.
# Durante todo, muestrea cada segundo la RAM disponible y el swap usado; al final busca OOM en el kernel.
set -u
NTH="${NTH:-6}"   # hilos de llama.cpp = vCPU (PC: 6; VM de la universidad: nproc)
M="${1:?modelo}"
PROMPT="Explica en 3 líneas qué es un firewall."
MUESTRAS=/tmp/muestras-$(echo "$M" | tr ':/' '__').txt
INICIO=$(date '+%F %T')

echo "== Prueba de $M | inicio $INICIO (hora de la VM, UTC) =="
echo "Gateway de OpenClaw: $(systemctl --user is-active openclaw-gateway)"
# Empezar en frio y SOLO con este modelo: OLLAMA_KEEP_ALIVE=-1 deja cargado cualquier modelo anterior
# (error del primer intento con el 7B: el 3B seguia en RAM).
for x in $(ollama ps | awk 'NR>1{print $1}'); do ollama stop "$x"; done
sleep 2
echo "-- Antes --"; free -m; ollama ps

( while :; do
    echo "$(date +%T) $(free -m | awk '/^Mem:/{print $7}') $(free -m | awk '/^Swap:/{print $3}')"
    sleep 1
  done ) > "$MUESTRAS" &
SAMPLER=$!

for i in 1 2; do
  echo; echo "-- ollama run --verbose (ejecucion $i) --"
  ollama run "$M" --verbose "$PROMPT" 2>&1
  echo "-- ollama ps tras la ejecucion $i --"; ollama ps; free -m | sed -n '1,3p'
done

for CTX in 32768 16384; do
  echo; echo "-- Carga por la API con num_ctx=$CTX, num_thread=$NTH --"
  ollama stop "$M" 2>/dev/null; sleep 2
  curl -s http://127.0.0.1:11434/api/generate -d "{\"model\":\"$M\",\"prompt\":\"Di hola.\",\"stream\":false,\"options\":{\"num_ctx\":$CTX,\"num_thread\":$NTH,\"num_predict\":10}}" \
    | python3 -c 'import sys,json; r=json.load(sys.stdin); print("respuesta:", r.get("response","").strip()[:60], "| load_duration s:", round(r.get("load_duration",0)/1e9,1))'
  ollama ps; free -m | sed -n '1,3p'
done

kill $SAMPLER
echo; echo "-- Resumen de las muestras (cada 1 s) --"
awk 'NR==1{min=$2;max=$3} {if($2<min)min=$2; if($3>max)max=$3} END{print "muestras:",NR," | RAM disponible minima (MiB):",min," | swap usado maximo (MiB):",max}' "$MUESTRAS"
echo "-- journalctl -k desde el inicio (OOM / killed process) --"
sudo journalctl -k --since "$INICIO" --no-pager | grep -i -E 'out of memory|oom|killed process' || echo "Sin mensajes de OOM en el kernel"
echo "== fin $(date '+%F %T') =="
