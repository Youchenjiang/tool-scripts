# ==============================================================================
# @tool-id: direct-pdf-printer
# @use: Tui
# ==============================================================================
<#
.SYNOPSIS
    Direct PDF Printer for Windows (底層直接送印工具)
.DESCRIPTION
    完全繞過 Chrome / Edge 瀏覽器容易因大圖、多頁而記憶體溢位卡死的預覽視窗，
    使用 Windows .NET 底層逐頁向指定或預設印表機發送圖檔列印工作。
#>

param(
    [Parameter(Position=0, Mandatory=$false)]
    [string]$PdfPath,
    [Parameter(Position=1, Mandatory=$false)]
    [string]$PrinterName
)

$ScriptSourceDir = if ($PSScriptRoot) { $PSScriptRoot } elseif ($env:TS_POLYGLOT_DIR) { $env:TS_POLYGLOT_DIR.TrimEnd('\') } else { (Get-Location).Path }

#region CommonLibLoader
$__repoRoot = Split-Path -Parent (Split-Path -Parent $ScriptSourceDir)
$__tuiPath = Join-Path $__repoRoot "common\lib\ps\Tui.ps1"
if (Test-Path $__tuiPath) { . $__tuiPath }
#endregion CommonLibLoader

# 若未指定檔案，顯示選擇檔案或提示
if (-not $PdfPath) {
    Write-TuiWarn "請提供 PDF 檔案路徑，或將 PDF 檔案拖曳至本腳本上執行。"
    $PdfPath = Read-TuiInput -Prompt "請輸入 PDF 檔案完整路徑" -TrimQuotes
}

if (-not (Test-Path $PdfPath)) {
    Write-TuiErr "找不到指定檔案: $PdfPath"
    exit 1
}

# 取得預設印表機（若未指定）
if (-not $PrinterName) {
    $defaultPrinter = Get-CimInstance Win32_Printer | Where-Object { $_.Default -eq $true } | Select-Object -ExpandProperty Name
    $PrinterName = $defaultPrinter
}

Write-TuiBanner -Title "Windows 系統底層直接列印工具"
Write-TuiStep "列印目標: $PdfPath"
Write-TuiStep "使用印表機: $PrinterName"

# 暫存圖檔目錄
$TempFolder = Join-Path $env:TEMP ("DirectPdfPrint_" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $TempFolder -Force | Out-Null

try {
    Write-TuiStep "正在透過 PyMuPDF 擷取頁面影像..."
    $PyCmd = @'
import pymupdf, sys, os
doc = pymupdf.open(sys.argv[1])
for i, page in enumerate(doc):
    pix = page.get_pixmap(dpi=200)
    pix.save(os.path.join(sys.argv[2], f"page_{i+1:03d}.jpg"))
print(f"Extracted {len(doc)} pages.")
'@
    python -c $PyCmd "$PdfPath" "$TempFolder"

    $files = Get-ChildItem (Join-Path $TempFolder "page_*.jpg") | Sort-Object Name
    if ($files.Count -eq 0) {
        Write-TuiErr "無法擷取 PDF 頁面影像，請確認 Python 環境已安裝 pymupdf。"
        exit 1
    }

    Write-TuiInfo "成功解析 $($files.Count) 頁，逐頁送入列印通道..."

    Add-Type -AssemblyName System.Drawing

    $doc = New-Object System.Drawing.Printing.PrintDocument
    $doc.PrinterSettings.PrinterName = $PrinterName
    $doc.DocumentName = [System.IO.Path]::GetFileNameWithoutExtension($PdfPath)

    # 預設套用 A4 紙張
    foreach ($paper in $doc.PrinterSettings.PaperSizes) {
        if ($paper.Kind -eq [System.Drawing.Printing.PaperKind]::A4) {
            $doc.DefaultPageSettings.PaperSize = $paper
            break
        }
    }
    $doc.DefaultPageSettings.Margins = New-Object System.Drawing.Printing.Margins(0, 0, 0, 0)
    $doc.OriginAtMargins = $false

    $script:index = 0
    $doc.add_PrintPage({
        param($sender, $e)
        if ($script:index -lt $files.Count) {
            $file = $files[$script:index].FullName
            $img = [System.Drawing.Image]::FromFile($file)
            $e.Graphics.DrawImage($img, $e.PageBounds)
            $img.Dispose()
            $script:index++
            $e.HasMorePages = ($script:index -lt $files.Count)
            Write-Host "    -> 已傳輸第 $($script:index) / $($files.Count) 頁至印表機..."
        } else {
            $e.HasMorePages = $false
        }
    })

    Write-TuiStep "正在發送列印工作..."
    $doc.Print()

    Write-TuiInfo "列印工作已成功遞交！"
}
finally {
    Remove-Item $TempFolder -Recurse -Force -ErrorAction SilentlyContinue
}
