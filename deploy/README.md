# Despliegue en un VPS Ubuntu 24.04 (Oracle u OVH)

Archivos de configuración listos para un servidor Ubuntu 24.04 (originalmente
probados para Oracle Always Free ARM; sirven para cualquier VPS Ubuntu 24.04,
incluido OVHcloud VPS-2 2027 en x86_64). Complementa a `docs/DESPLIEGUE.md`.

## Qué hay en esta carpeta

| Archivo | Para qué sirve |
|---|---|
| `instalar.sh` | **Instalador único**: hace los pasos 1 a 10 de esta guía |
| `Caddyfile` | HTTPS y proxy inverso de los dos programas |
| `produccion.env.example` | Plantilla del `.env` de flota (sin secretos reales) |
| `duckdns.env.example` | Token y subdominios de DuckDNS |
| `systemd/miflota.service` | Django con waitress en `127.0.0.1:8020` |
| `systemd/asistencia.service` | Programa de asistencia en `127.0.0.1:8050` |
| `systemd/miflota-cola.*` | Cola de notificaciones cada minuto |
| `systemd/miflota-resumen.*` | Resumen diario a las 07:00 (Colombia) |
| `systemd/miflota-inspecciones.*` | Inspecciones pendientes a las 12:00 (Colombia) |
| `systemd/miflota-respaldo.*` | Respaldo diario a las 02:00 (Colombia) |
| `systemd/duckdns.*` | Actualiza la IP pública cada 5 minutos |
| `scripts/respaldo.sh` | Volcado de PostgreSQL + copia de SQLite |
| `scripts/duckdns.sh` | Llamada a la API de DuckDNS |

Los secretos **no** se guardan aquí: van en `/opt/miflota/App/.env`,
`/etc/duckdns/duckdns.env` y en el `Caddyfile` del servidor.

## Instalador automático (camino recomendado)

`instalar.sh` ejecuta los pasos 1 a 10 de esta guía en el orden correcto, con
comprobaciones después de cada uno. Se puede volver a ejecutar sin romper nada.

```bash
cd /opt/miflota/App/deploy     # la carpeta ya está en el servidor tras el rsync
sudo ./instalar.sh             # instala todo
sudo ./instalar.sh --comprobar # solo revisa, no cambia nada
sudo ./instalar.sh --solo 9    # repite un paso concreto (por ejemplo, el 9)
```

Si responde `Permission denied`, es que el `rsync` no conservó el permiso de
ejecución: `sudo bash instalar.sh` funciona igual.

**Antes de lanzarlo** hay que subir los dos programas con `rsync`. El paso 1 lo
comprueba y, si falta algo, imprime el comando exacto que hay que ejecutar en el
PC. El script nunca descarga el código por su cuenta.

Lo que hace cada paso:

| Paso | Contenido |
|---|---|
| 1 | Comprueba root, Ubuntu, arquitectura, disco y que los programas estén subidos |
| 2 | Paquetes, zona horaria `America/Bogota`, puertos 80/443, swap de 2 GB |
| 3 | Usuarios sin consola y carpetas, devolviendo el dueño tras el `rsync` |
| 4 | PostgreSQL 18 (PGDG), venv de flota con `requirements.txt`, venv de asistencia con `openpyxl==3.1.5` |
| 5 | Escribe `.env` con `SECRET_KEY` y clave de base **generadas al azar**; avisa de los tres datos que debe completar el dueño |
| 6 | Crea el usuario y la base de PostgreSQL con la clave del `.env` |
| 7 | `migrate` y `collectstatic` |
| 8 | Servicios y los 4 temporizadores, y prueba que los dos respondan por dentro |
| 9 | Caddy: pide correo, subdominios, usuario y **clave de asistencia por teclado**, genera el hash, escribe el `Caddyfile`, **valida antes de recargar** y configura DuckDNS |
| 10 | Verificación final (servicios, temporizadores, zona horaria, DNS) |

Decisiones de seguridad del script:

- La clave de asistencia y el token de DuckDNS se piden **por teclado y no se
  muestran**; nunca se escriben en el proyecto ni quedan en el historial.
- Si ya existe `.env` o `Caddyfile` configurado, **no los sobrescribe**.
  Para rehacerlos hay que pedirlo con `--reconfigurar`.
- Si el `Caddyfile` resultante no valida, **se detiene antes de recargar** Caddy
  y deja los dos sitios como estaban.


## Cómo conviven los dos programas

| Recurso | Control de flota | Control de asistencia |
|---|---|---|
| Puerto local | `127.0.0.1:8020` | `127.0.0.1:8050` |
| Subdominio | `miflota.duckdns.org` | `asistencia.duckdns.org` |
| Base de datos | PostgreSQL 18, base `mi_flota` | SQLite `control_horario.db` |
| Usuario del sistema | `miflota` | `asistencia` |
| Carpeta | `/opt/miflota/App` | `/opt/asistencia/programa` |
| Acceso | login propio de Django | usuario y clave en Caddy |
| Servicio | `miflota.service` | `asistencia.service` |

