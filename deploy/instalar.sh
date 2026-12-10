#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# Instalador unico del servidor Oracle (Ubuntu 24.04 ARM, Always Free).
#
# Deja funcionando los DOS programas del granjero:
#   - Control de flota      -> Django + waitress en 127.0.0.1:8020
#   - Control de asistencia -> Python http.server en 127.0.0.1:8050
#   - Caddy                 -> HTTPS en 80/443 para los dos subdominios
#
# USO (en el servidor, como root):
#   sudo ./instalar.sh                  # instala todo, de principio a fin
#   sudo ./instalar.sh --comprobar      # solo revisa, no cambia nada
#   sudo ./instalar.sh --desde 6        # continua desde un paso concreto
#   sudo ./instalar.sh --solo 10        # ejecuta un solo paso
#
# ANTES de ejecutarlo hay que subir los programas con rsync (los comandos
# exactos se imprimen en el paso 1 si faltan).
#
# El script es idempotente: se puede volver a ejecutar sin romper lo que ya
# esta hecho. NO borra bases de datos ni sobrescribe el .env existente.
#
# Secretos: la clave de la base, la SECRET_KEY, la clave de asistencia y el
# token de DuckDNS se piden por teclado o se generan al vuelo. Nunca se
# escriben en este archivo ni se muestran en pantalla.
# ---------------------------------------------------------------------------

set -Eeuo pipefail

# --- Rutas y nombres fijos del despliegue -----------------------------------
RUTA_FLOTA="/opt/miflota"
RUTA_APP="$RUTA_FLOTA/App"
RUTA_ASISTENCIA="/opt/asistencia"
USUARIO_FLOTA="miflota"
USUARIO_ASISTENCIA="asistencia"
RESPALDOS="/var/backups/miflota"
DUCKDNS_ENV="/etc/duckdns/duckdns.env"

DESDE=1
HASTA=10
COMPROBAR=0
RECONFIGURAR=0

# --- Utilidades de salida ---------------------------------------------------
rojo()  { printf '\033[31m%b\033[0m\n' "$*"; }
verde() { printf '\033[32m%b\033[0m\n' "$*"; }
amar()  { printf '\033[33m%b\033[0m\n' "$*"; }

titulo() {
    printf '\n\033[36m== Paso %s: %s ==\033[0m\n' "$1" "$2"
}

ok()   { verde "   OK  $*"; }
avisa(){ amar  "  OJO  $*"; }
mata() { rojo  " FALLO $*"; exit 1; }

uso() {
    cat <<'TXT'
Instalador del servidor (flota + asistencia + Caddy).

  sudo ./instalar.sh                 instala todo
  sudo ./instalar.sh --comprobar     revisa sin cambiar nada
  sudo ./instalar.sh --desde N       empieza en el paso N (1-10)
  sudo ./instalar.sh --solo N        ejecuta solo el paso N
  sudo ./instalar.sh --reconfigurar  vuelve a escribir .env y Caddyfile
  sudo ./instalar.sh --ayuda         esta ayuda

Pasos:
   1. Comprobaciones previas
   2. Sistema base (paquetes, zona horaria, cortafuegos, swap)
   3. Usuarios y carpetas
   4. PostgreSQL 18 y entornos virtuales
   5. Configuracion y secretos (.env de flota)
   6. Base de datos de flota
   7. Preparar Django (migrate y collectstatic)
   8. Servicios y temporizadores
   9. Caddy (HTTPS) y DuckDNS
  10. Verificacion final
TXT
}

# --- Argumentos -------------------------------------------------------------
while [ $# -gt 0 ]; do
    case "$1" in
        --comprobar)    COMPROBAR=1 ;;
        --reconfigurar) RECONFIGURAR=1 ;;
        --desde)        DESDE="${2:?falta el numero de paso}"; shift ;;
        --solo)         DESDE="${2:?falta el numero de paso}"
                        HASTA="$DESDE"; shift ;;
        --ayuda|-h|--help) uso; exit 0 ;;
        *) rojo "Opcion desconocida: $1"; uso; exit 2 ;;
    esac
    shift
done

# --- Ayudas internas --------------------------------------------------------
existe_usuario() { id -u "$1" >/dev/null 2>&1; }

valor_env() {
    # Lee una clave del .env de flota sin imprimir nada mas.
    local clave="$1"
    [ -f "$RUTA_APP/.env" ] || return 0
    grep -E "^${clave}=" "$RUTA_APP/.env" | head -1 | cut -d= -f2-
}

