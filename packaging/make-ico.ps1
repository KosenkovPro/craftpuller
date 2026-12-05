# Сборка .ico из PNG-иконки приложения.
#
# ICO-контейнер: ICONDIR + массив ICONDIRENTRY + сами картинки.
# Windows Vista и новее понимают PNG внутри .ico, поэтому каждый размер
# хранится как есть — без перекодирования в BMP.
param(
    [Parameter(Mandatory = $true)][string]$SourcePng,
    [Parameter(Mandatory = $true)][string]$OutIco,
    [int[]]$Sizes = @(16, 24, 32, 48, 64, 128, 256)
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

# .NET разрешает относительные пути по рабочему каталогу процесса, а не по
# текущему каталогу PowerShell, поэтому приводим путь к абсолютному сами.
$OutIco = [System.IO.Path]::GetFullPath($OutIco)

$src = [System.Drawing.Image]::FromFile((Resolve-Path $SourcePng))
try {
    $images = @()
    foreach ($size in $Sizes) {
        $bmp = New-Object System.Drawing.Bitmap($size, $size)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
            $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
            $g.Clear([System.Drawing.Color]::Transparent)
            $g.DrawImage($src, 0, 0, $size, $size)
        } finally {
            $g.Dispose()
        }

        $ms = New-Object System.IO.MemoryStream
        try {
            $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
            $images += ,@{ Size = $size; Data = $ms.ToArray() }
        } finally {
            $ms.Dispose()
            $bmp.Dispose()
        }
    }
} finally {
    $src.Dispose()
}

$count = $images.Count
# ICONDIR: reserved(2) + type(2) + count(2)
$dir = New-Object System.Byte[] 6
[void][System.BitConverter]::GetBytes([uint16]0).CopyTo($dir, 0)
[void][System.BitConverter]::GetBytes([uint16]1).CopyTo($dir, 2)
[void][System.BitConverter]::GetBytes([uint16]$count).CopyTo($dir, 4)

# Смещение начала картинок: заголовок + count записей по 16 байт.
$offset = 6 + (16 * $count)
$entries = New-Object System.Byte[] (16 * $count)
for ($i = 0; $i -lt $count; $i++) {
    $img = $images[$i]
    $base = $i * 16
    # 0 в поле размера означает 256.
    $entries[$base] = [byte]$(if ($img.Size -ge 256) { 0 } else { $img.Size })
    $entries[$base + 1] = [byte]$(if ($img.Size -ge 256) { 0 } else { $img.Size })
    $entries[$base + 2] = 0    # палитра не используется
    $entries[$base + 3] = 0    # резерв
    [void][System.BitConverter]::GetBytes([uint16]1).CopyTo($entries, $base + 4)   # planes
    [void][System.BitConverter]::GetBytes([uint16]32).CopyTo($entries, $base + 6)  # бит на пиксель
    [void][System.BitConverter]::GetBytes([uint32]$img.Data.Length).CopyTo($entries, $base + 8)
    [void][System.BitConverter]::GetBytes([uint32]$offset).CopyTo($entries, $base + 12)
    $offset += $img.Data.Length
}

$out = New-Object System.IO.MemoryStream
try {
    $out.Write($dir, 0, $dir.Length)
    $out.Write($entries, 0, $entries.Length)
    foreach ($img in $images) { $out.Write($img.Data, 0, $img.Data.Length) }
    [System.IO.File]::WriteAllBytes($OutIco, $out.ToArray())
} finally {
    $out.Dispose()
}

Write-Host "ICO: $OutIco ($((Get-Item $OutIco).Length) байт, размеров: $($Sizes -join ', '))"
