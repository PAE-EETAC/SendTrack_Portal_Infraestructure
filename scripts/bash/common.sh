#!/usr/bin/env bash
# Funciones compartidas; este archivo se carga con source, no se ejecuta solo.
set -Eeuo pipefail
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
TOOLS_DIRECTORY="$REPO_ROOT/.tools/bin"
export PATH="$TOOLS_DIRECTORY:$PATH"
KUBE_CONTEXT=k3d-sendtrack
NAMESPACE=sendtrack
# shellcheck source=../../bootstrap/versions.env
source "$REPO_ROOT/bootstrap/versions.env"
export K3D_VERSION KUBECTL_VERSION ARGOCD_VERSION KUBE_CONTEXT NAMESPACE
trap 'printf "ERROR en %s, linea %s. No se han borrado datos del cluster.\n" "${BASH_SOURCE[0]}" "$LINENO" >&2' ERR

fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
require_tools() {
    local tool
    for tool in "$@"; do
        command -v "$tool" >/dev/null || fail "Falta $tool. Ejecuta bash scripts/bash/setup.sh."
    done
}
kube() { kubectl --context "$KUBE_CONTEXT" --request-timeout=30s "$@"; }
assert_docker() {
    require_tools docker k3d kubectl
    [[ $(docker info --format '{{.OSType}}') == linux ]] || fail 'Docker debe estar arrancado con contenedores Linux.'
}
service_image() {
    local image
    image=$(sed -nE 's/^[[:space:]]*image: (sendtrack-[[:alnum:]-]+:[0-9a-f]{7,40})[[:space:]]*$/\1/p' "$REPO_ROOT/k8s/$1/resources.yaml")
    [[ -n "$image" && "$image" != *$'\n'* ]] || fail "Falta una imagen con commit para $1."
    printf '%s\n' "$image"
}
service_repo() {
    case "$1" in
        odoo) printf '%s/SendTrack-Odoo-Addons\n' "$(dirname "$REPO_ROOT")" ;;
        pricing) printf '%s/SendTrack-Pricing-Service\n' "$(dirname "$REPO_ROOT")" ;;
        tracking) printf '%s/SendTrack_Redis\n' "$(dirname "$REPO_ROOT")" ;;
        *) fail "Servicio desconocido: $1" ;;
    esac
}
validate_sources() {
    local service repo image
    require_tools git
    for service in pricing odoo tracking; do
        repo=$(service_repo "$service")
        image=$(service_image "$service")
        [[ -d "$repo/.git" || -f "$repo/.git" ]] || fail "Falta el repositorio $repo."
        git -C "$repo" cat-file -e "${image##*:}^{commit}" || fail "Falta el commit ${image##*:} en $repo. Ejecuta git fetch en ese repositorio."
    done
}