preguntar() {
    # preguntar <texto> <valor_por_defecto> -> deja el resultado en $REPUESTA
    local texto="$1" defecto="${2:-}"
    if [ ! -t 0 ]; then
        REPUESTA="$defecto"
        return 0
    fi
    if [ -n "$defecto" ]; then
        read -r -p "$texto [$defecto]: " REPUESTA || true
    else
        read -r -p "$texto: " REPUESTA || true
    fi
    [ -n "$REPUESTA" ] || REPUESTA="$defecto"
}

preguntar_clave() {
    # preguntar_clave <texto> -> deja el resultado en $REPUESTA (no se ve)
    local texto="$1"
    REPUESTA=""
    if [ ! -t 0 ]; then
        mata "$texto: hace falta escribirlo a mano (no hay terminal interactiva)."
    fi
    while [ -z "$REPUESTA" ]; do
        read -r -s -p "$texto: " REPUESTA || true
        echo
        [ -n "$REPUESTA" ] || avisa "No puede quedar vacio."
    done
}

# ===========================================================================
# PASO 1. Comprobaciones previas
# ===========================================================================
paso1() {
    titulo 1 "Comprobaciones previas"

    [ "$(id -u)" -eq 0 ] || mata "Ejecuta el script con sudo."

    . /etc/os-release
    if [ "${VERSION_ID:-}" = "24.04" ]; then
        ok "Ubuntu ${VERSION_ID} (${VERSION_CODENAME:-noble})"
    else
        avisa "Ubuntu ${VERSION_ID:-desconocido}; el script se probo para 24.04."
    fi

    local arq; arq="$(uname -m)"
    if [ "$arq" = "aarch64" ]; then
        ok "Arquitectura aarch64 (ARM)"
    else
        avisa "Arquitectura $arq: funciona, pero la instancia prevista es ARM."
    fi

    local libre_gb
    libre_gb="$(df -Pk / | awk 'NR==2 {print int($4/1024/1024)}')"
    if [ "$libre_gb" -ge 5 ]; then
        ok "Espacio libre en /: ${libre_gb} GB"
    else
        mata "Solo quedan ${libre_gb} GB libres en /; hacen falta al menos 5."
    fi

    local memoria_mb
    memoria_mb="$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)"
    ok "Memoria: ${memoria_mb} MB"

    if [ -f "$RUTA_APP/manage.py" ]; then
        ok "Programa de flota presente en $RUTA_APP"
    else
        rojo "Falta el programa de flota en $RUTA_APP."
        cat <<TXT

Desde el PC, con la carpeta App abierta, ejecuta (una sola linea):

  rsync -av --rsync-path="sudo rsync" \\
    --exclude .venv --exclude __pycache__ --exclude .env \\
    --exclude db.sqlite3 --exclude staticfiles \\
    -e "ssh -i C:/Users/user/.ssh/oracle_flota" \\
    App/ ubuntu@IP_DEL_SERVIDOR:/opt/miflota/App/

Luego repite: sudo ./instalar.sh
TXT
        exit 1
    fi

    if [ -f "$RUTA_ASISTENCIA/programa/app.py" ]; then
        ok "Programa de asistencia presente en $RUTA_ASISTENCIA/programa"
    else
        rojo "Falta el programa de asistencia en $RUTA_ASISTENCIA/programa."
        cat <<TXT

Desde el PC, con la carpeta del programa de asistencia abierta:

  rsync -av --rsync-path="sudo rsync" \\
    -e "ssh -i C:/Users/user/.ssh/oracle_flota" \\
    programa/ ubuntu@IP_DEL_SERVIDOR:/opt/asistencia/programa/
  rsync -av --rsync-path="sudo rsync" \\
    -e "ssh -i C:/Users/user/.ssh/oracle_flota" \\
    "comprobantes de nomina/" ubuntu@IP_DEL_SERVIDOR:"/opt/asistencia/comprobantes de nomina/"

Luego repite: sudo ./instalar.sh
TXT
        exit 1
    fi

    if [ -d "$RUTA_ASISTENCIA/comprobantes de nomina" ]; then
        ok "Carpeta hermana de comprobantes presente"
    else
        avisa "No existe '$RUTA_ASISTENCIA/comprobantes de nomina' (el programa la busca al lado de programa/)."
    fi
}

