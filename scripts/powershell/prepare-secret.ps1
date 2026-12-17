. "$PSScriptRoot/common.ps1"
Assert-Tools -Names @('kubectl')
$existing = Invoke-Kube -n $Namespace get secret odoo-local --ignore-not-found -o name
if ($existing) {
    Write-Host 'El Secret odoo-local ya existe; se conserva.'
    return
}
function New-LocalPassword {
    $bytes = New-Object byte[] 32
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return [Convert]::ToBase64String($bytes)
}
$config = @"
[options]
addons_path = /mnt/extra-addons
data_dir = /var/lib/odoo
dbfilter = ^odoo$
list_db = False
admin_passwd = $(New-LocalPassword)
jwt_secret = $(New-LocalPassword)
"@
$secret = @{
    apiVersion = 'v1'
    kind = 'Secret'
    metadata = @{name = 'odoo-local'; namespace = $Namespace}
    stringData = @{'db-password' = New-LocalPassword; 'odoo.conf' = $config}
}
# No se muestra la respuesta de error, que podria contener el objeto Secret.
$secret | ConvertTo-Json -Depth 4 -Compress | & kubectl --context $KubeContext -n $Namespace create -f - 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'No se pudo crear el Secret odoo-local.' }
Write-Host 'Secret odoo-local creado.'
