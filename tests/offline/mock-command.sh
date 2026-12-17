#!/usr/bin/env bash
# Ejecutables falsos: ninguna rama llama al comando real.
set -euo pipefail
name=$(basename "$0")
arguments=("$@")
json_args=$(printf '%s\0' "$@" | jq -Rs 'split("\u0000")[:-1]')
jq -nc --arg name "$name" --argjson args "$json_args" '{name:$name,args:$args}' >> "$MOCK_LOG"
scenario=${MOCK_SCENARIO:-ok}
has() { local argument; for argument in "${arguments[@]}"; do [[ "$argument" != "$1" ]] || return 0; done; return 1; }
fail() { printf '%s\n' "$*" >&2; exit 1; }
case "$name" in
    docker)
        [[ "$scenario" != docker-fails ]] || fail 'Docker no disponible'
        case "$1" in
            info) if has --format; then echo linux; else echo 'Docker simulado'; fi ;;
            build) ;;
            *) fail 'Comando docker inesperado' ;;
        esac
        ;;
    k3d)
        if [[ "$1 $2" == 'cluster list' ]]; then
            if [[ -f "$MOCK_STATE" ]]; then echo '[{"name":"sendtrack"}]'; else echo '[]'; fi
        elif [[ "$1" == cluster && "$2" =~ ^(create|start|stop)$ ]]; then
            if [[ "$2" != stop ]]; then printf present > "$MOCK_STATE"; fi
        elif [[ "$1 $2" != 'image import' ]]; then fail 'Comando k3d inesperado'; fi
        ;;
    git)
        if has cat-file; then
            [[ "$scenario" != source-fails ]] || fail 'Commit no disponible'
        elif has archive; then
            if has -o; then
                for ((i=0; i<$#; i++)); do
                    if [[ "${arguments[$i]}" == -o ]]; then cp "$MOCK_ARCHIVE_ZIP" "${arguments[$((i+1))]}"; break; fi
                done
            else cat "$MOCK_ARCHIVE_TAR"; fi
        else fail 'Comando git inesperado'; fi
        ;;
    curl)
        [[ "$scenario" != http-fails ]] || fail 'Sin conexion HTTP'
        url=''
        for argument in "$@"; do if [[ "$argument" == http* ]]; then url=$argument; fi; done
        case "$url" in
            */pricing/health)
                if [[ "$scenario" == bad-health ]]; then echo '{"status":"error"}'; else echo '{"status":"ok"}'; fi ;;
            */pricing/shipment-prices/quotes)
                if [[ "$scenario" == bad-price ]]; then echo '{"price":99}'; else echo '{"price":11.5}'; fi ;;
            */api/openapi.json) echo '{"openapi":"3.0.0","paths":{}}' ;;
            *) fail 'URL inesperada; se impide cualquier descarga real' ;;
        esac
        ;;
    kubectl)
        [[ "$1 $2" == '--context k3d-sendtrack' ]] || fail 'Falta el contexto explicito'
        if has get && has secret; then
            if [[ "$scenario" == secret-exists ]]; then echo secret/odoo-local; fi
        elif has create && has -f && has -; then
            document=$(cat)
            printf '%s' "$document" | jq -e '.stringData["db-password"] and .stringData["odoo.conf"]' >/dev/null
            password=$(printf '%s' "$document" | jq -r '.stringData["db-password"]')
            [[ $(printf '%s' "$password" | base64 --decode | wc -c) -eq 32 ]] || fail 'Clave no aleatoria de 32 bytes'
            [[ "$scenario" != create-fails ]] || fail 'Creacion rechazada'
            echo 'secret/odoo-local created'
        elif has get && has endpointslices; then
            ready=true
            if [[ "$scenario" == no-endpoints ]]; then ready=false; fi
            printf '{"items":[{"endpoints":[{"conditions":{"ready":%s},"addresses":["10.42.0.10"]}]}]}\n' "$ready"
        elif has exec; then
            [[ "$scenario" != database-fails ]] || fail 'Sin conexion a PostgreSQL'
            echo 1
        elif has get && has namespace; then
            : # Recorrer el camino de creacion del namespace.
        elif has wait || has rollout || has get || has apply || has create || has annotate; then
            echo 'OK simulado'
        else fail 'Comando kubectl inesperado'; fi
        ;;
    *) fail 'Ejecutable no reconocido' ;;
esac
