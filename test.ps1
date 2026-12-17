$ErrorActionPreference = 'Stop'

function Test-HttpEndpoint {
    param([string]$Name, [string]$Uri, [string]$Method = 'GET', [string]$Body)
    $params = @{UseBasicParsing=$true; Uri=$Uri; Method=$Method; TimeoutSec=20}
    if ($Body) { $params.ContentType = 'application/json'; $params.Body = $Body }
    $response = Invoke-WebRequest @params
    if ($response.StatusCode -lt 200 -or $response.StatusCode -ge 300) {
        throw "$Name devolvió HTTP $($response.StatusCode)."
    }
    Write-Host "OK $Name HTTP $($response.StatusCode)"
    return $response
}

Test-HttpEndpoint 'Pricing health a través de Kong' 'http://127.0.0.1:8080/pricing/health' | Out-Null
$quote = Test-HttpEndpoint 'Pricing quote a través de Kong' 'http://127.0.0.1:8080/pricing/shipment-prices/quotes' 'POST' '{"weight_kg":2.5,"origin":"Barcelona","destination":"Madrid"}'
if ($quote.Content -notmatch '"price"\s*:\s*11\.5') { throw 'La respuesta de Pricing no contiene el precio esperado.' }
Test-HttpEndpoint 'OpenAPI de Odoo a través de Kong' 'http://127.0.0.1:8080/api/openapi.json' | Out-Null
Write-Host 'Pruebas HTTP completadas.'
