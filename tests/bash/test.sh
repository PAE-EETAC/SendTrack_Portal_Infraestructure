#!/usr/bin/env bash
set -Eeuo pipefail
# shellcheck source=../../scripts/bash/common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../../scripts/bash/common.sh"
require_tools kubectl curl jq
BASE_URL=${1:-http://127.0.0.1:8080}
BASE_URL=${BASE_URL%/}
TIMEOUT=${TEST_TIMEOUT:-180s}
fixture="$REPO_ROOT/tests/fixtures/quote.json"
# En caso de fallo mostrar recursos y eventos, nunca el contenido de Secrets.
diagnostics() {
    status=$?
    trap - EXIT
    if (( status != 0 )); then
        printf '\nFallo en las pruebas. Recursos y eventos:\n' >&2
        kube -n "$NAMESPACE" get deployments,pods,services,pvc -o wide || true
        kube -n "$NAMESPACE" get events --sort-by=.metadata.creationTimestamp || true
    fi
    exit "$status"
}
trap diagnostics EXIT
printf 'Comprobando Kubernetes y la aplicacion en %s...\n' "$KUBE_CONTEXT"
kube wait --for=condition=Ready node --all --timeout="$TIMEOUT"
for service in postgres odoo pricing kong; do
    kube -n "$NAMESPACE" rollout status "deployment/$service" --timeout="$TIMEOUT"
    kube -n "$NAMESPACE" wait pod -l "app=$service" --for=condition=Ready --timeout="$TIMEOUT"
    # No basta con que el Service exista: debe tener destinos preparados.
    kube -n "$NAMESPACE" get endpointslices -l "kubernetes.io/service-name=$service" -o json |
        jq -e 'any(.items[].endpoints[]?; .conditions.ready == true and ((.addresses | length) > 0))' >/dev/null
    printf 'OK Deployment, pods y destinos de %s\n' "$service"
done
for claim in postgres-data odoo-data; do
    kube -n "$NAMESPACE" wait "pvc/$claim" '--for=jsonpath={.status.phase}=Bound' --timeout="$TIMEOUT"
done
kube -n argocd wait application/sendtrack '--for=jsonpath={.status.sync.status}=Synced' --timeout="$TIMEOUT"
kube -n argocd wait application/sendtrack '--for=jsonpath={.status.health.status}=Healthy' --timeout="$TIMEOUT"
# Conexion TCP y autenticacion a PostgreSQL a traves de su Service/DNS.
# La contraseña se utiliza dentro del contenedor; no sale al terminal anfitrion.
# shellcheck disable=SC2016
result=$(kube -n "$NAMESPACE" exec deployment/postgres -- sh -c 'PGPASSWORD="$POSTGRES_PASSWORD" psql -h postgres -U "$POSTGRES_USER" -d "$POSTGRES_DB" -At -c "SELECT 1"')
[[ "$result" == 1 ]] || fail 'PostgreSQL no ha respondido a SELECT 1.'
printf 'OK DNS, TCP y consulta autenticada a PostgreSQL\n'
http() {
    curl --fail --silent --show-error --connect-timeout 5 --max-time 20 \
        --retry 3 --retry-connrefused "$@"
}
http "$BASE_URL/pricing/health" | jq -e '.status == "ok"' >/dev/null
printf 'OK Kong -> Pricing /health\n'
request=$(jq -c '.request' "$fixture")
expected=$(jq '.expected_price' "$fixture")
quote=$(http -H 'Content-Type: application/json' --data "$request" "$BASE_URL/pricing/shipment-prices/quotes")
jq -e --argjson expected "$expected" '.price == $expected' <<< "$quote" >/dev/null
printf 'OK Kong -> Pricing /shipment-prices/quotes\n'
openapi=$(http "$BASE_URL/api/openapi.json")
jq -e '(.openapi | type == "string") and (.paths | type == "object")' <<< "$openapi" >/dev/null
printf 'OK Kong -> Odoo /api/openapi.json\n'
kube -n "$NAMESPACE" get pods,services -o wide
printf '\nTodas las comprobaciones han pasado. No se han creado ni borrado recursos.\n'
