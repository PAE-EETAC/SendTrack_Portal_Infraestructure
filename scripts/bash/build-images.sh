#!/usr/bin/env bash
set -Eeuo pipefail
# shellcheck source=common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
require_tools git docker k3d tar
validate_sources
mkdir -p "$REPO_ROOT/.local/src"
work=$(mktemp -d "$REPO_ROOT/.local/src/build.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
images=()
for service in pricing odoo tracking; do
    repo=$(service_repo "$service")
    image=$(service_image "$service")
    context="$work/$service"
    mkdir -p "$context"
    git -C "$repo" archive "${image##*:}" | tar -xf - -C "$context"
    dockerfile="$context/Dockerfile"
    if [[ "$service" == odoo ]]; then dockerfile="$REPO_ROOT/images/odoo/Dockerfile"; fi
    docker build --provenance=false -f "$dockerfile" -t "$image" "$context"
    images+=("$image")
done
k3d image import "${images[@]}" --cluster sendtrack --mode direct
