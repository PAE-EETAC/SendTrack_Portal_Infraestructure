$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = $PSScriptRoot

function Invoke-CheckedCommand {
    param([string]$Executable)
    & $Executable @args
    if ($LASTEXITCODE -ne 0) { throw "$Executable termino con codigo $LASTEXITCODE." }
}
function Invoke-SendTrackKubectl {
    Invoke-CheckedCommand kubectl --context k3d-sendtrack @args
}

# k3d se guarda en el proyecto para que cada PC use la misma version.
$tools = New-Item -ItemType Directory -Force -Path "$root/.tools"
$k3d = Join-Path $tools.FullName 'k3d.exe'
if (-not (Test-Path -LiteralPath $k3d)) {
    $url = 'https://github.com/k3d-io/k3d/releases/download/v5.9.0/k3d-windows-amd64.exe'
    Invoke-WebRequest -UseBasicParsing $url -OutFile $k3d
}
if ((Get-FileHash -LiteralPath $k3d).Hash -ne '49d0b9c796f5b8ba6f58a1dd5469e8b7b34bf9b6ce9078633eedb2789680a034') {
    throw "La huella SHA-256 de $k3d no coincide con la publicada para k3d v5.9.0."
}

$clusters = Invoke-CheckedCommand $k3d cluster list -o json | Out-String | ConvertFrom-Json
if ('sendtrack' -in $clusters.name) {
    Invoke-CheckedCommand $k3d cluster start sendtrack
} else {
    Invoke-CheckedCommand $k3d cluster create --config "$root/bootstrap/cluster.yaml"
}
Invoke-SendTrackKubectl wait --for=condition=Ready node --all --timeout=2m
foreach ($namespace in 'sendtrack', 'argocd') {
    if (-not (Invoke-SendTrackKubectl get namespace $namespace --ignore-not-found -o name)) {
        Invoke-SendTrackKubectl create namespace $namespace
    }
}
& "$root/scripts/prepare-secret.ps1"
Invoke-SendTrackKubectl -n argocd apply --server-side -f 'https://raw.githubusercontent.com/argoproj/argo-cd/v3.6.7/manifests/install.yaml'
Invoke-SendTrackKubectl apply -f "$root/bootstrap/argocd-web.yaml"
& "$root/scripts/build-images.ps1" -K3d $k3d
Invoke-SendTrackKubectl wait --for=condition=Established crd/applications.argoproj.io --timeout=2m
Invoke-SendTrackKubectl apply -f "$root/bootstrap/application.yaml"
Invoke-SendTrackKubectl -n argocd wait application/sendtrack '--for=jsonpath={.status.sync.status}=Synced' --timeout=10m
Invoke-SendTrackKubectl -n argocd wait application/sendtrack '--for=jsonpath={.status.health.status}=Healthy' --timeout=15m
& "$root/test.ps1"
