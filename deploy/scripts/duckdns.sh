#!/usr/bin/env bash
# Actualiza en DuckDNS la IP publica de los subdominios del proyecto.
#
# La IP se detecta sola (parametro ip vacio), asi que sirve aunque el servidor
# cambie de direccion. Usa el archivo /etc/duckdns/duckdns.env (modo 600) con:
#   DUCKDNS_TOKEN=...
#   DUCKDNS_DOMINIOS="miflota asistencia"   # nombres SIN .duckdns.org
set -euo pipefail

: "${DUCKDNS_TOKEN:?Falta DUCKDNS_TOKEN}"
: "${DUCKDNS_DOMINIOS:?Falta DUCKDNS_DOMINIOS}"

for dominio in $DUCKDNS_DOMINIOS; do
    respuesta="$(curl -fsS --max-time 20 \
        "https://www.duckdns.org/update?domains=${dominio}&token=${DUCKDNS_TOKEN}&ip=")"
    if [ "$respuesta" != "OK" ]; then
        echo "ERROR actualizando ${dominio}: ${respuesta}" >&2
        exit 1
    fi
    echo "${dominio}.duckdns.org -> OK"
done
