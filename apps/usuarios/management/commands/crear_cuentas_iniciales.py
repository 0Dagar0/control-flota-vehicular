"""Crea las cuentas de administración de una instalación nueva (idempotente).

Uso en el servidor, una vez por cuenta:

    manage.py crear_cuentas_iniciales --documento 12345678 \\
        --nombres Ana --apellidos Rojas --email ana@ejemplo.com --rol admin

La contraseña **se escribe dos veces por teclado**: no se pasa por la línea de
comandos (quedaría visible en el historial del proceso) y no se imprime.

Si la cuenta ya existe, no se toca nada: ni el rol, ni el correo, ni la
contraseña. Por eso el comando se puede ejecutar varias veces sin riesgo.
"""

import getpass

from django.contrib.auth.password_validation import validate_password
from django.core.exceptions import ValidationError
from django.core.management.base import BaseCommand, CommandError

from apps.usuarios.models import Usuario


class Command(BaseCommand):
    help = "Crea un superadministrador o administrador sin duplicar cuentas."

    def add_arguments(self, parser):
        parser.add_argument("--documento", required=True, help="cédula; será el usuario")
        parser.add_argument("--nombres", required=True)
        parser.add_argument("--apellidos", required=True)
        parser.add_argument("--email", required=True)
        parser.add_argument("--telefono", default="")
        parser.add_argument(
            "--rol",
            choices=[Usuario.Rol.ADMIN, Usuario.Rol.SUPERADMIN],
            default=Usuario.Rol.ADMIN,
            help="admin (por defecto) o superadmin",
        )
        parser.add_argument(
            "--telegram",
            default="",
            help="chat de Telegram opcional para las notificaciones",
        )

    def handle(self, *args, **opciones):
        documento = opciones["documento"].strip()
        email = opciones["email"].strip().lower()

        existente = Usuario.objects.filter(documento=documento).first()
        if existente:
            estado = "activa" if existente.is_active else "inactiva"
            self.stdout.write(
                self.style.WARNING(
                    f"La cuenta {documento} ya existe ({estado}). No se modifica."
                )
            )
            return

        if Usuario.objects.filter(email__iexact=email).exists():
            raise CommandError("Ese correo electrónico ya está en uso por otra cuenta.")

        borrador = Usuario(
            documento=documento,
            first_name=opciones["nombres"].strip(),
            last_name=opciones["apellidos"].strip(),
            email=email,
        )
        clave = self._pedir_clave(borrador)

        usuario = Usuario.objects.create_user(
            documento=documento,
            email=email,
            password=clave,
            first_name=borrador.first_name,
            last_name=borrador.last_name,
            telefono=opciones["telefono"].strip(),
            rol=opciones["rol"],
            telegram_chat_id=opciones["telegram"].strip(),
        )
        self.stdout.write(
            self.style.SUCCESS(
                f"Cuenta creada: {usuario.get_full_name()} "
                f"({usuario.documento}) con rol {usuario.get_rol_display()}. "
                "El acceso es con la cédula."
            )
        )

    def _pedir_clave(self, borrador: Usuario) -> str:
        """Pide la contraseña dos veces y la valida sin mostrarla."""
        primera = getpass.getpass("Contraseña: ")
        segunda = getpass.getpass("Repite la contraseña: ")
        if primera != segunda:
            raise CommandError("Las contraseñas no coinciden.")
        try:
            validate_password(primera, user=borrador)
        except ValidationError as error:
            raise CommandError(" ".join(error.messages)) from error
        return primera
