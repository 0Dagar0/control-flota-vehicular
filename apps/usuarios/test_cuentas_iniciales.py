"""Pruebas del comando que crea cuentas en una instalación nueva."""

import pytest
from django.core.management import call_command
from django.core.management.base import CommandError

from apps.usuarios.models import Usuario

CLAVE = "ClaveSegura2026"


@pytest.fixture
def clave_por_teclado(monkeypatch):
    """Simula las dos preguntas de contraseña sin abrir una terminal."""

    monkeypatch.setattr(
        "apps.usuarios.management.commands.crear_cuentas_iniciales.getpass.getpass",
        lambda _texto="": CLAVE,
    )


def crear(documento="900100100", email="jefe@ejemplo.com", rol="superadmin"):
    call_command(
        "crear_cuentas_iniciales",
        documento=documento,
        nombres="Sara",
        apellidos="Jefe",
        email=email,
        rol=rol,
        verbosity=0,
    )


def test_crea_un_superadmin_que_puede_entrar(clave_por_teclado, db):
    crear()

    usuario = Usuario.objects.get(documento="900100100")
    assert usuario.rol == Usuario.Rol.SUPERADMIN
    assert usuario.is_active is True
    assert usuario.check_password(CLAVE) is True


def test_es_idempotente_y_no_toca_la_cuenta_existente(clave_por_teclado, db):
    crear()
    usuario = Usuario.objects.get(documento="900100100")
    usuario.telefono = "3001112233"
    usuario.save()

    crear(email="otro@ejemplo.com", rol="admin")

    assert Usuario.objects.count() == 1
    usuario.refresh_from_db()
    assert usuario.rol == Usuario.Rol.SUPERADMIN  # no se degradó
    assert usuario.telefono == "3001112233"
    assert usuario.check_password(CLAVE) is True


def test_rechaza_un_correo_ya_usado(clave_por_teclado, db):
    crear()

    with pytest.raises(CommandError, match="correo electrónico ya está en uso"):
        crear(documento="800200200", email="jefe@ejemplo.com", rol="admin")


def test_rechaza_una_clave_debil(db, monkeypatch):
    monkeypatch.setattr(
        "apps.usuarios.management.commands.crear_cuentas_iniciales.getpass.getpass",
        lambda _texto="": "1234567890",
    )

    with pytest.raises(CommandError):
        crear()

    assert Usuario.objects.count() == 0
