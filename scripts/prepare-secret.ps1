$ErrorActionPreference = 'Stop'
$existing = kubectl --context k3d-sendtrack -n sendtrack get secret odoo-local --ignore-not-found -o name
if ($LASTEXITCODE -ne 0) { throw 'No se pudo consultar el secreto de Odoo.' }
if ($existing) { return }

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
    metadata = @{name = 'odoo-local'; namespace = 'sendtrack'}
    stringData = @{'db-password' = New-LocalPassword; 'odoo.conf' = $config}
}
$secret | ConvertTo-Json -Depth 4 -Compress | kubectl --context k3d-sendtrack create -f -
if ($LASTEXITCODE -ne 0) { throw 'No se pudo crear el secreto de Odoo.' }
