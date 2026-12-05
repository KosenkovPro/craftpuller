# Доставка расширений WiX (UI и мастер установки).
#
# Расширения нужны для сборки MSI с мастером и для setup.exe. Иногда WiX
# не может скачать их сам, поэтому проверяем кэш и докладываем недостающее
# прямо с nuget.org.
param(
    [string]$WixTool = "wix",
    [string[]]$Extensions = @("WixToolset.UI.wixext", "WixToolset.BootstrapperApplications.wixext"),
    [string]$Version = "5.0.2"
)

$ErrorActionPreference = "Stop"

$cache = Join-Path $env:USERPROFILE ".wix\extensions"
$dl = Join-Path $env:TEMP "wix-ext-download"

function Test-ExtensionReady([string]$id) {
    $dir = Join-Path $cache "$id\$Version\wixext5"
    if (-not (Test-Path $dir)) { return $false }
    $dll = Get-ChildItem $dir -Filter "*.wixext.dll" -ErrorAction SilentlyContinue | Select-Object -First 1
    return ($null -ne $dll -and $dll.Length -gt 10000)
}

foreach ($id in $Extensions) {
    if (Test-ExtensionReady $id) {
        Write-Host "Расширение уже на месте: $id"
        continue
    }

    Write-Host "==> Доставляем расширение $id $Version"
    New-Item -ItemType Directory -Force -Path $dl | Out-Null
    $nupkg = Join-Path $dl "$id.$Version.nupkg"
    $url = "https://www.nuget.org/api/v2/package/$id/$Version"

    $curl = "$env:SystemRoot\System32\curl.exe"
    & $curl -L --fail --retry 3 --max-time 300 -o $nupkg $url
    if (-not (Test-Path $nupkg) -or (Get-Item $nupkg).Length -lt 10000) {
        throw "не удалось скачать расширение $id с $url"
    }

    $unpacked = Join-Path $dl $id
    if (Test-Path $unpacked) { Remove-Item $unpacked -Recurse -Force }
    Expand-Archive -Path $nupkg -DestinationPath $unpacked -Force

    $src = Join-Path $unpacked "wixext5"
    $dst = Join-Path $cache "$id\$Version\wixext5"
    New-Item -ItemType Directory -Force -Path $dst | Out-Null
    Copy-Item (Join-Path $src "*") $dst -Force

    if (-not (Test-ExtensionReady $id)) { throw "расширение $id не установилось" }
    Write-Host "Готово: $id"
}
