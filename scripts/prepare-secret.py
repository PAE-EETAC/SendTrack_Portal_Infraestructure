#!/usr/bin/env python3
"""Create the local Odoo Secret if absent; requires an existing namespace."""

import base64
import json
import secrets
import subprocess
import sys


CONTEXT = "k3d-sendtrack"
NAMESPACE = "sendtrack"
SECRET_NAME = "odoo-local"


def new_password():
    return base64.b64encode(secrets.token_bytes(32)).decode("ascii")


def main():
    kubectl = ["kubectl", "--context", CONTEXT, "-n", NAMESPACE]
    try:
        existing = subprocess.run(
            kubectl + ["get", "secret", SECRET_NAME, "--ignore-not-found", "-o", "name"],
            capture_output=True,
            text=True,
            check=False,
        )
        if existing.returncode != 0:
            print("No se pudo consultar el secreto de Odoo.", file=sys.stderr)
            return 1
        if existing.stdout.strip():
            print("El secreto de Odoo ya existe; se conserva sin cambios.")
            return 0

        config = (
            "[options]\n"
            "addons_path = /mnt/extra-addons\n"
            "data_dir = /var/lib/odoo\n"
            "dbfilter = ^odoo$\n"
            "list_db = False\n"
            f"admin_passwd = {new_password()}\n"
            f"jwt_secret = {new_password()}\n"
        )
        secret = {
            "apiVersion": "v1",
            "kind": "Secret",
            "metadata": {"name": SECRET_NAME, "namespace": NAMESPACE},
            "stringData": {"db-password": new_password(), "odoo.conf": config},
        }
        created = subprocess.run(
            kubectl + ["create", "-f", "-"],
            input=json.dumps(secret),
            capture_output=True,
            text=True,
            check=False,
        )
        if created.returncode != 0:
            # Avoid printing server responses that might include Secret data.
            print("No se pudo crear el secreto de Odoo.", file=sys.stderr)
            return 1
        print("Secreto de Odoo creado correctamente.")
        return 0
    except FileNotFoundError:
        print("No se encuentra kubectl en PATH.", file=sys.stderr)
        return 1
    except OSError:
        print("No se pudo ejecutar kubectl.", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
