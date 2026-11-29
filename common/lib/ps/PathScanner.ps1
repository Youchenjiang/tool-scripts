# ==============================================================================
# Common Micro-Library: PathScanner
# Provides deep Windows 32/64-bit Uninstall registry scanning, custom registry
# key probing, multi-drive heuristic discovery, and interactive path prompting.
# ==============================================================================

function Find-InstalledAppPath {
    <#
    .SYNOPSIS
        Probes explicit path, script dir, Windows Uninstall registry, custom registry keys,
        and all fixed drives for a directory containing MarkerFile.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$MarkerFile,

        [string]$OverridePath = "",
        [string]$ScriptDir = "",
        [string]$RegistryDisplayPattern = "",
        [hashtable[]]$CustomRegistryKeys = @(),
        [string[]]$DirNamePatterns = @()
    )

    # 1. Explicit override parameter
    if ($OverridePath) {
        $trimmed = $OverridePath.Trim().Trim('"')
        if (Test-Path (Join-Path $trimmed $MarkerFile)) {
            return (Resolve-Path $trimmed).Path
        }
    }

    # 2. Current script directory
    if ($ScriptDir -and (Test-Path (Join-Path $ScriptDir $MarkerFile))) {
        return (Resolve-Path $ScriptDir).Path
    }

    # 3. Windows Uninstall Registry (64-bit, 32-bit WOW6432Node, HKCU)
    if ($RegistryDisplayPattern) {
        $uninstallRoots = @(
            "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
            "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
            "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*"
        )
        foreach ($regRoot in $uninstallRoots) {
            $items = Get-ItemProperty $regRoot -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like $RegistryDisplayPattern }
            foreach ($item in $items) {
                if ($item.InstallLocation -and (Test-Path (Join-Path $item.InstallLocation $MarkerFile))) {
                    return (Resolve-Path $item.InstallLocation).Path
                }
                if ($item.DisplayIcon) {
                    $iconDir = Split-Path -Parent ($item.DisplayIcon.Split(',')[0].Trim('"'))
                    if ($iconDir -and (Test-Path (Join-Path $iconDir $MarkerFile))) {
                        return (Resolve-Path $iconDir).Path
                    }
                }
            }
        }
    }

    # 4. Custom registry keys (e.g., HKCU:\Software\Hex-Rays\IDA -> InputDirectory)
    foreach ($entry in $CustomRegistryKeys) {
        $regObj = Get-ItemProperty $entry.Path -ErrorAction SilentlyContinue
        if ($regObj -and $entry.ValueName) {
            $val = $regObj.($entry.ValueName)
            if ($val -and (Test-Path (Join-Path $val $MarkerFile))) {
                return (Resolve-Path $val).Path
            }
        }
    }

    # 5. Multi-drive heuristic directory scan
    $drives = [System.IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady } | Select-Object -ExpandProperty RootDirectory
    $subContainers = @("", "Program Files", "Program Files (x86)", "MyAPP\Sec", "Tools", "Sec")

    foreach ($drv in $drives) {
        $drvPath = $drv.FullName
        foreach ($sub in $subContainers) {
            $baseDir = if ($sub) { Join-Path $drvPath $sub } else { $drvPath }
            if (-not (Test-Path $baseDir)) { continue }

            foreach ($pattern in $DirNamePatterns) {
                $matched = Get-ChildItem -Path $baseDir -Directory -Filter $pattern -ErrorAction SilentlyContinue
                foreach ($m in $matched) {
                    if (Test-Path (Join-Path $m.FullName $MarkerFile)) {
                        return $m.FullName
                    }
                }
            }
        }
    }

    return $null
}

function Resolve-AppDirectory {
    <#
    .SYNOPSIS
        Finds an application directory automatically or prompts the user interactively.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$AppName,

        [Parameter(Mandatory = $true)]
        [string]$MarkerFile,

        [string]$OverridePath = "",
        [string]$ScriptDir = "",
        [string]$RegistryDisplayPattern = "",
        [hashtable[]]$CustomRegistryKeys = @(),
        [string[]]$DirNamePatterns = @()
    )

    $found = Find-InstalledAppPath `
        -MarkerFile $MarkerFile `
        -OverridePath $OverridePath `
        -ScriptDir $ScriptDir `
        -RegistryDisplayPattern $RegistryDisplayPattern `
        -CustomRegistryKeys $CustomRegistryKeys `
        -DirNamePatterns $DirNamePatterns

    if ($found) {
        return $found
    }

    Write-Host "`n[!] 自動嗅探未能在常見路徑找到 $MarkerFile ($AppName)。" -ForegroundColor Yellow
    while ($true) {
        $custom = Read-Host "請輸入 $AppName 的安裝路徑 (包含 $MarkerFile 之目錄，或按 Q 離開)"
        if (-not $custom -or $custom.Trim().ToUpper() -eq "Q") {
            Write-Host "已取消操作。" -ForegroundColor Gray
            return $null
        }
        $custom = $custom.Trim().Trim('"')
        if (Test-Path (Join-Path $custom $MarkerFile)) {
            return (Resolve-Path $custom).Path
        }
        Write-Host "  [X] 錯誤：在 '$custom' 中找不到 $MarkerFile，請重新確認！" -ForegroundColor Red
    }
}
