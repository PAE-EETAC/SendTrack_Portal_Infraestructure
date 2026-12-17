param([Parameter(Mandatory)][string]$K3d)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$repos = @{
    pricing = 'SendTrack-Pricing-Service'
    odoo = 'SendTrack-Odoo-Addons'
}

# La etiqueta del YAML es el commit del servicio que se va a empaquetar.
$images = foreach ($service in 'pricing', 'odoo') {
    $repo = Join-Path (Split-Path $root) $repos[$service]
    $match = Select-String -Path "$root/k8s/$service.yaml" -Pattern '^\s*image: (sendtrack-[\w-]+:([0-9a-f]{7,40}))\s*$'
    if (-not $match) { throw "Falta la imagen con el commit de $service en su YAML." }
    $image = $match.Matches[0].Groups[1].Value
    $commit = $match.Matches[0].Groups[2].Value
    $context = New-Item -ItemType Directory -Force -Path "$root/.local/src/$service-$commit"
    $archive = "$root/.local/src/$service-$commit.zip"
    git -C $repo archive -o $archive $commit
    if ($LASTEXITCODE -ne 0) { throw "Comprueba que $repo contiene el commit $commit (git fetch origin)." }
    Expand-Archive -LiteralPath $archive -DestinationPath $context.FullName -Force
    $dockerfile = Join-Path $context.FullName 'Dockerfile'
    if ($service -eq 'odoo') { $dockerfile = "$root/images/odoo.Dockerfile" }
    docker build --provenance=false -f $dockerfile -t $image $context.FullName | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "No se pudo construir $image." }
    $image
}
& $K3d image import @images --cluster sendtrack --mode direct
if ($LASTEXITCODE -ne 0) { throw 'No se pudieron importar las imagenes en K3s.' }
