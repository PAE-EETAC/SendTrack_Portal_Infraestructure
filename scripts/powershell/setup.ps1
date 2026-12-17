param([switch]$ToolsOnly)
. "$PSScriptRoot/common.ps1"
if ($env:OS -ne 'Windows_NT') { throw 'En Linux usa scripts/bash/setup.sh.' }
if (-not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -eq 'ARM64') {
    throw 'Este instalador utiliza los binarios Windows x86-64. En Linux usa scripts/bash/setup.sh.'
}
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
New-Item -ItemType Directory -Force -Path $ToolsDirectory | Out-Null
foreach ($tool in 'k3d', 'kubectl') {
    if (Get-Command $tool -ErrorAction SilentlyContinue) {
        Write-Host "$tool ya esta disponible; se conserva."
        continue
    }
    $temp = Join-Path $ToolsDirectory ([Guid]::NewGuid().ToString() + '.download')
    try {
        if ($tool -eq 'k3d') {
            $asset = 'k3d-windows-amd64.exe'
            $base = "https://github.com/k3d-io/k3d/releases/download/$($Versions.K3D_VERSION)"
            $checksums = (Invoke-WebRequest -UseBasicParsing "$base/checksums.txt").Content
            $lines = @($checksums -split '\r?\n' | Where-Object {
                $_ -match ('\s+(?:\S*/)?' + [regex]::Escape($asset) + '$')
            })
            if ($lines.Count -ne 1) { throw "No se encuentra una suma SHA256 unica para $asset." }
            $expected = ($lines[0] -split '\s+')[0]
            $url = "$base/$asset"
        } else {
            $url = "https://dl.k8s.io/release/$($Versions.KUBECTL_VERSION)/bin/windows/amd64/kubectl.exe"
            $expected = ((Invoke-WebRequest -UseBasicParsing "$url.sha256").Content).Trim()
        }
        if ($expected -notmatch '^[a-fA-F0-9]{64}$') { throw "SHA256 no valido para $tool." }
        Invoke-WebRequest -UseBasicParsing $url -OutFile $temp
        if ((Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -ne $expected) {
            throw "No coincide la suma SHA256 de $tool."
        }
        Move-Item -LiteralPath $temp -Destination (Join-Path $ToolsDirectory "$tool.exe") -Force
        Write-Host "$tool instalado en $ToolsDirectory."
    } finally {
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force }
    }
}
if (-not $ToolsOnly) {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
        Assert-Tools -Names @('winget')
        Invoke-CheckedCommand winget install --id Docker.DockerDesktop --exact --source winget
        throw 'Completa el primer arranque de Docker Desktop y abre otra terminal. Puede requerir WSL 2 y reinicio. Despues repite setup.ps1.'
    }
    Assert-Docker
}
Write-Host 'Herramientas preparadas. No se ha creado ni arrancado el cluster.'
