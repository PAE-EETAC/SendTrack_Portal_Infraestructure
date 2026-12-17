#!/usr/bin/env bash
set -Eeuo pipefail
# shellcheck source=common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
action=${1:-status}
case "$action" in up|stop|status) ;; *) fail 'Uso: bash scripts/bash/cluster.sh [up|stop|status]' ;; esac
assert_docker
require_tools jq
clusters=$(k3d cluster list -o json)
exists=$(jq -r 'any(.[]; .name == "sendtrack")' <<< "$clusters")
case "$action" in
    up)
        if [[ "$exists" == true ]]; then
            k3d cluster start sendtrack --wait --timeout 120s
        else
            k3d cluster create --config "$REPO_ROOT/bootstrap/k3d/cluster.yaml" --wait --timeout 120s
        fi
        kube wait --for=condition=Ready node --all --timeout=2m
        printf 'Cluster arrancado. Este comando no despliega aplicaciones.\n'
        ;;
    stop)
        if [[ "$exists" == true ]]; then k3d cluster stop sendtrack; fi
        printf 'Cluster detenido o inexistente. No se han eliminado volumenes.\n'
        ;;
    status)
        k3d cluster list
        if [[ "$exists" == true ]]; then kube get pods -A -o wide; fi
        ;;
esac
