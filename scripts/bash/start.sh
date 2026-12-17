#!/usr/bin/env bash
set -Eeuo pipefail
# shellcheck source=common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
require_tools docker k3d kubectl git jq curl
assert_docker
# Fallar antes de tocar el cluster si faltan las fuentes o sus commits.
validate_sources
bash "$REPO_ROOT/scripts/bash/cluster.sh" up
for namespace in sendtrack argocd; do
    if [[ -z $(kube get namespace "$namespace" --ignore-not-found -o name) ]]; then
        kube create namespace "$namespace"
    fi
done
bash "$REPO_ROOT/scripts/bash/prepare-secret.sh"
kube -n argocd apply --server-side -f "https://raw.githubusercontent.com/argoproj/argo-cd/$ARGOCD_VERSION/manifests/install.yaml"
kube apply -f "$REPO_ROOT/bootstrap/argocd/service.yaml"
kube wait --for=condition=Established crd/applications.argoproj.io --timeout=2m
kube -n argocd rollout status deployment/argocd-repo-server --timeout=5m
kube -n argocd rollout status statefulset/argocd-application-controller --timeout=5m
bash "$REPO_ROOT/scripts/bash/build-images.sh"
kube apply -f "$REPO_ROOT/bootstrap/argocd/application.yaml"
kube -n argocd annotate application sendtrack argocd.argoproj.io/refresh=hard --overwrite
kube -n argocd wait application/sendtrack '--for=jsonpath={.status.sync.status}=Synced' --timeout=10m
kube -n argocd wait application/sendtrack '--for=jsonpath={.status.health.status}=Healthy' --timeout=15m
bash "$REPO_ROOT/tests/bash/test.sh"