No comparten puerto, carpeta, usuario ni base de datos. Caddy es el único que
escucha en 80/443 y decide a cuál ir según el subdominio.

## Paso 0. Conseguir la instancia (aún no existe)

La configuración quedó guardada como **pila de Resource Manager** `flota-servidor`
(`ocid1.ormstack.oc1.sa-saopaulo-1.amaaaaaazyzvcbaafdluiyhv4rb5gfpbkjykfygjpa6jhv354gtwt3kfkgqq`).
El 6/12/2026 el apply falló solo con `Out of host capacity`: São Paulo no tenía ARM libre.

El reintento está automatizado cada 10 minutos con OCI CLI:

| Pieza | Ruta |
|---|---|
| CLI aislado | `P:\Herramientas\oci\venv` |
| Llave de API | `C:\Users\user\.ssh\oci_api_key.pem` (privada, no se comparte) |
| Script | `P:\Herramientas\oci\reintentar-instancia.ps1` |
| Registro | `P:\Herramientas\oci\reintentos.log` |
| Resultado | `P:\Herramientas\oci\estado.json` (IP pública cuando exista) |
| Ver el estado sin abrir la consola | doble clic en `P:\Herramientas\oci\VER-ESTADO.cmd` |

El script no crea nada si la instancia ya existe, no lanza dos applies a la vez y
se niega a ejecutarse si otro quedó a medias. Cuando aparezca la IP, se sigue con
el punto 1 de esta guía.

## Orden de instalación (una sola vez)

> `instalar.sh` hace estos diez pasos automáticamente. Esta sección queda como
> referencia de qué hace cada uno y para repetir algo a mano si hiciera falta.

### 1. Zona horaria y puertos

El programa de asistencia guarda las fechas con la hora **local del servidor**
(`datetime.now()`), no con zona horaria. Si el servidor queda en UTC, las entradas
de después de las 19:00 se registrarían con la fecha del día siguiente. Por eso:

```bash
sudo timedatectl set-timezone America/Bogota
date     # debe mostrar la hora de Colombia
```

En Oracle: **Networking → VCN → Security List** debe permitir `22`, `80` y `443`.
En la máquina, además, el cortafuegos del sistema (las imágenes Ubuntu de Oracle
traen iptables con reglas de rechazo):

```bash
sudo apt install -y iptables-persistent
sudo iptables -I INPUT 1 -m state --state NEW -p tcp --dport 80 -j ACCEPT
sudo iptables -I INPUT 1 -m state --state NEW -p tcp --dport 443 -j ACCEPT
sudo netfilter-persistent save
sudo iptables -L INPUT -n --line-numbers | head
```

### 2. Usuarios y carpetas

```bash
sudo apt update && sudo apt install -y rsync
sudo useradd --system --create-home --shell /usr/sbin/nologin miflota
sudo useradd --system --create-home --shell /usr/sbin/nologin asistencia
sudo mkdir -p /opt/miflota /opt/asistencia /var/backups/miflota /etc/duckdns
sudo chown miflota:miflota /opt/miflota
sudo chown asistencia:asistencia /opt/asistencia
sudo chmod 750 /var/backups/miflota /etc/duckdns
```

### 3. Programas

Desde la carpeta del proyecto en el PC (los comandos se ejecutan en el servidor,
copiando con `scp` o `rsync` desde fuera):

```bash
# Flota: contenido de App/, incluida esta carpeta deploy/.
# Se excluye .env (secretos del PC), db.sqlite3 (base local) y staticfiles.
sudo rsync -a --exclude .venv --exclude __pycache__ --exclude .env \
  --exclude db.sqlite3 --exclude staticfiles App/ /opt/miflota/App/

# Asistencia: el programa va en programa/ y los comprobantes en la carpeta
# HERMANA (el codigo los busca con dirname(BASE_DIR)). No van dentro de programa/.
sudo rsync -a programa/ /opt/asistencia/programa/
sudo rsync -a "comprobantes de nomina/" "/opt/asistencia/comprobantes de nomina/"

# Los archivos copiados como root quedarian sin permiso de escritura para las
# aplicaciones (SQLite, fotos y comprobantes). Hay que devolver el dueno:
sudo chown -R miflota:miflota /opt/miflota/App
sudo chown -R asistencia:asistencia /opt/asistencia
sudo chmod 755 /opt/miflota /opt/asistencia
```

### 4. Entornos virtuales y PostgreSQL 18

Ubuntu 24.04 trae PostgreSQL 16; el proyecto usa **18**, que se instala desde el
repositorio oficial PGDG:

