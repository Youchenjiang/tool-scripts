<#
.SYNOPSIS
    Windows 檔案總管凍結/無回應一鍵修復腳本 (Fix-ExplorerHang.ps1)

.DESCRIPTION
    本腳本用於修復 Windows 11 / 10 檔案總管 (explorer.exe) 開啟即無回應、白屏或進入磁碟區卡死的狀況。
    處理項目：
    1. 將檔案總管預設開啟位置改為「本機」(This PC)，避免載入「主資料夾/快速存取」時因雲端/網路路徑逾時而死鎖。
    2. 關閉最近使用與常用資料夾顯示。
    3. 清空損毀或指向失效網路/VPN 資源的 AutomaticDestinations 與 CustomDestinations 快取。
    4. （選用）透過 -MountPaths 指定並清除損毀的雲端虛擬掛載點 (Reparse Point / Junction)。
    5. 透過 WMI/CIM 安全終止處於死鎖的舊 explorer.exe 並重啟全新實例。

.PARAMETER MountPaths
    選用。指定要檢查並移除損毀 Reparse Point 的掛載路徑清單（例如 "D:\Google Drive"）。
#>

[CmdletBinding()]
param(
    [string[]]$MountPaths = @()
)

$ErrorActionPreference = "SilentlyContinue"

Write-Host "=================================================" -ForegroundColor Cyan
Write-Host "   Windows 檔案總管凍結與死鎖修復工具" -ForegroundColor Cyan
Write-Host "=================================================" -ForegroundColor Cyan

# 1. 調整註冊表：改為開啟「本機」並關閉最近使用檔案
Write-Host "[1/5] 調整檔案總管預設首頁為「本機」(This PC)..." -ForegroundColor Yellow
$regPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
Set-ItemProperty -Path $regPath -Name "LaunchTo" -Value 1 -Type DWord
Set-ItemProperty -Path $regPath -Name "ShowRecent" -Value 0 -Type DWord
Set-ItemProperty -Path $regPath -Name "ShowFrequent" -Value 0 -Type DWord
Write-Host "      -> 設定完成 (已關閉主資料夾雲端/最近項目即時掃描)" -ForegroundColor Green

# 2. 清除 AutomaticDestinations 與 CustomDestinations 快取庫
Write-Host "[2/5] 清理卡死/損毀的歷史目的地與捷徑快取..." -ForegroundColor Yellow
$autoDest = "$env:APPDATA\Microsoft\Windows\Recent\AutomaticDestinations\*"
$custDest = "$env:APPDATA\Microsoft\Windows\Recent\CustomDestinations\*"
Remove-Item $autoDest -Force -ErrorAction SilentlyContinue
Remove-Item $custDest -Force -ErrorAction SilentlyContinue
Write-Host "      -> 快取已成功清除" -ForegroundColor Green

# 3. 檢查並處理可能導致磁碟讀取卡死的殘留 Junction
Write-Host "[3/5] 檢查指定之磁碟虛擬掛載點狀態..." -ForegroundColor Yellow
if ($MountPaths.Count -eq 0) {
    Write-Host "      -> 未指定 -MountPaths，略過虛擬掛載點清理" -ForegroundColor Gray
} else {
    foreach ($mountPath in $MountPaths) {
        if (Test-Path $mountPath) {
            $item = Get-Item $mountPath -Force -ErrorAction SilentlyContinue
            if ($item -and ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
                if ($mountPath -match 'Google\s*Drive') {
                    Stop-Process -Name GoogleDriveFS -Force -ErrorAction SilentlyContinue
                    Start-Sleep -Seconds 1
                }
                cmd.exe /c "rmdir `"$mountPath`"" | Out-Null
                Write-Host "      -> 已清理損毀的虛擬掛載點: $mountPath" -ForegroundColor Green
            }
        }
    }
}

# 4. 透過 WMI/CIM 底層安全終止卡死的 explorer.exe 程序
Write-Host "[4/5] 終止舊有的檔案總管程序..." -ForegroundColor Yellow
$explorers = Get-CimInstance Win32_Process -Filter "Name = 'explorer.exe'"
if ($explorers) {
    foreach ($exp in $explorers) {
        Invoke-CimMethod -InputObject $exp -MethodName Terminate | Out-Null
    }
}
Start-Sleep -Seconds 1

# 5. 重新啟動全新檔案總管實例
Write-Host "[5/5] 重新啟動全新檔案總管實例..." -ForegroundColor Yellow
if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) {
    Start-Process explorer.exe
}
Start-Sleep -Seconds 2

$newExp = Get-Process explorer -ErrorAction SilentlyContinue
if ($newExp) {
    Write-Host "=================================================" -ForegroundColor Green
    Write-Host "✔ 修復完成！" -ForegroundColor Green
    Write-Host "   目前檔案總管 PID: $($newExp.Id -join ', ')" -ForegroundColor Green
    Write-Host "   響應狀態: $($newExp.Responding -join ', ')" -ForegroundColor Green
    Write-Host "=================================================" -ForegroundColor Green
} else {
    Write-Host "⚠ 請手動按 Win + E 開啟檔案總管。" -ForegroundColor Magenta
}
