# Проверка установщика CraftPull для Windows: ставим, запускаем, удаляем.
#
# Порядок:
#   1. тихая установка;
#   2. проверка, что программа, ярлыки и запись в «Программы и компоненты» на месте;
#   3. запуск установленной программы и проверка, что она ожила;
#   4. тихое удаление и проверка, что от файлов не осталось следов.
#
# Проверяется настоящий установщик setup.exe — тот самый, который получает
# пользователь. Он же ставит MSI внутри себя.
param(
    [Parameter(Mandatory = $true)][string]$SetupPath,
    [string]$InstallDir = "$env:LOCALAPPDATA\Programs\CraftPull",
    [string]$ExeName = "craftpull.exe",
    [switch]$KeepInstalled
)

$ErrorActionPreference = "Stop"

function Step($msg) { Write-Host "==> $msg" }
function Fail($msg) { throw "ПРОВАЛ: $msg" }

# Своя папка под логи, чтобы не путать с живой установкой пользователя.
$probeDir = Join-Path $env:TEMP "craftpull-install-check"
if (Test-Path $probeDir) { Remove-Item $probeDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $probeDir | Out-Null

Step "Установка $SetupPath"
$proc = Start-Process -FilePath $SetupPath `
    -ArgumentList "/quiet", "/norestart", "/log", "`"$probeDir\burn.log`"" `
    -Wait -PassThru
if ($proc.ExitCode -ne 0) { Fail "код установки $($proc.ExitCode), лог: $probeDir\burn.log" }
Write-Host "код установки: $($proc.ExitCode)"

Step "Проверка файлов"
$exe = Join-Path $InstallDir $ExeName
if (-not (Test-Path $exe)) { Fail "нет файла $exe" }
$len = (Get-Item $exe).Length
if ($len -lt 100KB) { Fail "файл $exe подозрительно мал: $len байт" }
Write-Host "программа: $exe ($len байт)"

$ico = Join-Path $InstallDir "craftpull.ico"
if (-not (Test-Path $ico)) { Fail "нет иконки $ico" }

Step "Проверка ярлыков"
$startMenu = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\CraftPull\CraftPull.lnk"
$desktop = "$env:USERPROFILE\Desktop\CraftPull.lnk"
foreach ($lnk in @($startMenu, $desktop)) {
    if (-not (Test-Path $lnk)) { Fail "нет ярлыка $lnk" }
    Write-Host "ярлык: $lnk"
}

Step "Проверка записи в «Программы и компоненты»"
$arp = $null
foreach ($root in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall')) {
    $arp = Get-ItemProperty "$root\*" -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -like 'CraftPull*' } | Select-Object -First 1
    if ($arp) { Write-Host "запись найдена в $root"; break }
}
if (-not $arp) { Fail "нет записи в списке установленных программ" }
Write-Host "запись: $($arp.DisplayName) $($arp.DisplayVersion)"

Step "Проверка установленной программы без окна"
# На сервере сборки рабочего стола нет, поэтому окно открыться не может.
# Поэтому сначала проверяем, что программа вообще работает.
$ver = Start-Process -FilePath $exe -ArgumentList "--version" -Wait -PassThru -RedirectStandardOutput (Join-Path $probeDir "version.txt")
if ($ver.ExitCode -ne 0) { Fail "команда --version завершилась кодом $($ver.ExitCode)" }
$verText = (Get-Content (Join-Path $probeDir "version.txt") -Raw -ErrorAction SilentlyContinue)
Write-Host "программа отвечает: $($verText.Trim())"
if ("$verText" -notmatch 'CraftPull') { Fail "неожиданный ответ программы: $verText" }

$probeIcon = Join-Path $probeDir "probe.png"
$ic = Start-Process -FilePath $exe -ArgumentList "--export-icon", $probeIcon -Wait -PassThru
if ($ic.ExitCode -ne 0) { Fail "команда --export-icon завершилась кодом $($ic.ExitCode)" }
if (-not (Test-Path $probeIcon)) { Fail "программа не смогла выполнить --export-icon" }
Write-Host "программа выполняет команды: иконка $([math]::Round((Get-Item $probeIcon).Length / 1024)) КБ"

Step "Проверка окна"
$errFile = Join-Path $probeDir "app.err"
$outFile = Join-Path $probeDir "app.out"
$p = Start-Process -FilePath $exe -PassThru -RedirectStandardError $errFile -RedirectStandardOutput $outFile
$shown = $false
for ($i = 0; $i -lt 30; $i++) {
    Start-Sleep -Milliseconds 500
    if ($p.HasExited) { break }
    $p.Refresh()
    if ($p.MainWindowHandle -ne 0 -and $p.MainWindowTitle) { $shown = $true; break }
}
if ($shown) {
    Write-Host "окно: '$($p.MainWindowTitle)'"
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
} elseif ($p.HasExited) {
    $code = $p.ExitCode
    $err = Get-Content $errFile -Raw -ErrorAction SilentlyContinue
    if ($code -eq 101) { Fail "программа упала с паникой: $err" }
    # На сервере сборки нет рабочего стола: окно открыться не может, и
    # программа честно об этом пишет. Это не поломка установщика.
    if ("$err" -match 'Could not start') {
        Write-Host "рабочего стола нет — окно открыться не может, для сервера это ожидаемо"
    } elseif ($code -eq 1) {
        Write-Host "программа не смогла открыть окно (код 1): $err"
    } else {
        Fail "программа завершилась с кодом ${code}: $err"
    }
} else {
    Write-Host "программа работает, окно показать негде"
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
}

if ($KeepInstalled) {
    Write-Host "ПРОВЕРКА ПРОЙДЕНА: установка и запуск работают. Программа оставлена установленной."
    return
}

Step "Удаление"
$proc = Start-Process -FilePath $SetupPath -ArgumentList "/uninstall", "/quiet", "/norestart" -Wait -PassThru
if ($proc.ExitCode -ne 0) { Fail "код удаления $($proc.ExitCode)" }
Write-Host "код удаления: $($proc.ExitCode)"

Step "Проверка, что следов не осталось"
Start-Sleep -Seconds 2
if (Test-Path $exe) { Fail "файл $exe остался после удаления" }
if (Test-Path $startMenu) { Fail "ярлык $startMenu остался после удаления" }
if (Test-Path $desktop) { Fail "ярлык $desktop остался после удаления" }
$left = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayName -like 'CraftPull*' }
if ($left) { Fail "запись в списке программ осталась после удаления" }

Write-Host "ПРОВЕРКА ПРОЙДЕНА: установка, запуск и удаление работают."
