. "$PSScriptRoot/common.ps1"
Assert-Tools -Names @('git', 'docker', 'k3d')
$repos = @{pricing = 'SendTrack-Pricing-Service'; odoo = 'SendTrack-Odoo-Addons'}
# Validar todas las fuentes antes de empezar a construir.
foreach ($service in 'pricing', 'odoo') {
    $repo = Join-Path (Split-Path $RepoRoot) $repos[$service]
    $image = Get-ServiceImage $service
    $commit = $image.Split(':')[-1]
    Invoke-CheckedCommand git -C $repo cat-file -e "${commit}^{commit}"
}
$images = @()
$src = Join-Path $RepoRoot '.local/src'
New-Item -ItemType Directory -Force -Path $src | Out-Null
foreach ($service in 'pricing', 'odoo') {
    $repo = Join-Path (Split-Path $RepoRoot) $repos[$service]
    $image = Get-ServiceImage $service
    $commit = $image.Split(':')[-1]
    $work = Join-Path $src ([Guid]::NewGuid().ToString())
    New-Item -ItemType Directory -Path $work | Out-Null
    try {
        $archive = Join-Path $work 'source.zip'
        $context = Join-Path $work 'context'
        Invoke-CheckedCommand git -C $repo archive -o $archive $commit
        Expand-Archive -LiteralPath $archive -DestinationPath $context
        $dockerfile = Join-Path $context 'Dockerfile'
        if ($service -eq 'odoo') { $dockerfile = Join-Path $RepoRoot 'images/odoo/Dockerfile' }
        Invoke-CheckedCommand docker build --provenance=false -f $dockerfile -t $image $context
        $images += $image
    } finally { Remove-Item -LiteralPath $work -Recurse -Force }
}
Invoke-CheckedCommand k3d image import @images --cluster sendtrack --mode direct
