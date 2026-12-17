param([ValidateSet('up', 'stop', 'status')][string]$Action = 'status')
. "$PSScriptRoot/common.ps1"
Assert-Docker
$clusters = @(Invoke-CheckedCommand k3d cluster list -o json | Out-String | ConvertFrom-Json)
$exists = @($clusters | Where-Object { $_.name -eq 'sendtrack' }).Count -gt 0
switch ($Action) {
    'up' {
        if ($exists) { Invoke-CheckedCommand k3d cluster start sendtrack --wait --timeout 120s }
        else { Invoke-CheckedCommand k3d cluster create --config "$RepoRoot/bootstrap/k3d/cluster.yaml" --wait --timeout 120s }
        Invoke-Kube wait --for=condition=Ready node --all --timeout=2m
        Write-Host 'Cluster arrancado. Este comando no despliega aplicaciones.'
    }
    'stop' {
        if ($exists) { Invoke-CheckedCommand k3d cluster stop sendtrack }
        Write-Host 'Cluster detenido o inexistente. No se han eliminado volumenes.'
    }
    'status' {
        Invoke-CheckedCommand k3d cluster list
        if ($exists) { Invoke-Kube get pods -A -o wide }
    }
}
