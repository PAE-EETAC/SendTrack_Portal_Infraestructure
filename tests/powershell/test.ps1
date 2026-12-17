param(
    [string]$BaseUrl = 'http://127.0.0.1:8080',
    [ValidateRange(1, 1800)][int]$TimeoutSeconds = 180
)
. "$PSScriptRoot/../../scripts/powershell/common.ps1"
Assert-Tools -Names @('kubectl')
$BaseUrl = $BaseUrl.TrimEnd('/')
$timeout = "$($TimeoutSeconds)s"
$fixture = Get-Content -Raw "$RepoRoot/tests/fixtures/quote.json" | ConvertFrom-Json

function Test-HttpEndpoint {
    param([string]$Path, [string]$Body)
    $parameters = @{UseBasicParsing = $true; Uri = "$BaseUrl$Path"; Method = 'GET'; TimeoutSec = 20}
    if ($Body) {
        $parameters.Method = 'POST'
        $parameters.ContentType = 'application/json'
        $parameters.Body = $Body
    }
    for ($attempt = 1; $attempt -le 4; $attempt++) {
        try {
            $response = Invoke-WebRequest @parameters
            if ($response.StatusCode -lt 200 -or $response.StatusCode -ge 300) {
                throw "HTTP $($response.StatusCode) en $Path."
            }
            return $response.Content
        } catch {
            if ($attempt -eq 4) { throw }
            Start-Sleep -Seconds 2
        }
    }
}

try {
    Invoke-Kube wait --for=condition=Ready node --all "--timeout=$timeout"
    foreach ($service in 'postgres', 'odoo', 'pricing', 'kong') {
        Invoke-Kube -n $Namespace rollout status "deployment/$service" "--timeout=$timeout"
        Invoke-Kube -n $Namespace wait pod -l "app=$service" --for=condition=Ready "--timeout=$timeout"
        $slices = Invoke-Kube -n $Namespace get endpointslices -l "kubernetes.io/service-name=$service" -o json | Out-String | ConvertFrom-Json
        $ready = $false
        foreach ($slice in $slices.items) {
            foreach ($endpoint in $slice.endpoints) {
                if ($endpoint.conditions.ready -eq $true -and @($endpoint.addresses).Count -gt 0) { $ready = $true }
            }
        }
        if (-not $ready) { throw "El Service $service no tiene destinos preparados." }
        Write-Host "OK Deployment, pods y destinos de $service"
    }
    foreach ($claim in 'postgres-data', 'odoo-data') {
        Invoke-Kube -n $Namespace wait "pvc/$claim" '--for=jsonpath={.status.phase}=Bound' "--timeout=$timeout"
    }
    Invoke-Kube -n argocd wait application/sendtrack '--for=jsonpath={.status.sync.status}=Synced' "--timeout=$timeout"
    Invoke-Kube -n argocd wait application/sendtrack '--for=jsonpath={.status.health.status}=Healthy' "--timeout=$timeout"
    # La contraseña se lee dentro del contenedor y no se devuelve al anfitrion.
    $query = 'PGPASSWORD="$POSTGRES_PASSWORD" psql -h postgres -U "$POSTGRES_USER" -d "$POSTGRES_DB" -At -c "SELECT 1"'
    $result = $query | & kubectl --context $KubeContext --request-timeout=30s -n $Namespace exec -i deployment/postgres -- sh -s
    if ($LASTEXITCODE -ne 0) { throw "Fallo en la consulta a PostgreSQL." }
    if (($result | Out-String).Trim() -ne '1') { throw 'PostgreSQL no ha respondido a SELECT 1.' }
    Write-Host 'OK DNS, TCP y consulta autenticada a PostgreSQL'
    $health = Test-HttpEndpoint -Path '/pricing/health' | ConvertFrom-Json
    if ($health.status -ne 'ok') { throw 'Pricing no devuelve un estado saludable.' }
    Write-Host 'OK Kong -> Pricing /health'
    $quote = Test-HttpEndpoint -Path '/pricing/shipment-prices/quotes' -Body ($fixture.request | ConvertTo-Json -Compress) | ConvertFrom-Json
    if ([decimal]$quote.price -ne [decimal]$fixture.expected_price) { throw 'Pricing no devuelve el precio esperado.' }
    Write-Host 'OK Kong -> Pricing /shipment-prices/quotes'
    $openapi = Test-HttpEndpoint -Path '/api/openapi.json' | ConvertFrom-Json
    if (-not $openapi.openapi -or -not $openapi.paths) { throw 'Odoo no devuelve un documento OpenAPI valido.' }
    Write-Host 'OK Kong -> Odoo /api/openapi.json'
    Invoke-Kube -n $Namespace get pods,services -o wide
    Write-Host 'Todas las comprobaciones han pasado. No se han creado ni borrado recursos.'
} catch {
    $originalError = $_
    Write-Warning 'Fallo en las pruebas. Recursos y eventos:'
    try { Invoke-Kube -n $Namespace get deployments,pods,services,pvc -o wide } catch { Write-Warning 'No se pudieron consultar recursos.' }
    try { Invoke-Kube -n $Namespace get events --sort-by=.metadata.creationTimestamp } catch { Write-Warning 'No se pudieron consultar eventos.' }
    throw $originalError
}
