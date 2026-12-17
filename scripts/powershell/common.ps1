$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Set-StrictMode -Version Latest
$RepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$ToolsDirectory = Join-Path $RepoRoot '.tools/bin'
$env:PATH = "$ToolsDirectory$([IO.Path]::PathSeparator)$env:PATH"
$KubeContext = 'k3d-sendtrack'
$Namespace = 'sendtrack'
$Versions = @{}
Get-Content (Join-Path $RepoRoot 'bootstrap/versions.env') | ForEach-Object {
    if ($_ -match '^([A-Z_]+)=(v[0-9.]+)$') { $Versions[$Matches[1]] = $Matches[2] }
}

function Invoke-CheckedCommand {
    # Sin parametros con nombre: -e de git no debe confundirse con un
    # parametro abreviado del wrapper de PowerShell.
    $commandName = [string]$args[0]
    $commandArguments = @($args | Select-Object -Skip 1)
    & $commandName @commandArguments
    if ($LASTEXITCODE -ne 0) { throw "$commandName ha terminado con codigo $LASTEXITCODE." }
}

function Invoke-Kube {
    Invoke-CheckedCommand kubectl --context $KubeContext --request-timeout=30s @args
}

function Assert-Tools {
    param([string[]]$Names)
    foreach ($name in $Names) {
        if (-not (Get-Command $name -ErrorAction SilentlyContinue)) {
            throw "Falta $name. Ejecuta scripts/powershell/setup.ps1."
        }
    }
}

function Assert-Docker {
    Assert-Tools -Names @('docker', 'k3d', 'kubectl')
    $engine = Invoke-CheckedCommand docker info --format '{{.OSType}}'
    if (($engine | Out-String).Trim() -ne 'linux') {
        throw 'Docker debe estar arrancado con contenedores Linux.'
    }
}

function Get-ServiceImage {
    param([string]$Service)
    $path = Join-Path $RepoRoot "k8s/$Service/resources.yaml"
    $match = @(Select-String -Path $path -Pattern '^\s*image: (sendtrack-[\w-]+:([0-9a-f]{7,40}))\s*$')
    if ($match.Count -ne 1) { throw "Falta una imagen con commit para $Service en $path." }
    return $match[0].Matches[0].Groups[1].Value
}

function Get-ServiceRepository {
    param([string]$Service)
    $repositories = @{
        odoo = 'SendTrack-Odoo-Addons'
        pricing = 'SendTrack-Pricing-Service'
        tracking = 'SendTrack_Redis'
    }
    if (-not $repositories.ContainsKey($Service)) { throw "Servicio desconocido: $Service." }
    return Join-Path (Split-Path $RepoRoot) $repositories[$Service]
}
