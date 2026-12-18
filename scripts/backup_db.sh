#!/usr/bin/env bash
# Copia de seguridad online de la base de datos SQLite de Olla Gitana Music.
# Mantiene las 14 copias más recientes y registra cada ejecución en un log.
#
# Uso:
#   scripts/backup_db.sh
# Variables de entorno opcionales:
#   DB_PATH     (por defecto /Users/servimac/apps/ollagitana-backend/data/olla_gitana.db)
#   BACKUP_DIR  (por defecto /Users/servimac/backups/ollagitana)
#   LOG_PATH    (por defecto /Users/servimac/logs/ollagitana/backup.log)
#   KEEP        (por defecto 14)

set -uo pipefail

DB_PATH="${DB_PATH:-/Users/servimac/apps/ollagitana-backend/data/olla_gitana.db}"
BACKUP_DIR="${BACKUP_DIR:-/Users/servimac/backups/ollagitana}"
LOG_FILE="${LOG_PATH:-/Users/servimac/logs/ollagitana/backup.log}"
KEEP="${KEEP:-14}"

mkdir -p "$BACKUP_DIR" "$(dirname "$LOG_FILE")" 2>/dev/null || true

log() {
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG_FILE" 2>/dev/null || true
}

if [ ! -f "$DB_PATH" ]; then
  log "ERROR: no existe la base de datos: $DB_PATH"
  echo "ERROR: no existe la base de datos: $DB_PATH" >&2
  exit 1
fi

if ! command -v sqlite3 >/dev/null 2>&1; then
  log "ERROR: sqlite3 no está instalado"
  echo "ERROR: sqlite3 no está instalado" >&2
  exit 1
fi

TS="$(date '+%Y%m%d-%H%M%S')"
OUT="$BACKUP_DIR/olla_gitana-$TS.db"

if sqlite3 -cmd ".timeout 5000" "$DB_PATH" ".backup '$OUT'" >> "$LOG_FILE" 2>&1; then
  SIZE="$(du -h "$OUT" 2>/dev/null | cut -f1 | tr -d '[:space:]')"
  log "OK: copia creada $OUT (${SIZE:-?})"
else
  log "ERROR: sqlite3 .backup falló para $DB_PATH"
  rm -f -- "$OUT"
  exit 1
fi

# Conservar solo las $KEEP copias más recientes (por nombre, que incluye timestamp).
COUNT="$(ls -1 "$BACKUP_DIR"/olla_gitana-*.db 2>/dev/null | wc -l | tr -d '[:space:]')"
if [ "${COUNT:-0}" -gt "$KEEP" ]; then
  ls -1 "$BACKUP_DIR"/olla_gitana-*.db 2>/dev/null | sort -r | tail -n +"$((KEEP + 1))" | while IFS= read -r old; do
    [ -n "$old" ] || continue
    rm -f -- "$old"
    log "Limpieza: eliminada copia antigua $old"
  done
fi

exit 0
