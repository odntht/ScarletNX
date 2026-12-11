# lib/log.sh: a log of each run, in logs/ next to the script (AAAA-MM-DD.log). Sourced by the scripts that run a pass.
# log_inicio NOME: one line of start. log_fim NOME CODIGO: one line of end with the exit code and the seconds.
# log_linha NOME TEXTO: one line in the middle of a run. Only counts, ids and status go here, never a body of text.
# Each line starts with the time, so a day's log reads in order. A script that does not source this file runs as before.
LOG_DIR=${LOG_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/logs}
log_arq() { mkdir -p "$LOG_DIR" && printf '%s/%s.log' "$LOG_DIR" "$(date +%Y-%m-%d)"; }
log_linha() { printf '%s [%s] %s\n' "$(date +%H:%M:%S)" "$1" "$2" >> "$(log_arq)"; }
log_inicio() { LOG_T0=$(date +%s); log_linha "$1" "inicio pid=$$ args=$*"; }
log_fim() { log_linha "$1" "fim codigo=$2 segundos=$(( $(date +%s) - ${LOG_T0:-$(date +%s)} ))"; }