# ===========================================================================
# PASO 2. Sistema base
# ===========================================================================
paso2() {
    titulo 2 "Sistema base (paquetes, zona horaria, cortafuegos, swap)"

    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq rsync curl ca-certificates gpg sqlite3 \
        python3-venv python3-pip iptables-persistent >/dev/null
    ok "Paquetes basicos instalados"

    # La hora local la usa asistencia (datetime.now()): si el servidor queda en
    # UTC, lo guardado despues de las 19:00 cae en el dia siguiente.
    if [ "$(timedatectl show -p Timezone --value)" = "America/Bogota" ]; then
        ok "Zona horaria ya es America/Bogota"
    else
        timedatectl set-timezone America/Bogota
        ok "Zona horaria ajustada a America/Bogota"
    fi

    local puerto
    for puerto in 80 443; do
        if iptables -C INPUT -p tcp --dport "$puerto" -j ACCEPT 2>/dev/null; then
            ok "Cortafuegos ya permite el puerto $puerto"
        else
            iptables -I INPUT 1 -m state --state NEW -p tcp --dport "$puerto" -j ACCEPT
            ok "Cortafuegos abierto para el puerto $puerto"
        fi
    done
    netfilter-persistent save >/dev/null
    ok "Reglas de cortafuegos guardadas"
    avisa "En Oracle, la Security List de la subred tambien debe permitir 22, 80 y 443."

    if [ -f /swapfile ]; then
        ok "Ya existe /swapfile"
    else
        fallocate -l 2G /swapfile
        chmod 600 /swapfile
        mkswap /swapfile >/dev/null
        swapon /swapfile
        grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
        ok "Swap de 2 GB creada y activada"
    fi
}

# ===========================================================================
# PASO 3. Usuarios y carpetas
# ===========================================================================
paso3() {
    titulo 3 "Usuarios y carpetas"

    local usuario
    for usuario in "$USUARIO_FLOTA" "$USUARIO_ASISTENCIA"; do
        if existe_usuario "$usuario"; then
            ok "Usuario $usuario ya existe"
        else
            useradd --system --create-home --shell /usr/sbin/nologin "$usuario"
            ok "Usuario $usuario creado (sin consola)"
        fi
    done

    mkdir -p "$RUTA_FLOTA" "$RUTA_ASISTENCIA" "$RESPALDOS" /etc/duckdns
    chown "$USUARIO_FLOTA:$USUARIO_FLOTA" "$RUTA_FLOTA"
    chown "$USUARIO_ASISTENCIA:$USUARIO_ASISTENCIA" "$RUTA_ASISTENCIA"
    chmod 750 "$RESPALDOS" /etc/duckdns
    chmod 755 "$RUTA_FLOTA" "$RUTA_ASISTENCIA"
    ok "Carpetas listas"

    # Los programas se suben con rsync como root: si no se devuelve el dueno,
    # SQLite, las fotos y los comprobantes quedan sin permiso de escritura.
    if [ -d "$RUTA_APP" ]; then
        chown -R "$USUARIO_FLOTA:$USUARIO_FLOTA" "$RUTA_APP"
        mkdir -p "$RUTA_APP/media"
        chown -R "$USUARIO_FLOTA:$USUARIO_FLOTA" "$RUTA_APP/media"
        ok "Dueno de $RUTA_APP devuelto a $USUARIO_FLOTA"
    fi
    if [ -d "$RUTA_ASISTENCIA/programa" ]; then
        chown -R "$USUARIO_ASISTENCIA:$USUARIO_ASISTENCIA" "$RUTA_ASISTENCIA"
        chmod 755 "$RUTA_ASISTENCIA" "$RUTA_ASISTENCIA/programa"
        ok "Dueno de $RUTA_ASISTENCIA devuelto a $USUARIO_ASISTENCIA"
    fi
}

