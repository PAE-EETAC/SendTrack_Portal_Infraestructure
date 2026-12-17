#!/usr/bin/env bash
set -Eeuo pipefail
# shellcheck source=common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
require_tools kubectl openssl jq
existing=$(kube -n "$NAMESPACE" get secret odoo-local --ignore-not-found -o name)
if [[ -n "$existing" ]]; then
    printf 'El Secret odoo-local ya existe; se conserva.\n'
    exit 0
fi
password=$(openssl rand -base64 32)
admin_password=$(openssl rand -base64 32)
jwt_secret=$(openssl rand -base64 32)
config=$(printf '[options]\naddons_path = /mnt/extra-addons\ndata_dir = /var/lib/odoo\ndbfilter = ^odoo$\nlist_db = False\nadmin_passwd = %s\njwt_secret = %s\n' "$admin_password" "$jwt_secret")
# Los valores viajan por stdin, no como argumentos visibles en la lista de procesos.
if ! printf '%s\0%s\0' "$password" "$config" | jq -Rs '
    split("\u0000") | {
        apiVersion:"v1", kind:"Secret",
        metadata:{name:"odoo-local", namespace:"sendtrack"},
        stringData:{"db-password":.[0], "odoo.conf":.[1]}
    }' | kube -n "$NAMESPACE" create -f - >/dev/null 2>&1; then
    fail 'No se pudo crear el Secret odoo-local.'
fi
unset password admin_password jwt_secret config
printf 'Secret odoo-local creado.\n'
