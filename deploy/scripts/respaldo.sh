#!/usr/bin/env bash
# Respaldo diario de las dos bases de datos del servidor.
#
# - PostgreSQL (flota): volcado en formato personalizado con pg_dump.
# - SQLite (asistencia): copia consistente con ".backup" y comprobacion de integridad.
# - Conserva 14 dias y borra lo anterior.
#
# Se ejecuta con systemd (miflota-respaldo.timer) como root, porque necesita
# leer la base de PostgreSQL como usuario "postgres" y la base de asistencia.
set -euo pipefail

DESTINO="${DESTINO:-/var/backups/miflota}"
DIAS_RETENCION="${DIAS_RETENCION:-14}"
BASE_FLOTA="${BASE_FLOTA:-mi_flota}"
BASE_ASISTENCIA="${BASE_ASISTENCIA:-/opt/asistencia/programa/control_horario.db}"
FECHA="$(date +%Y-%m-%d)"

mkdir -p "$DESTINO"
chmod 750 "$DESTINO"

echo "[1/3] Respaldo de PostgreSQL ($BASE_FLOTA)"
runuser -u postgres -- pg_dump -Fc "$BASE_FLOTA" > "$DESTINO/flota-$FECHA.dump"
# Si el volcado quedo corrupto, este listado falla y el servicio marca error.
runuser -u postgres -- pg_restore --list "$DESTINO/flota-$FECHA.dump" > /dev/null

echo "[2/3] Respaldo de SQLite (asistencia)"
sqlite3 "$BASE_ASISTENCIA" ".backup '$DESTINO/asistencia-$FECHA.db'"
INTEGRIDAD="$(sqlite3 "$DESTINO/asistencia-$FECHA.db" 'PRAGMA integrity_check;')"
if [ "$INTEGRIDAD" != "ok" ]; then
    echo "ERROR: la copia de SQLite no pasa integrity_check: $INTEGRIDAD" >&2
    exit 1
fi
gzip -f "$DESTINO/asistencia-$FECHA.db"

echo "[3/3] Borrando copias con mas de $DIAS_RETENCION dias"
find "$DESTINO" -type f -mtime +"$DIAS_RETENCION" -delete

echo "Respaldo terminado:"
echo "  $DESTINO/flota-$FECHA.dump"
echo "  $DESTINO/asistencia-$FECHA.db.gz"