# ===========================================================================
# PASO 4. PostgreSQL 18 y entornos virtuales
# ===========================================================================
paso4() {
    titulo 4 "PostgreSQL 18 y entornos virtuales"

    if command -v psql >/dev/null 2>&1 && [ -d /usr/lib/postgresql/18 ]; then
        ok "PostgreSQL 18 ya instalado"
    else
        install -d /usr/share/postgresql-common/pgdg
        curl -fsSL -o /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc \
            https://www.postgresql.org/media/keys/ACCC4CF8.asc
        echo "deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] https://apt.postgresql.org/pub/repos/apt noble-pgdg main" \
            > /etc/apt/sources.list.d/pgdg.list
        apt-get update -qq
        apt-get install -y -qq postgresql-18 >/dev/null
        ok "PostgreSQL 18 instalado desde el repositorio oficial (PGDG)"
    fi
    systemctl enable --now postgresql >/dev/null 2>&1 || true
    systemctl is-active --quiet postgresql && ok "Servicio postgresql activo" || mata "postgresql no arranco."

    if [ -x "$RUTA_APP/.venv/bin/python" ]; then
        ok "Entorno virtual de flota ya existe"
    else
        sudo -H -u "$USUARIO_FLOTA" python3 -m venv "$RUTA_APP/.venv"
        ok "Entorno virtual de flota creado"
    fi
    sudo -H -u "$USUARIO_FLOTA" "$RUTA_APP/.venv/bin/pip" install -q --upgrade pip
    sudo -H -u "$USUARIO_FLOTA" "$RUTA_APP/.venv/bin/pip" install -q -r "$RUTA_APP/requirements.txt"
    ok "Dependencias de flota instaladas"

    if [ -x "$RUTA_ASISTENCIA/venv/bin/python" ]; then
        ok "Entorno virtual de asistencia ya existe"
    else
        sudo -H -u "$USUARIO_ASISTENCIA" python3 -m venv "$RUTA_ASISTENCIA/venv"
        ok "Entorno virtual de asistencia creado"
    fi
    # openpyxl es obligatorio: sin el, el programa de asistencia no arranca.
    sudo -H -u "$USUARIO_ASISTENCIA" "$RUTA_ASISTENCIA/venv/bin/pip" install -q "openpyxl==3.1.5"
    ok "openpyxl 3.1.5 instalado en asistencia"
}

# ===========================================================================
# PASO 5. Configuracion y secretos
# ===========================================================================
paso5() {
    titulo 5 "Configuracion y secretos"

    if [ -f "$RUTA_APP/.env" ] && [ "$RECONFIGURAR" -eq 0 ]; then
        ok "Ya existe $RUTA_APP/.env (no se toca)"
        avisa "Para volver a generarlo: sudo ./instalar.sh --solo 5 --reconfigurar"
        return 0
    fi

    local dominio_flota dominio_asistencia correo clave_bd secreta
    if [ -f "$RUTA_APP/.env" ]; then
        # No se pierde nada: la version anterior queda guardada al lado.
        local copia="$RUTA_APP/.env.bak-$(date +%Y%m%d-%H%M)"
        cp -p "$RUTA_APP/.env" "$copia"
        avisa "El .env anterior se guardo como $copia"
    fi
    preguntar "Dominio de flota" "miflota.duckdns.org"
    dominio_flota="$REPUESTA"
    preguntar "Dominio de asistencia" "asistencia.duckdns.org"
    dominio_asistencia="$REPUESTA"
    preguntar "Correo para los avisos de Let's Encrypt" "miflota.granjero@gmail.com"
    correo="$REPUESTA"

    # Se generan aqui: no se copian del PC ni se escriben en este archivo.
    # Solo letras y numeros: evita caracteres que el .env o Django tendrian
    # que escapar (50 caracteres al azar siguen siendo imposibles de adivinar).
    secreta="$(python3 -c 'from secrets import choice; from string import ascii_letters,digits; print("".join(choice(ascii_letters+digits) for _ in range(64)))')"
    clave_bd="$(python3 -c 'from secrets import token_urlsafe; print(token_urlsafe(24))')"

    umask 077
    cat > "$RUTA_APP/.env" <<TXT
# Configuracion de produccion de Mi Flota (generada por instalar.sh).
# NO se sube a Git. Solo la lee el usuario $USUARIO_FLOTA.

DEBUG=False
SECRET_KEY=$secreta
ALLOWED_HOSTS=$dominio_flota

# HTTPS detras de Caddy (Caddy termina el certificado y envia X-Forwarded-Proto).
CSRF_TRUSTED_ORIGINS=https://$dominio_flota
SESSION_COOKIE_SECURE=True
CSRF_COOKIE_SECURE=True
SECURE_SSL_REDIRECT=True

# Base de datos de produccion.
DB_ENGINE=postgresql
DB_NAME=mi_flota
DB_USER=mi_flota
DB_PASSWORD=$clave_bd
DB_HOST=localhost
DB_PORT=5432

# Correo saliente: completar la contrasena de aplicacion de Gmail.
EMAIL_HOST=smtp.gmail.com
EMAIL_PORT=587
EMAIL_HOST_USER=miflota.granjero@gmail.com
EMAIL_HOST_PASSWORD=PENDIENTE-contrasena-de-aplicacion
EMAIL_USE_TLS=True
EMAIL_TIMEOUT=20
DEFAULT_FROM_EMAIL=Mi Flota <miflota.granjero@gmail.com>

# Telegram y Web Push: completar con los valores actuales del PC.
TELEGRAM_BOT_TOKEN=
TELEGRAM_TIMEOUT=10
VAPID_PUBLIC_KEY=
VAPID_PRIVATE_KEY_B64=
VAPID_ADMIN_EMAIL=
WEB_PUSH_TIMEOUT=10

# Cola de notificaciones.
NOTIFICACIONES_INTENTOS=3
NOTIFICACIONES_ESPERA=60
NOTIFICACIONES_ESCALAMIENTO_MINUTOS=5

# Dominio del programa de asistencia: lo usa el paso 9 del instalador para
# escribir el Caddyfile. Django no lo lee, pero evita tener que recordarlo.
DOMINIO_ASISTENCIA=$dominio_asistencia
TXT
    umask 022
    chown "$USUARIO_FLOTA:$USUARIO_FLOTA" "$RUTA_APP/.env"
    chmod 600 "$RUTA_APP/.env"
    ok "Creado $RUTA_APP/.env con SECRET_KEY y clave de base generadas"

    cat <<TXT

   Faltan tres datos que solo tienes tu. Edita el archivo y completalos:

     sudo -u $USUARIO_FLOTA nano $RUTA_APP/.env

     - EMAIL_HOST_PASSWORD   (contrasena de aplicacion de Gmail)
     - TELEGRAM_BOT_TOKEN    (si usas Telegram)
     - VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY_B64, VAPID_ADMIN_EMAIL (Web Push)

   El programa arranca sin ellos, pero no enviara correos ni notificaciones.
TXT

    # Se guardan para los pasos siguientes de esta misma ejecucion.
    DOMINIO_FLOTA="$dominio_flota"
    DOMINIO_ASISTENCIA="$dominio_asistencia"
    CORREO_AVISOS="$correo"
}

