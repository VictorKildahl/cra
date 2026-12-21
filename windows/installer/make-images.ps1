# Draws the installer's side picture (assets/installer-side.bmp) from the app's icon, in the colours
# of the Brand space theme (src/store.js). NSIS wants a 24-bit BMP of 164 x 314.
Add-Type -AssemblyName System.Drawing
$assets = Join-Path $PSScriptRoot '..\assets'
$bmp = New-Object System.Drawing.Bitmap 164, 314, ([System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.TextRenderingHint = 'AntiAliasGridFit'
$area = New-Object System.Drawing.Rectangle 0, 0, 164, 314
$from = [System.Drawing.ColorTranslator]::FromHtml('#241C3A'); $to = [System.Drawing.ColorTranslator]::FromHtml('#6944AE')
$g.FillRectangle((New-Object System.Drawing.Drawing2D.LinearGradientBrush $area, $from, $to, 70), $area)
$icon = [System.Drawing.Image]::FromFile((Resolve-Path (Join-Path $assets 'icon.png')))
$g.DrawImage($icon, 38, 84, 88, 88)
$centre = New-Object System.Drawing.StringFormat; $centre.Alignment = 'Center'
$g.DrawString('Cra', (New-Object System.Drawing.Font 'Segoe UI Semibold', 20), [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF 0, 180, 164, 40), $centre)
$bmp.Save((Join-Path $assets 'installer-side.bmp'), [System.Drawing.Imaging.ImageFormat]::Bmp)
$icon.Dispose(); $g.Dispose(); $bmp.Dispose()
