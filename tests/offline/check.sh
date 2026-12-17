#!/usr/bin/env bash
# Pruebas de los scripts con ejecutables falsos. No se conecta a servicios reales.
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
for tool in jq tar zip openssl base64; do command -v "$tool" >/dev/null || { echo "Falta $tool" >&2; exit 1; }; done
sandbox=$(mktemp -d)
trap 'rm -rf -- "$sandbox"' EXIT
mkdir -p "$sandbox/repo" "$sandbox/bin" "$sandbox/source" \
    "$sandbox/SendTrack-Odoo-Addons/.git" "$sandbox/SendTrack-Pricing-Service/.git"
cp -R "$ROOT/scripts" "$ROOT/tests" "$ROOT/bootstrap" "$ROOT/k8s" "$ROOT/images" "$sandbox/repo/"
cp "$ROOT/tests/offline/mock-command.sh" "$sandbox/bin/mock-command.sh"
chmod +x "$sandbox/bin/mock-command.sh"
for name in kubectl k3d docker git curl; do ln -s mock-command.sh "$sandbox/bin/$name"; done
export PATH="$sandbox/bin:$PATH"
export MOCK_LOG="$sandbox/commands.jsonl" MOCK_STATE="$sandbox/cluster-state"
export MOCK_ARCHIVE_TAR="$sandbox/source.tar" MOCK_ARCHIVE_ZIP="$sandbox/source.zip"
printf 'FROM scratch\n' > "$sandbox/source/Dockerfile"
tar -cf "$MOCK_ARCHIVE_TAR" -C "$sandbox/source" Dockerfile
(cd "$sandbox/source" && zip -q "$MOCK_ARCHIVE_ZIP" Dockerfile)
run_case() {
    printf 'Caso: %s\n' "$1"
    shift
    "$@" >"$sandbox/output.log" 2>&1 || { cat "$sandbox/output.log"; exit 1; }
}
expect_failure() {
    if "$@" >"$sandbox/output.log" 2>&1; then
        cat "$sandbox/output.log"
        echo 'ERROR: el caso negativo ha dado un falso positivo.' >&2
        exit 1
    fi
}
export MOCK_SCENARIO=ok
run_case 'Bash crear cluster' bash "$sandbox/repo/scripts/bash/cluster.sh" up
run_case 'Bash arrancar cluster existente' bash "$sandbox/repo/scripts/bash/cluster.sh" up
run_case 'Bash parar cluster' bash "$sandbox/repo/scripts/bash/cluster.sh" stop
run_case 'Bash crear Secret' bash "$sandbox/repo/scripts/bash/prepare-secret.sh"
export MOCK_SCENARIO=secret-exists
run_case 'Bash conservar Secret' bash "$sandbox/repo/scripts/bash/prepare-secret.sh"
export MOCK_SCENARIO=create-fails
expect_failure bash "$sandbox/repo/scripts/bash/prepare-secret.sh"
export MOCK_SCENARIO=ok
run_case 'Bash conectividad completa' bash "$sandbox/repo/tests/bash/test.sh"
for scenario in no-endpoints bad-health bad-price http-fails database-fails; do
    export MOCK_SCENARIO="$scenario"
    expect_failure bash "$sandbox/repo/tests/bash/test.sh"
done
export MOCK_SCENARIO=source-fails
expect_failure bash "$sandbox/repo/scripts/bash/start.sh"
export MOCK_SCENARIO=ok
run_case 'Bash construir e importar imagenes' bash "$sandbox/repo/scripts/bash/build-images.sh"
run_case 'Bash arranque completo' bash "$sandbox/repo/scripts/bash/start.sh"
if command -v pwsh >/dev/null; then
    run_case 'PowerShell casos positivos y negativos' pwsh -NoLogo -NoProfile -File "$sandbox/repo/tests/offline/check.ps1" -Sandbox "$sandbox"
else
    echo 'PowerShell no disponible: se han comprobado solo los casos Bash.'
fi
jq -s -e '
    (any(.[]; .args | index("delete")) | not) and
    any(.[]; .name == "k3d" and (.args | index("create"))) and
    any(.[]; .name == "kubectl" and (.args | index("exec")))
' "$MOCK_LOG" >/dev/null
printf 'OK %s comandos simulados. Sin ejecutar Docker, Kubernetes ni descargas.\n' "$(wc -l < "$MOCK_LOG")"