# ===========================================================================
# PASO 6. Base de datos de flota
# ===========================================================================
paso6() {
    titulo 6 "Base de datos de flota"

    local clave_bd
    clave_bd="$(valor_env DB_PASSWORD)"
    [ -n "$clave_bd" ] || mata "No encuentro DB_PASSWORD en $RUTA_APP/.env"

    if runuser -u postgres -- psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='mi_flota'" | grep -q 1; then
        # Se sincroniza la clave por si se regenero el .env.
        runuser -u postgres -- psql -q -c "ALTER ROLE mi_flota WITH LOGIN PASSWORD '$clave_bd';"
        ok "Usuario mi_flota ya existia (clave sincronizada con el .env)"
    else
        runuser -u postgres -- psql -q -c "CREATE ROLE mi_flota WITH LOGIN PASSWORD '$clave_bd';"
        ok "Usuario mi_flota creado"
    fi

    if runuser -u postgres -- psql -tAc "SELECT 1 FROM pg_database WHERE datname='mi_flota'" | grep -q 1; then
        ok "Base mi_flota ya existia (no se toca)"
    else
        runuser -u postgres -- psql -q -c "CREATE DATABASE mi_flota OWNER mi_flota;"
        ok "Base mi_flota creada"
    fi
}

# ===========================================================================
# PASO 7. Preparar Django
# ===========================================================================
paso7() {
    titulo 7 "Preparar Django (migrate y collectstatic)"

    sudo -H -u "$USUARIO_FLOTA" bash -lc "cd '$RUTA_APP' && .venv/bin/python manage.py check --deploy" \
        || avisa "check --deploy devolvio avisos (revisar arriba; no impide continuar)"

    sudo -H -u "$USUARIO_FLOTA" bash -lc "cd '$RUTA_APP' && .venv/bin/python manage.py migrate --noinput"
    ok "Migraciones aplicadas"

    sudo -H -u "$USUARIO_FLOTA" bash -lc "cd '$RUTA_APP' && .venv/bin/python manage.py collectstatic --noinput" >/dev/null
    ok "Archivos estaticos recogidos"
}