```bash
sudo apt update
sudo apt install -y python3-venv python3-pip sqlite3 curl ca-certificates gpg

# Repositorio oficial de PostgreSQL (PGDG) para Ubuntu 24.04 "noble"
sudo install -d /usr/share/postgresql-common/pgdg
sudo curl -o /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc \
  https://www.postgresql.org/media/keys/ACCC4CF8.asc
echo "deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] https://apt.postgresql.org/pub/repos/apt noble-pgdg main" \
  | sudo tee /etc/apt/sources.list.d/pgdg.list
sudo apt update
sudo apt install -y postgresql-18
```

Entornos virtuales:

```bash
sudo -u miflota python3 -m venv /opt/miflota/App/.venv
sudo -u miflota /opt/miflota/App/.venv/bin/pip install -r /opt/miflota/App/requirements.txt

sudo -u asistencia python3 -m venv /opt/asistencia/venv
sudo -u asistencia /opt/asistencia/venv/bin/pip install "openpyxl==3.1.5"
```

Se fija `openpyxl==3.1.5` para que el servidor tenga la misma versión con la que
se validó en el PC.

Memoria de intercambio (recomendada en 6 GB, por los picos de exportación):

```bash
sudo fallocate -l 2G /swapfile && sudo chmod 600 /swapfile
sudo mkswap /swapfile && sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
free -h
```

`openpyxl` es **obligatorio** para el programa de asistencia: sin él no arranca.

Ubuntu 24.04 usa Python **3.12**. Django 6.1.3 lo soporta; si `pip` se queja de la
versión, detenerse y avisar antes de añadir repositorios de Python.

### 5. Base de datos de flota

```bash
sudo -u postgres psql -c "CREATE USER mi_flota WITH PASSWORD 'clave-larga';"
sudo -u postgres psql -c "CREATE DATABASE mi_flota OWNER mi_flota;"
```

### 6. Configuración y secretos

```bash
sudo cp /opt/miflota/App/deploy/produccion.env.example /opt/miflota/App/.env
sudo chown miflota:miflota /opt/miflota/App/.env
sudo chmod 600 /opt/miflota/App/.env
sudo -u miflota nano /opt/miflota/App/.env
```

Generar una `SECRET_KEY` nueva (no copiar la del PC):

```bash
sudo -u miflota /opt/miflota/App/.venv/bin/python -c \
  "from django.core.management.utils import get_random_string; print(get_random_string(50))"
```

### 7. Preparar Django

```bash
sudo -u miflota bash -c 'cd /opt/miflota/App && .venv/bin/python manage.py migrate'
sudo -u miflota bash -c 'cd /opt/miflota/App && .venv/bin/python manage.py collectstatic --noinput'
```

### 8. Servicios y temporizadores

```bash
sudo cp /opt/miflota/App/deploy/systemd/*.service /etc/systemd/system/
sudo cp /opt/miflota/App/deploy/systemd/*.timer /etc/systemd/system/
sudo chmod +x /opt/miflota/App/deploy/scripts/*.sh
sudo systemctl daemon-reload
sudo systemctl enable --now miflota asistencia
sudo systemctl enable --now miflota-cola.timer miflota-resumen.timer \
  miflota-inspecciones.timer miflota-respaldo.timer duckdns.timer
```

### 9. HTTPS con Caddy

Instalar Caddy desde su repositorio oficial (la versión de Ubuntu es antigua y no
admite la directiva `basic_auth` que protege asistencia):

```bash
sudo apt install -y debian-keyring debian-archive-keyring apt-transport-https
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' \
  | sudo gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' \
  | sudo tee /etc/apt/sources.list.d/caddy-stable.list
sudo apt update && sudo apt install -y caddy
caddy version        # debe ser 2.8 o superior
```

Configurar:

```bash
sudo systemctl enable caddy
sudo cp /opt/miflota/App/deploy/Caddyfile /etc/caddy/Caddyfile
sudo caddy hash-password          # genera el hash para la clave de asistencia
sudo nano /etc/caddy/Caddyfile    # reemplazar correo, subdominios, usuario y hash
sudo caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
sudo systemctl reload caddy
```

**Validar antes de recargar es obligatorio.** El archivo copiado es una plantilla y
**no pasa la validación** mientras conserve los marcadores: `HASH_DE_LA_CLAVE` no es un
hash base64 válido y Caddy responde
`base64-decoding password: illegal base64 data`. Ese error significa que faltó
reemplazar el hash, no que el archivo esté mal escrito. El resultado correcto es
`Valid configuration`.

Caddy pide el certificado a Let's Encrypt la primera vez; necesita que los
subdominios de DuckDNS ya apunten a la IP pública.

### 10. DuckDNS

DuckDNS entrega los subdominios gratuitos y mantiene la IP al día aunque la
instancia cambie de dirección. Los nombres son **únicos en todo el mundo**: si
alguien ya registró `miflota` o `asistencia`, no se pueden usar.

