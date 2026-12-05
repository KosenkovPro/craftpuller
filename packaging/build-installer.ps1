# Установщик CraftPull для Windows: MSI и setup.exe поверх него.
#
# Собирает release-бинарник, готовит иконку .ico и текст лицензии в RTF,
# затем через WiX собирает MSI (пакет для пользователя) и setup.exe
# (мастер установки, который его ставит).
#
# Нужен инструмент WiX 5:  dotnet tool install --tool-path <папка> wix
param(
    [string]$OutDir = "dist",
    [string]$WixTool = "wix",
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")

# --- версия -----------------------------------------------------------------
$root = (Get-Location).Path
$version = (Select-String -Path "Cargo.toml" -Pattern '^version\s*=\s*"([^"]+)"').Matches[0].Groups[1].Value
$name = "craftpull-$version-windows-x64"
# Пути — абсолютные: и .NET, и WiX разрешают относительные пути по своему
# рабочему каталогу, а не по текущему каталогу PowerShell.
$stage = Join-Path $root (Join-Path $OutDir "$name-installer")
$msi = Join-Path $root (Join-Path $OutDir "$name.msi")
$setup = Join-Path $root (Join-Path $OutDir "$name-setup.exe")

# ProductCode должен быть одинаковым для одной и той же версии: иначе
# Windows Installer считает каждую пересборку новым продуктом и обновление
# не находит предыдущую установку. Считаем GUID из строки с версией.
$seed = "CraftPull/$version"
$sha = [System.Security.Cryptography.SHA1]::Create()
$hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($seed))
$sha.Dispose()
$productCode = "{" + (
    (($hash[0..3] | ForEach-Object { $_.ToString('x2') }) -join '') + '-' +
    (($hash[4..5] | ForEach-Object { $_.ToString('x2') }) -join '') + '-' +
    (($hash[6..7] | ForEach-Object { $_.ToString('x2') }) -join '') + '-' +
    (($hash[8..9] | ForEach-Object { $_.ToString('x2') }) -join '') + '-' +
    (($hash[10..15] | ForEach-Object { $_.ToString('x2') }) -join '')
) + "}"
Write-Host "==> Версия $version, ProductCode $productCode"

# --- сборка программы ------------------------------------------------------
if (-not $SkipBuild) {
    Write-Host "==> Сборка release"
    cargo build --release
    if ($LASTEXITCODE -ne 0) { throw "cargo build не удался" }
}

# --- подготовка пакета -----------------------------------------------------
Write-Host "==> Подготовка пакета $name"
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force -Path $stage | Out-Null

$stageExe = Join-Path $stage "craftpull.exe"
Copy-Item (Join-Path $root "target\release\craftpull.exe") $stageExe

Write-Host "==> Иконка"
$stagePng = Join-Path $stage "craftpull.png"
& $stageExe --export-icon $stagePng
$stageIco = Join-Path $stage "craftpull.ico"
& (Join-Path $root "packaging\make-ico.ps1") -SourcePng $stagePng -OutIco $stageIco

$stageReadme = Join-Path $stage "README.md"
Copy-Item (Join-Path $root "README.md") $stageReadme -ErrorAction SilentlyContinue

# --- лицензия в RTF --------------------------------------------------------
# MSI-мастер умеет показывать лицензию только в RTF, поэтому текст
# переводим: всё, что не ASCII, уходит в escape-последовательности \uNNNN.
Write-Host "==> Лицензия"
$licenseTxt = Join-Path $root "packaging\installer\license.txt"
$licenseRtf = Join-Path $stage "license.rtf"
$text = Get-Content $licenseTxt -Raw -Encoding UTF8
$sb = New-Object System.Text.StringBuilder
[void]$sb.Append('{\rtf1\ansi\ansicpg1251\deff0\deflang1049{\fonttbl{\f0\fnil\fcharset204 Segoe UI;}}')
[void]$sb.Append('\viewkind4\uc1\pard\plain\f0\fs18 ')
foreach ($line in ($text -split "`r?`n")) {
    foreach ($ch in $line.ToCharArray()) {
        $code = [int]$ch
        if ($ch -eq '\') { [void]$sb.Append('\\') }
        elseif ($ch -eq '{') { [void]$sb.Append('\{') }
        elseif ($ch -eq '}') { [void]$sb.Append('\}') }
        elseif ($code -lt 128) { [void]$sb.Append($ch) }
        # Имя переменной пишем в фигурных скобках: «?» входит в имя
        # переменной PowerShell, и `$code?` прочиталось бы как `$code?`.
        else { [void]$sb.Append("\u${code}?") }
    }
    [void]$sb.Append('\par ')
}
[void]$sb.Append('}')
[System.IO.File]::WriteAllText($licenseRtf, $sb.ToString(), [System.Text.Encoding]::ASCII)

# --- сборка установщика ----------------------------------------------------
# Расширения WiX нужны и для мастера MSI, и для обёртки setup.exe.
Write-Host "==> Расширения WiX"
& (Join-Path $root "packaging\ensure-wix-extensions.ps1") -WixTool $WixTool

Write-Host "==> Сборка MSI"
# Без -arch: иначе пакет собирается как общесистемный (x64;1033) и ставится
# с правами администратора. Нам нужен обычный пользовательский вариант.
& $WixTool build `
    -ext WixToolset.UI.wixext `
    -nologo `
    -d "ProductVersion=$version" `
    -d "ProductCode=$productCode" `
    -d "ExePath=$stageExe" `
    -d "IcoPath=$stageIco" `
    -d "ReadmePath=$stageReadme" `
    -d "LicenseRtf=$licenseRtf" `
    -o $msi `
    (Join-Path $root "packaging\windows\Package.wxs")
if ($LASTEXITCODE -ne 0) { throw "сборка MSI не удалась" }

Write-Host "==> Сборка setup.exe"
& $WixTool build `
    -ext WixToolset.BootstrapperApplications.wixext `
    -nologo `
    -d "ProductVersion=$version" `
    -d "MsiPath=$msi" `
    -d "IcoPath=$stageIco" `
    -d "LicenseRtf=$licenseRtf" `
    -o $setup `
    (Join-Path $root "packaging\windows\Bundle.wxs")
if ($LASTEXITCODE -ne 0) { throw "сборка setup.exe не удалась" }

# --- проверки --------------------------------------------------------------
# Пустой установщик — самая обидная ошибка, поэтому проверяем размер.
foreach ($f in @($msi, $setup)) {
    if (-not (Test-Path $f)) { throw "не собран файл $f" }
    $len = (Get-Item $f).Length
    if ($len -lt 100KB) { throw "файл $f подозрительно мал: $len байт" }
    Write-Host "Готово: $f ($len байт)"
}
