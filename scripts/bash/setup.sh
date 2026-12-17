#!/usr/bin/env bash
set -Eeuo pipefail
# shellcheck source=common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
[[ $(uname -s) == Linux ]] || fail 'Este instalador es para Linux. En Windows usa scripts/powershell/setup.ps1.'
TOOLS_ONLY=false
case "${1:-}" in
    '') ;;
    --tools-only) TOOLS_ONLY=true ;;
    *) fail 'Uso: bash scripts/bash/setup.sh [--tools-only]' ;;
esac
sudo_command=()
if (( EUID != 0 )); then sudo_command=(sudo); fi
missing=false
for tool in curl git jq openssl tar sha256sum; do
    if ! command -v "$tool" >/dev/null; then missing=true; fi
done
if "$missing"; then
    command -v apt-get >/dev/null || fail 'Instala curl, git, jq, openssl, tar y coreutils con el gestor de tu distribucion.'
    "${sudo_command[@]}" apt-get update
    "${sudo_command[@]}" apt-get install -y ca-certificates curl git jq openssl tar coreutils
fi
case "$(uname -m)" in
    x86_64) arch=amd64 ;;
    aarch64|arm64) arch=arm64 ;;
    *) fail 'Se requiere Linux x86-64 o ARM64.' ;;
esac
mkdir -p "$TOOLS_DIRECTORY"
install_tool() (
    tool=$1
    if command -v "$tool" >/dev/null; then
        printf '%s ya esta disponible; se conserva.\n' "$tool"
        exit 0
    fi
    work=$(mktemp -d "$TOOLS_DIRECTORY/install.XXXXXX")
    trap 'rm -rf -- "$work"' EXIT
    if [[ "$tool" == k3d ]]; then
        asset="k3d-linux-$arch"
        base="https://github.com/k3d-io/k3d/releases/download/$K3D_VERSION"
        curl --fail --location --retry 2 --connect-timeout 15 --max-time 180 "$base/$asset" -o "$work/binary"
        curl --fail --location --retry 2 --connect-timeout 15 --max-time 60 "$base/checksums.txt" -o "$work/checksums"
        checksum=$(awk -v asset="$asset" '{n=split($2,p,"/"); if(p[n]==asset) print $1}' "$work/checksums")
    else
        url="https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/$arch/kubectl"
        curl --fail --location --retry 2 --connect-timeout 15 --max-time 180 "$url" -o "$work/binary"
        checksum=$(curl --fail --location --retry 2 --connect-timeout 15 --max-time 60 "$url.sha256")
    fi
    [[ "$checksum" =~ ^[0-9a-fA-F]{64}$ ]] || fail "SHA256 no valido o no encontrado para $tool."
    printf '%s  %s\n' "$checksum" "$work/binary" | sha256sum --check --status
    chmod +x "$work/binary"
    mv -- "$work/binary" "$TOOLS_DIRECTORY/$tool"
    printf '%s instalado en %s.\n' "$tool" "$TOOLS_DIRECTORY"
)
install_tool k3d
install_tool kubectl
if ! "$TOOLS_ONLY"; then
    if ! command -v docker >/dev/null; then
        if grep -qi microsoft /proc/sys/kernel/osrelease; then
            fail 'En WSL instala Docker Desktop en Windows y activa la integracion con esta distribucion.'
        fi
        # shellcheck disable=SC1091
        source /etc/os-release
        [[ "$ID" == ubuntu || "$ID" == debian ]] || fail 'Instala Docker segun tu distribucion y repite setup.sh.'
        "${sudo_command[@]}" apt-get update
        "${sudo_command[@]}" apt-get install -y docker.io
        if command -v systemctl >/dev/null; then "${sudo_command[@]}" systemctl start docker; fi
    fi
    if ! docker info >/dev/null 2>&1; then
        fail 'Docker no es accesible. Arranca Docker y comprueba los permisos. En Linux puede hacer falta pertenecer al grupo docker y volver a iniciar sesion.'
    fi
    assert_docker
fi
printf 'Herramientas preparadas. No se ha creado ni arrancado el cluster.\n'
