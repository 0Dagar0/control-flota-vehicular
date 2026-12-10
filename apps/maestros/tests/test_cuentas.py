"""Pruebas de las cuentas de administración: activar, desactivar y guardas.

Cubren los dos huecos detectados el 2026-12-09:
1. El formulario de usuarios no permitía desactivar una cuenta desde la app.
2. Dar de baja a un conductor no cerraba su acceso al sistema.
"""

from datetime import timedelta

import pytest
from django.urls import reverse
from django.utils import timezone

from apps.flota.models import Conductor
from apps.maestros.forms import UsuarioForm
from apps.usuarios.models import Usuario

CLAVE = "ClaveSegura2026"


@pytest.fixture
def superadmin(db):
    return Usuario.objects.create_superuser(
        documento="900100100",
        email="jefe@ejemplo.com",
        password=CLAVE,
        first_name="Sara",
        last_name="Jefe",
    )


@pytest.fixture
def admin(db):
    return Usuario.objects.create_user(
        documento="800200200",
        email="ana@ejemplo.com",
        password=CLAVE,
        first_name="Ana",
        last_name="Rojas",
        rol=Usuario.Rol.ADMIN,
    )


@pytest.fixture
def conductor(db):
    usuario = Usuario.objects.create_user(
        documento="700300300",
        email="carlos@ejemplo.com",
        password=CLAVE,
        first_name="Carlos",
        last_name="Perez",
        rol=Usuario.Rol.CONDUCTOR,
    )
    return Conductor.objects.create(
        usuario=usuario,
        licencia_categoria=Conductor.CategoriaLicencia.C1,
        licencia_vencimiento=timezone.localdate() + timedelta(days=200),
        contacto_emergencia_nombre="Marta Perez",
        contacto_emergencia_telefono="3009999999",
    )


def datos_usuario(**cambios):
    """Datos mínimos que espera UsuarioForm."""
    datos = {
        "documento": "800200200",
        "first_name": "Ana",
        "last_name": "Rojas",
        "email": "ana@ejemplo.com",
        "telefono": "",
        "rol": Usuario.Rol.ADMIN,
        "telegram_chat_id": "",
        "activo": True,
        "password1": CLAVE,
        "password2": CLAVE,
    }
    datos.update(cambios)
    return datos


def test_crear_usuario_inactivo_no_le_permite_entrar(client, superadmin):
    client.force_login(superadmin)
    datos = datos_usuario(
        documento="800300300",
        email="nuevo@ejemplo.com",
        first_name="Nuevo",
        last_name="Admin",
    )
    datos.pop("activo")  # la casilla llega desmarcada

    respuesta = client.post(reverse("maestros:usuario_nuevo"), datos)
    assert respuesta.status_code == 302

    creado = Usuario.objects.get(documento="800300300")
    assert creado.is_active is False
    # Un usuario desactivado no puede iniciar sesión.
    assert client.login(documento=creado.documento, password=CLAVE) is False


def test_editar_usuario_lo_desactiva_y_le_cierra_el_acceso(client, superadmin, admin):
    client.force_login(superadmin)
    datos = datos_usuario(activo=False)
    datos.pop("activo")

    respuesta = client.post(reverse("maestros:usuario_editar", args=[admin.pk]), datos)
    assert respuesta.status_code == 302

    admin.refresh_from_db()
    assert admin.is_active is False
    assert client.login(documento=admin.documento, password=CLAVE) is False


def test_no_puede_desactivar_su_propia_cuenta(client, superadmin):
    client.force_login(superadmin)
    datos = datos_usuario(
        documento=superadmin.documento,
        email=superadmin.email,
        rol=Usuario.Rol.SUPERADMIN,
    )
    datos.pop("activo")

    respuesta = client.post(reverse("maestros:usuario_editar", args=[superadmin.pk]), datos)

    assert respuesta.status_code == 200  # el formulario vuelve con el error
    assert "No puedes desactivar tu propia cuenta" in respuesta.content.decode()
    superadmin.refresh_from_db()
    assert superadmin.is_active is True


def test_el_formulario_no_deja_el_sistema_sin_superadmin_activo(superadmin, admin):
    """Defensa en profundidad: aunque quien edite no sea el propio superadmin."""
    datos = datos_usuario(rol=Usuario.Rol.SUPERADMIN)
    datos.pop("activo")

    form = UsuarioForm(data=datos, usuario=superadmin, actor=admin)

    assert form.is_valid() is False
    assert "Debe quedar al menos un superadministrador activo" in str(form.errors["activo"])


def test_la_baja_del_conductor_tambien_cierra_su_acceso(client, superadmin, conductor):
    client.force_login(superadmin)
    respuesta = client.post(
        reverse("maestros:conductor_baja", args=[conductor.pk]),
        {"fecha_baja": timezone.localdate().isoformat(), "motivo_baja": "Renuncia"},
    )
    assert respuesta.status_code == 302

    conductor.refresh_from_db()
    conductor.usuario.refresh_from_db()
    assert conductor.activo is False
    assert conductor.usuario.is_active is False
    assert client.login(documento=conductor.usuario.documento, password=CLAVE) is False
