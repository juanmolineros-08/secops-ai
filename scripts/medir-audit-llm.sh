#!/usr/bin/env bash
# Mide el tramo LLM real de /audit_network (secops-audit) con un modelo dado.
# NO modifica /usr/local/bin/secops-audit: usa una copia en /tmp que (1) permite fijar el modelo con
# MODELO_PRUEBA y (2) escribe en stderr las metricas de Ollama (tokens y duraciones).
# El modelo se precarga con num_ctx 32768 (como lo deja OpenClaw), asi se mide el caso "modelo ya cargado".
# Uso: bash scripts/medir-audit-llm.sh <modelo>
set -u
NTH="${NTH:-6}"   # hilos de llama.cpp = vCPU (PC: 6; VM de la universidad: nproc)
M="${1:?modelo}"
COPIA=/tmp/secops-audit-medida
sed -e 's#^\(  \[ -z "\$MODELO" \] && MODELO=.*\)$#\1\n  [ -n "${MODELO_PRUEBA:-}" ] \&\& MODELO=$MODELO_PRUEBA#' \
    -e 's#^\(  ANALISIS=\$(jq -r .\.message\.content.*\)$#  jq -c "{prompt_eval_count,prompt_eval_duration,eval_count,eval_duration,load_duration,total_duration}" <<<"$RESP" >\&2\n\1#' \
    /usr/local/bin/secops-audit > "$COPIA"
chmod 700 "$COPIA"
echo "-- diferencias de la copia frente al original --"; diff /usr/local/bin/secops-audit "$COPIA"

for x in $(ollama ps | awk 'NR>1{print $1}'); do ollama stop "$x"; done; sleep 2
curl -s http://127.0.0.1:11434/api/generate -d "{\"model\":\"$M\",\"prompt\":\"Di hola.\",\"stream\":false,\"options\":{\"num_ctx\":32768,\"num_thread\":$NTH,\"num_predict\":5}}" >/dev/null
echo "-- modelo precargado --"; ollama ps
# REPETICIONES=N repite la auditoria N veces sin recargar el modelo. La 1.a mide el caso SIN cache del prompt;
# si los datos no cambian, las siguientes reutilizan la cache KV del prompt (prefill ~0 s; medido en el PC: 48 s -> 17 s).
REP="${REPETICIONES:-1}"
for i in $(seq 1 "$REP"); do
  echo; echo "-- ejecucion $i/$REP de la auditoria con $M ($(date '+%T') UTC) --"
  T0=$(date +%s)
  MODELO_PRUEBA="$M" "$COPIA" > /tmp/audit-informe.txt 2> /tmp/audit-metricas.txt
  echo "duracion total de la auditoria (s): $(( $(date +%s) - T0 ))"
  echo "-- metricas de Ollama del tramo LLM --"
  grep '^{' /tmp/audit-metricas.txt | jq -r '"prompt: \(.prompt_eval_count) tok en \(.prompt_eval_duration/1e9|.*10|floor/10) s (\(if .prompt_eval_duration < 5e8 then "prefijo en cache: no se recalcula" else "\(.prompt_eval_count/(.prompt_eval_duration/1e9)*10|floor/10) tok/s" end)) | generacion: \(.eval_count) tok en \(.eval_duration/1e9|.*10|floor/10) s (\(.eval_count/(.eval_duration/1e9)*10|floor/10) tok/s) | carga: \(.load_duration/1e9|.*10|floor/10) s | total LLM: \(.total_duration/1e9|.*10|floor/10) s"'
  grep -v '^{' /tmp/audit-metricas.txt | sed 's/^/stderr: /'
  echo "-- informe (como llegaria a Discord) --"; cat /tmp/audit-informe.txt
done
echo "-- memoria --"; free -m
