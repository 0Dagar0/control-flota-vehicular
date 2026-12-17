# Despliegue de la v1.0 (24/7)

Estado: **en curso desde el 5/12/2026**. La opción A (PC + Cloudflare Tunnel) quedó
**descartada** porque contradice el contrato (prohíbe usar el PC local para producción) y el
requisito de 24/7 sin depender del PC.

> **Actualización 16/12/2026:** la cuenta de Oracle ya se creó el 6/12 (región São Paulo),
> pero la instancia ARM sigue sin asignarse por falta de capacidad (`Out of host capacity`,
> 117 intentos). El 13/12 el dueño decidió **OVHcloud VPS-1 2027**; el 16/12 el VPS-1 apareció
> **no disponible** en el configurador. Se evalúa **OVHcloud VPS-2 2027** (4 vCore, 8 GB RAM,
> 75 GB NVMe, desde USD 8,50/mes + IVA) como reemplazo. El plan de Oracle queda como respaldo
> histórico; el instalador de `deploy/` sirve para cualquier VPS Ubuntu 24.04.

Paso previo (5/12/2026): confirmar con el banco que la Visa débito permite compras
internacionales, tener **~COP 20.000 disponibles** para la autorización temporal de ~USD 1 y
averiguar si la verificación 3DS usa PIN o código SMS. **No asumir que funciona «sin PIN»**.

 Lo ya instalado (`waitress`, `whitenoise`, ajustes HTTPS y `collectstatic`) se aprovecha igual en
el VPS. El `chat_id` del superadministrador quedó guardado en la base real; la enseñanza de las dos
vías sigue pendiente (#41).

**Corrección del 29/11:** el límite Always Free ARM es **2 OCPU / 12 GB** (Oracle lo redujo en
2026). No hace falta comprar dominio: el HTTPS con Let's Encrypt exige un nombre, y un subdominio
gratuito de DuckDNS lo proporciona. El correo SMTP y PostgreSQL **no** necesitan dominio; la base
de datos no se expone a Internet.

## 1. Prueba previa (ya completada)

Antes de publicar se creó un aviso de prueba en la base real, solo para el superadministrador
y solo por los canales **app** y **correo**:

- `enviar_notificaciones` → **2 enviadas, 0 errores**.
- Bandeja `/notificaciones/` → HTTP 200; detalle `/notificaciones/1/` → HTTP 200.
- El canal app queda visible en la bandeja; el correo sale por el SMTP real.

Telegram y Web Push **no** se probaron de extremo a extremo. El `chat_id` del superadministrador
ya quedó guardado en la base real (25/11), pero falta activar una suscripción en un navegador.
Por eso Web Push seguirá marcando error hasta que se configure. Las notificaciones críticas no
se pueden silenciar (R15), así que seguirán intentando los 4 canales.

## 2. Qué significa 24/7

El programa debe ejecutarse en una máquina que esté siempre encendida. Las tareas `MiFlota-*`
de este PC funcionan, pero **se detienen al apagar la computadora** y están prohibidas para
producción por el contrato. Por eso el destino es un VPS en la nube.

| Opción | Descripción | Estado |
|---|---|---|
| ~~A: PC + Cloudflare Tunnel~~ | El PC sigue ejecutando el programa con un túnel HTTPS | **Descartada el 29/11** |
| **B: VPS Oracle Cloud Always Free** | Servidor ARM en la nube, 2 OCPU / 12 GB, USD 0/mes | **Elegida por el dueño** |
| B alternativo: Hetzner CX22 | VPS pagado, ~USD 4,5/mes | Plan de respaldo si la tarjeta no sirve |

## 3. Plan para la opción B (Oracle + DuckDNS)

1. **Cuenta y tarjeta.** Verificar con el banco que la Visa débito funciona sin PIN y con compras
   internacionales; tener ~COP 20.000 disponibles. Oracle aplica una autorización temporal de
   ~USD 1 que el banco devuelve en 3 a 5 días (no es un cargo).
2. **Región:** São Paulo. Es la «home region» y no se puede cambiar después.
3. **Instancia:** Ubuntu 24.04 ARM, forma VM.Standard.A1.Flex con 2 OCPU / 12 GB y disco de 50 GB.
   Si aparece «Out of capacity», reintentar o elegir otra región.
4. **Red:** abrir los puertos 80 y 443 **tanto** en la Security List de Oracle **como** en el
   cortafuegos del sistema. Reservar la IP pública.
5. **Aplicación:** Python 3.14, PostgreSQL 18, entorno virtual con `requirements.txt`, `.env`
   nuevo con secretos propios (no copiar el de este PC) y `collectstatic`.
6. **HTTPS:** subdominio `miflota.duckdns.org` apuntando a la IP y Caddy como proxy inverso con
   certificado Let's Encrypt automático.
7. **Procesos:** servicio `systemd` para `waitress` y tres temporizadores `systemd` (cola cada
   minuto, resumen 07:00, inspecciones 12:00).
8. **Respaldo:** `pg_dump` diario a las 2:00 AM hacia Cloudflare R2 o Backblaze B2 (S3-compatible,
   gratis hasta 10 GB) y prueba de restauración, como exige el contrato.
9. **Verificación:** abrir `https://miflota.duckdns.org/`, revisar `/notificaciones/`, enviar
   correo y Telegram de prueba y activar Web Push desde el celular.

## 4. Dependencias instaladas y verificadas

El dueño autorizó la instalación el 25/11. Quedaron fijadas en `requirements.txt`:

```text
waitress==3.0.2
whitenoise==6.12.0
```

WhiteNoise quedó en `MIDDLEWARE` y `collectstatic` ya se ejecutó (134 archivos). Prueba real
con `waitress-serve --host=127.0.0.1 --port=8020 config.wsgi:application`: HTTP 200 en `/`,
`/static/css/mi-flota.css`, `/static/manifest.webmanifest`, `/sw.js` y `/notificaciones/`.

## 5. Estado de las decisiones

1. ✅ Opción A **descartada** el 29/11; destino: VPS Oracle Always Free en São Paulo.
2. ✅ Instalación de `waitress` y `whitenoise` autorizada y ejecutada (se aprovecha en el VPS).
3. ✅ `chat_id` guardado en la base real; la enseñanza sigue pospuesta (#41).
4. ✅ Subdominio gratuito DuckDNS en lugar de dominio de pago.
5. ✅ Tareas `MiFlota-*` sin ventana visible en este PC (`Hidden=True` + lanzador VBS;
   verificado `LastTaskResult=0` y consola no visible).
6. ⏳ En pausa: validar la tarjeta con el banco y conseguir ~COP 20.000; luego crear la cuenta.
7. ⏳ Pendiente en el VPS: instancia, Caddy, temporizadores `systemd`, respaldos y Web Push real.
