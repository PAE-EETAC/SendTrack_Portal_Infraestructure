param([Parameter(Mandatory)][string]$Sandbox)
$ErrorActionPreference = 'Stop'
$root = Join-Path $Sandbox 'repo'
function Expect-Failure {
    param([scriptblock]$Operation)
    $failed = $false
    try { & $Operation } catch { $failed = $true }
    if (-not $failed) { throw 'El caso negativo no ha fallado.' }
}
# Sustituir solo HTTP; kubectl/docker/k3d/git son ejecutables falsos en PATH.
function Invoke-WebRequest {
    param($Uri, $Method, $Body, $TimeoutSec, $ContentType, [switch]$UseBasicParsing)
    if ($env:MOCK_SCENARIO -eq 'http-fails') { throw 'Sin conexion HTTP' }
    if ($Uri.EndsWith('/pricing/health')) { $content = if ($env:MOCK_SCENARIO -eq 'bad-health') { '{"status":"error"}' } else { '{"status":"ok"}' } }
    elseif ($Uri.EndsWith('/pricing/shipment-prices/quotes')) {
        $content = if ($env:MOCK_SCENARIO -eq 'bad-price') { '{"price":99}' } else { '{"price":11.5}' }
    }
    elseif ($Uri.EndsWith('/api/openapi.json')) { $content = '{"openapi":"3.0.0","paths":{}}' }
    else { throw "URL inesperada: $Uri" }
    return [PSCustomObject]@{StatusCode = 200; Content = $content}
}
function Start-Sleep { param($Seconds) }
$env:MOCK_SCENARIO = 'ok'
Remove-Item -LiteralPath $env:MOCK_STATE -ErrorAction SilentlyContinue
& "$root/scripts/powershell/cluster.ps1" -Action up
& "$root/scripts/powershell/cluster.ps1" -Action up
& "$root/scripts/powershell/cluster.ps1" -Action stop
& "$root/scripts/powershell/prepare-secret.ps1"
$env:MOCK_SCENARIO = 'secret-exists'
& "$root/scripts/powershell/prepare-secret.ps1"
$env:MOCK_SCENARIO = 'create-fails'
Expect-Failure { & "$root/scripts/powershell/prepare-secret.ps1" }
$env:MOCK_SCENARIO = 'ok'
& "$root/tests/powershell/test.ps1"
foreach ($scenario in 'no-endpoints', 'bad-health', 'bad-price', 'http-fails', 'database-fails') {
    $env:MOCK_SCENARIO = $scenario
    Expect-Failure { & "$root/tests/powershell/test.ps1" }
}
$env:MOCK_SCENARIO = 'source-fails'
Expect-Failure { & "$root/scripts/powershell/start.ps1" }
$env:MOCK_SCENARIO = 'ok'
& "$root/scripts/powershell/build-images.ps1"
& "$root/scripts/powershell/start.ps1"
Write-Host 'OK pruebas PowerShell sin infraestructura.'