# ===========================================================================
# PASO 8. Servicios y temporizadores
# ===========================================================================
paso8() {
    titulo 8 "Servicios y temporizadores"

    cp "$RUTA_APP"/deploy/systemd/*.service /etc/systemd/system/
    cp "$RUTA_APP"/deploy/systemd/*.timer /etc/systemd/system/
    chmod +x "$RUTA_APP"/deploy/scripts/*.sh
    chown -R "$USUARIO_FLOTA:$USUARIO_FLOTA" "$RUTA_APP/deploy"
    chmod 755 "$RUTA_APP/deploy/scripts"
    systemctl daemon-reload
    ok "Unidades copiadas y systemd recargado"

    systemctl enable --now miflota asistencia >/dev/null 2>&1 \
        || mata "No se pudieron activar miflota y asistencia (revisa: systemctl status miflota)"
    systemctl enable --now miflota-cola.timer miflota-resumen.timer \
        miflota-inspecciones.timer miflota-respaldo.timer >/dev/null 2>&1 \
        || avisa "Algun temporizador no se pudo activar; revisa: systemctl list-timers 'miflota-*'"
    ok "Servicios y temporizadores activados"

    sleep 4
    local servicio
    for servicio in miflota asistencia; do
        if systemctl is-active --quiet "$servicio"; then
            ok "Servicio $servicio activo"
        else
            rojo "El servicio $servicio NO arranco. Ultimas lineas:"
            journalctl -u "$servicio" -n 20 --no-pager || true
            exit 1
        fi
    done

    if curl -fsS --max-time 10 http://127.0.0.1:8020/cuenta/login/ >/dev/null; then
        ok "Flota responde en 127.0.0.1:8020"
    else
        avisa "Flota no respondio en 8020; revisa: journalctl -u miflota -n 30"
    fi
    if curl -fsS --max-time 10 http://127.0.0.1:8050/api/health | grep -q '"ok": true'; then
        ok "Asistencia responde en 127.0.0.1:8050"
    else
        avisa "Asistencia no respondio en 8050; revisa: journalctl -u asistencia -n 30"
    fi
}

# ===========================================================================
# PASO 9. Caddy (HTTPS) y DuckDNS
# ===========================================================================
paso9() {
    titulo 9 "Caddy (HTTPS) y DuckDNS"

    if command -v caddy >/dev/null 2>&1; then
        ok "Caddy ya instalado: $(caddy version | cut -d' ' -f1)"
    else
        apt-get install -y -qq debian-keyring debian-archive-keyring apt-transport-https >/dev/null
        curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' \
            | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
        curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' \
            > /etc/apt/sources.list.d/caddy-stable.list
        apt-get update -qq
        apt-get install -y -qq caddy >/dev/null
        ok "Caddy instalado: $(caddy version | cut -d' ' -f1)"
    fi
    systemctl enable caddy >/dev/null 2>&1 || true

    # --- Caddyfile: se rellena con los datos reales y la clave de asistencia ---
    local dominio_flota dominio_asistencia correo usuario clave hash
    dominio_flota="${DOMINIO_FLOTA:-$(valor_env ALLOWED_HOSTS)}"
    [ -n "$dominio_flota" ] || dominio_flota="miflota.duckdns.org"
    dominio_asistencia="${DOMINIO_ASISTENCIA:-$(valor_env DOMINIO_ASISTENCIA)}"
    [ -n "$dominio_asistencia" ] || dominio_asistencia="asistencia.duckdns.org"
    correo="${CORREO_AVISOS:-miflota.granjero@gmail.com}"

    if [ -f /etc/caddy/Caddyfile ] && ! grep -q 'HASH_DE_LA_CLAVE' /etc/caddy/Caddyfile \
        && ! grep -q 'USUARIO_ASISTENCIA' /etc/caddy/Caddyfile && [ "$RECONFIGURAR" -eq 0 ]; then
        ok "Ya existe /etc/caddy/Caddyfile configurado (no se toca)"
    else
        if [ -f /etc/caddy/Caddyfile ]; then
            local copia_caddy="/etc/caddy/Caddyfile.bak-$(date +%Y%m%d-%H%M)"
            cp -p /etc/caddy/Caddyfile "$copia_caddy"
            avisa "El Caddyfile anterior se guardo como $copia_caddy"
        fi
        preguntar "Usuario para entrar a asistencia" "asistencia"
        usuario="$REPUESTA"
        preguntar_clave "Clave de ese usuario (no se muestra ni se guarda)"
        clave="$REPUESTA"

        hash="$(printf '%s\n%s\n' "$clave" "$clave" | caddy hash-password 2>/dev/null | tail -1 || true)"
        case "$hash" in
            \$2*) ok "Hash de la clave generado" ;;
            *) mata "No se pudo generar el hash. Ejecuta a mano: caddy hash-password" ;;
        esac
        unset clave

        python3 - "/etc/caddy/Caddyfile" "$RUTA_APP/deploy/Caddyfile" \
            "$correo" "$dominio_flota" "$dominio_asistencia" "$usuario" "$hash" <<'PY'
import sys

destino, plantilla, correo, dom_flota, dom_asist, usuario, hash_ = sys.argv[1:8]
texto = open(plantilla, encoding="utf-8").read()
texto = (texto
         .replace("correo@ejemplo.com", correo)
         .replace("miflota.duckdns.org", dom_flota)
         .replace("asistencia.duckdns.org", dom_asist)
         .replace("USUARIO_ASISTENCIA", usuario)
         .replace("HASH_DE_LA_CLAVE", hash_))
if "HASH_DE_LA_CLAVE" in texto or "USUARIO_ASISTENCIA" in texto:
    sys.exit("Quedaron marcadores sin reemplazar en el Caddyfile")
# newline="\n": el archivo debe viajar con saltos de linea de Linux.
open(destino, "w", encoding="utf-8", newline="\n").write(texto)
PY
        chmod 644 /etc/caddy/Caddyfile
        ok "Caddyfile escrito en /etc/caddy/Caddyfile"
    fi

    # Validar SIEMPRE antes de recargar: un error deja los dos sitios sin HTTPS.
    if caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/tmp/caddy-validate.log 2>&1; then
        ok "Caddyfile valido"
    else
        rojo "El Caddyfile NO es valido:"
        tail -5 /tmp/caddy-validate.log
        exit 1
    fi
    systemctl reload caddy 2>/dev/null || systemctl restart caddy
    ok "Caddy recargado"

    # --- DuckDNS: token y subdominios ---
    if [ -f "$DUCKDNS_ENV" ] && ! grep -q 'pon-aqui-el-token' "$DUCKDNS_ENV"; then
        ok "Ya existe $DUCKDNS_ENV (no se toca)"
    else
        local token nombres
        preguntar_clave "Token de DuckDNS (no se muestra ni se guarda en el proyecto)"
        token="$REPUESTA"
        nombres="${dominio_flota%%.*} ${dominio_asistencia%%.*}"
        umask 077
        cat > "$DUCKDNS_ENV" <<TXT
# Configuracion de DuckDNS (solo root).
DUCKDNS_TOKEN=$token
DUCKDNS_DOMINIOS="$nombres"
TXT
        umask 022
        chmod 600 "$DUCKDNS_ENV"
        unset token
        ok "Token guardado en $DUCKDNS_ENV (modo 600)"
    fi

    systemctl daemon-reload
    systemctl enable --now duckdns.timer >/dev/null 2>&1
    if systemctl start duckdns.service; then
        systemctl is-active --quiet duckdns.timer && ok "DuckDNS actualiza la IP cada 5 minutos"
    else
        avisa "duckdns.service fallo: journalctl -u duckdns -n 20"
    fi
}

# ===========================================================================
# PASO 10. Verificacion final
# ===========================================================================
paso10() {
    titulo 10 "Verificacion final"

    local servicio mal=0
    for servicio in miflota asistencia caddy; do
        if systemctl is-active --quiet "$servicio"; then
            ok "$servicio activo"
        else
            rojo "$servicio NO esta activo"
            mal=1
        fi
    done

    local temporizadores
    temporizadores="$(systemctl list-timers 'miflota-*' duckdns.timer --no-legend 2>/dev/null | grep -c 'timer' || true)"
    if [ "${temporizadores:-0}" -ge 5 ]; then
        ok "$temporizadores temporizadores programados"
    else
        avisa "Solo ${temporizadores:-0} temporizadores visibles (se esperan 5)"
        mal=1
    fi

    if [ "$(timedatectl show -p Timezone --value)" = "America/Bogota" ]; then
        ok "Zona horaria America/Bogota"
    else
        rojo "Zona horaria distinta de America/Bogota"
        mal=1
    fi

    if curl -fsS --max-time 10 http://127.0.0.1:8020/cuenta/login/ >/dev/null; then
        ok "Flota responde por dentro (8020)"
    else
        rojo "Flota no responde por dentro"
        mal=1
    fi

    if curl -fsS --max-time 10 http://127.0.0.1:8050/api/health >/dev/null; then
        ok "Asistencia responde por dentro (8050)"
    else
        rojo "Asistencia no responde por dentro"
        mal=1
    fi

    local dominio
    for dominio in "$(valor_env ALLOWED_HOSTS)" "asistencia.duckdns.org"; do
        [ -n "$dominio" ] || continue
        if getent hosts "$dominio" >/dev/null 2>&1; then
            ok "$dominio resuelve en DNS"
        else
            avisa "$dominio todavia no resuelve (DuckDNS tarda un minuto)"
        fi
    done

    cat <<TXT

   Comprobaciones que se hacen desde el navegador (no desde aqui):
     - https://<dominio-flota>/      abre el login
     - https://<dominio-asistencia>/ pide usuario y clave
     - el candado del navegador muestra certificado valido

   CUENTAS DE ACCESO (la base nueva nace sin usuarios):
     El instalador NO crea contraseñas: se escriben por teclado, dos veces,
     sin quedar en el historial. Ejecuta una vez por cuenta:

       sudo -H -u $USUARIO_FLOTA bash -lc \\
         "cd '$RUTA_APP' && .venv/bin/python manage.py crear_cuentas_iniciales \\
          --documento CEDULA --nombres Ana --apellidos Rojas \\
          --email ana@ejemplo.com --rol superadmin"

     --rol superadmin  -> superadministrador (todo el sistema)
     --rol admin       -> administrador (operacion diaria, sin maestros)

     El comando es idempotente: si la cedula ya existe, no cambia nada.
     Se necesitan 2 superadministradores y 1 administrador como minimo.

   Si algo falla:
     journalctl -u miflota -n 30
     journalctl -u asistencia -n 30
     journalctl -u caddy -n 30
TXT

    if [ "$mal" -eq 0 ]; then
        verde "\n   Instalacion terminada sin errores detectados."
    else
        rojo "\n   Instalacion terminada CON avisos: revisa las lineas en rojo."
        return 1
    fi
}

# ===========================================================================
# Modo --comprobar: solo lectura
# ===========================================================================
modo_comprobar() {
    titulo 0 "Revision sin cambios (--comprobar)"
    local problemas=0

    if [ "$(id -u)" -ne 0 ]; then
        avisa "Sin sudo se revisa menos (no se pueden leer algunos archivos)."
    fi

    [ -f "$RUTA_APP/manage.py" ]        && ok "Flota subida"      || { rojo "Falta $RUTA_APP/manage.py"; problemas=1; }
    [ -f "$RUTA_ASISTENCIA/programa/app.py" ] && ok "Asistencia subida" || { rojo "Falta $RUTA_ASISTENCIA/programa/app.py"; problemas=1; }
    [ -x "$RUTA_APP/.venv/bin/python" ] && ok "Venv de flota"      || { avisa "Sin venv de flota (paso 4)"; problemas=1; }
    [ -x "$RUTA_ASISTENCIA/venv/bin/python" ] && ok "Venv de asistencia" || { avisa "Sin venv de asistencia (paso 4)"; problemas=1; }
    [ -f "$RUTA_APP/.env" ]             && ok ".env de flota"      || { avisa "Sin .env (paso 5)"; problemas=1; }
    [ -f "$DUCKDNS_ENV" ]               && ok "duckdns.env"        || { avisa "Sin duckdns.env (paso 9)"; problemas=1; }

    if [ -f /etc/caddy/Caddyfile ]; then
        if grep -qE 'HASH_DE_LA_CLAVE|USUARIO_ASISTENCIA|correo@ejemplo\.com' /etc/caddy/Caddyfile; then
            rojo "El Caddyfile conserva marcadores sin reemplazar"
            problemas=1
        elif caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1; then
            ok "Caddyfile valido"
        else
            rojo "El Caddyfile no valida"
            problemas=1
        fi
    else
        avisa "Sin /etc/caddy/Caddyfile (paso 9)"
        problemas=1
    fi

    local servicio
    for servicio in miflota asistencia caddy postgresql; do
        systemctl is-active --quiet "$servicio" 2>/dev/null && ok "$servicio activo" || { avisa "$servicio inactivo"; problemas=1; }
    done

    [ "$problemas" -eq 0 ] && verde "\n   Todo lo revisado esta en orden." || rojo "\n   Hay puntos pendientes (ver arriba)."
    return 0
}

# ===========================================================================
# Ejecucion
# ===========================================================================
if [ "$COMPROBAR" -eq 1 ]; then
    modo_comprobar
    exit 0
fi

case "$DESDE" in
    1|2|3|4|5|6|7|8|9|10) ;;
    *) mata "El paso debe estar entre 1 y 10." ;;
esac

for numero in $(seq "$DESDE" "$HASTA"); do
    "paso${numero}"
done

verde "\nListo. Si quieres revisar el estado mas tarde: sudo ./instalar.sh --comprobar"