1. Entrar en <https://www.duckdns.org> e identificarse (Google, GitHub o correo).
2. Escribir el nombre, pulsar **add domain** y repetir con el segundo.
   Los nombres se eligen aquí; el valor completo es nombre + `.duckdns.org`.
3. Copiar el **token** que aparece arriba en la página (es uno solo por cuenta).
4. Comprobar en la lista que los dos nombres aparecen en **tu** cuenta.

En el servidor, el paso 9 del instalador pide el token y lo guarda en
`/etc/duckdns/duckdns.env` (modo 600). Si se hace a mano:

```bash
sudo cp /opt/miflota/App/deploy/duckdns.env.example /etc/duckdns/duckdns.env
sudo chmod 600 /etc/duckdns/duckdns.env
sudo nano /etc/duckdns/duckdns.env      # token y nombres, sin .duckdns.org
sudo systemctl start duckdns.service && journalctl -u duckdns -n 20
```

Debe responder `miflota.duckdns.org -> OK`. Si responde `KO`, el token no es de
la cuenta dueña de ese nombre.

**Antes de desplegar, confirmar que los nombres son tuyos.** Desde el PC:

```powershell
P:\Herramientas\duckdns\VERIFICAR-DNS.cmd
```

Muestra a qué IP apunta cada subdominio, si coincide con la del servidor, y si
HTTP y HTTPS responden. Un nombre registrado por otra persona aparece con una IP
ajena; en ese caso hay que elegir otro nombre (por ejemplo
`flotagranjero.duckdns.org`) y volver a ejecutar `instalar.sh --solo 9`.

## Verificación

| Comprobación | Comando o acción | Resultado esperado |
|---|---|---|
| Servicios activos | `systemctl is-active miflota asistencia caddy` | `active` tres veces |
| Caddyfile válido | `sudo caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile` | `Valid configuration` |
| Zona horaria | `timedatectl` | `Time zone: America/Bogota` |
| Dueños de archivos | `ls -ld /opt/asistencia/programa/control_horario.db` | usuario `asistencia` |
| Temporizadores | `systemctl list-timers 'miflota-*' duckdns.timer` | 5 temporizadores |
| Flota por HTTPS | abrir `https://miflota.duckdns.org/` | carga y redirige a login |
| Asistencia por HTTPS | abrir `https://asistencia.duckdns.org/` | pide usuario y clave |
| Respaldo manual | `sudo systemctl start miflota-respaldo.service` | dos archivos en `/var/backups/miflota` |
| Restauración | `pg_restore --list` sobre el `.dump` | lista sin errores |
| Reinicio real | `sudo reboot` y volver a probar | todo arriba sin intervención |
| DNS de los subdominios | `P:\Herramientas\duckdns\VERIFICAR-DNS.cmd` | las dos IP coinciden con la del servidor |
| Estado general sin tocar nada | `sudo ./instalar.sh --comprobar` | todo `OK` |

## Riesgos conocidos de tener los dos en el mismo servidor

1. **SQLite y peticiones simultáneas.** El programa de asistencia usa un solo archivo
   SQLite con servidor multi-hilo. Si dos personas guardan en el mismo instante puede
   aparecer «database is locked». Con 31 empleados y uso por turnos es poco probable;
   si ocurre, se activa el modo WAL en el código (requiere cambio y autorización).
2. **Un solo núcleo (1 OCPU).** Las exportaciones XLSX, PDF y ZIP tardan unos segundos
   y compiten con las demás peticiones. No bloquea, pero conviene subir a 2 OCPU.
3. **Cuenta en free trial.** Al terminar el periodo solo siguen gratis la forma A1 y
   200 GB de disco. No cambiar a formas AMD/Intel ni pasar de ese disco.
4. **Respaldo en el mismo servidor.** Si se pierde el disco, se pierden también las
   copias. La copia externa (R2/B2) sigue pendiente.
5. **Asistencia no tiene login propio.** Su única protección es el usuario y clave de
   Caddy; si alguien quita esa línea del `Caddyfile`, queda pública.
6. **Certificado HTTPS.** Necesita el puerto 80 abierto y que los dos subdominios de
   DuckDNS ya apunten a la IP; si no, Caddy no obtiene el certificado.
7. **Espacio.** Fotos de flota: 338 MB; con comprobantes y respaldos de 14 días el
   consumo crece, pero está lejos de los 50 GB del disco.

## Pendiente al desplegar

1. Migrar los datos reales (no copiar `db.sqlite3` a producción sin revisar).
2. Copia externa del respaldo en Cloudflare R2 o Backblaze B2 (falta configurar).
3. Activar Web Push desde el celular y probar Telegram de extremo a extremo.
4. Cambiar el teléfono del perfil de Oracle al de la empresa.
