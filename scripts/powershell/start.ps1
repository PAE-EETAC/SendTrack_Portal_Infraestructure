. "$PSScriptRoot/common.ps1"
Assert-Tools -Names @('git', 'docker', 'k3d', 'kubectl')
Assert-Docker
# Comprobar los repositorios y commits antes de modificar el cluster.
$repos = @{pricing = 'SendTrack-Pricing-Service'; odoo = 'SendTrack-Odoo-Addons'}
foreach ($service in 'pricing', 'odoo') {
    $repo = Join-Path (Split-Path $RepoRoot) $repos[$service]
    $commit = (Get-ServiceImage $service).Split(':')[-1]
    Invoke-CheckedCommand git -C $repo cat-file -e "${commit}^{commit}"
}
& "$PSScriptRoot/cluster.ps1" -Action up
foreach ($namespaceName in 'sendtrack', 'argocd') {
    if (-not (Invoke-Kube get namespace $namespaceName --ignore-not-found -o name)) {
        Invoke-Kube create namespace $namespaceName
    }
}
& "$PSScriptRoot/prepare-secret.ps1"
Invoke-Kube -n argocd apply --server-side -f "https://raw.githubusercontent.com/argoproj/argo-cd/$($Versions.ARGOCD_VERSION)/manifests/install.yaml"
Invoke-Kube apply -f "$RepoRoot/bootstrap/argocd/service.yaml"
Invoke-Kube wait --for=condition=Established crd/applications.argoproj.io --timeout=2m
Invoke-Kube -n argocd rollout status deployment/argocd-repo-server --timeout=5m
Invoke-Kube -n argocd rollout status statefulset/argocd-application-controller --timeout=5m
& "$PSScriptRoot/build-images.ps1"
Invoke-Kube apply -f "$RepoRoot/bootstrap/argocd/application.yaml"
Invoke-Kube -n argocd annotate application sendtrack argocd.argoproj.io/refresh=hard --overwrite
Invoke-Kube -n argocd wait application/sendtrack '--for=jsonpath={.status.sync.status}=Synced' --timeout=10m
Invoke-Kube -n argocd wait application/sendtrack '--for=jsonpath={.status.health.status}=Healthy' --timeout=15m
& "$RepoRoot/tests/powershell/test.ps1"
