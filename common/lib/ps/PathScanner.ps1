# ==============================================================================
# Common Micro-Library: PathScanner
# Provides per-app HKCU path persistence, Windows 32/64-bit Uninstall registry
# scanning, custom registry probing, multi-drive discovery, and prompting.
# ==============================================================================

$script:TsPathsRegKey = "HKCU:\Software\tool-scripts\Paths"

function Get-SavedAppPath {
    <#
    .SYNOPSIS
        Reads a previously saved per-app directory from HKCU:\Software\tool-scripts\Paths.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$AppName
    )

    try {
        if (Test-Path $script:TsPathsRegKey) {
            $item = Get-ItemProperty -Path $script:TsPathsRegKey -Name $AppName -ErrorAction SilentlyContinue
            if ($item -and $item.$AppName) {
                return $item.$AppName
            }
        }
    } catch { }
    return $null
}

function Set-SavedAppPath {
    <#
    .SYNOPSIS
        Persists an app directory to HKCU:\Software\tool-scripts\Paths (no admin required).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$AppName,

        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    try {
        if (-not (Test-Path $script:TsPathsRegKey)) {
            New-Item -Path $script:TsPathsRegKey -Force | Out-Null
        }
        Set-ItemProperty -Path $script:TsPathsRegKey -Name $AppName -Value $Path -Force
        return $true
    } catch {
        return $false
    }
}

function Remove-SavedAppPath {
    <#
    .SYNOPSIS
        Removes a persisted per-app path from HKCU:\Software\tool-scripts\Paths.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$AppName
    )

    try {
        if (Test-Path $script:TsPathsRegKey) {
            Remove-ItemProperty -Path $script:TsPathsRegKey -Name $AppName -ErrorAction SilentlyContinue
        }
        return $true
    } catch {
        return $false
    }
}

function Get-UninstallEntries {
    <#
    .SYNOPSIS
        Reads the Windows Uninstall registry entries (64-bit, 32-bit WOW6432Node, HKCU) once.
    #>
    $roots = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    return @($roots | ForEach-Object { Get-ItemProperty $_ -ErrorAction SilentlyContinue } | Where-Object { $_.DisplayName })
}

function Find-ExeFromAppPaths {
    <#
    .SYNOPSIS
        Full path of ExeName as registered under the Windows "App Paths" keys, or $null.
    #>
    param([Parameter(Mandatory = $true)][string]$ExeName)
    $keys = @(
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\$ExeName",
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$ExeName",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\$ExeName"
    )
    foreach ($k in $keys) {
        $item = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue
        if ($item) {
            $path = [string]$item.'(default)'
            $path = [Environment]::ExpandEnvironmentVariables($path.Trim().Trim('"'))
            if ($path -and (Test-Path $path)) { return $path }
        }
    }
    return $null
}

function Find-ExeOnPath {
    <#
    .SYNOPSIS
        Finds an executable in the PATH folders without Get-Command. A Get-Command
        miss also searches every module on PSModulePath, which can take many
        seconds; PATH entries on network shares or removable drives are skipped
        because Test-Path on them can block.
    #>
    param([Parameter(Mandatory)][string]$ExeName)
    $fixed = @([System.IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' } |
        ForEach-Object { $_.Name.ToUpperInvariant() })
    $dirs = @("$env:Path".Split(';') | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_.Trim().Trim('"')) } |
        Where-Object { $_ -and $_.Length -ge 3 })
    foreach ($dir in $dirs) {
        if ($fixed -notcontains $dir.Substring(0, 3).ToUpperInvariant()) { continue }
        $candidate = Join-Path $dir $ExeName
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    return $null
}

function Get-StartMenuExeMap {
    <#
    .SYNOPSIS
        Maps executable file names (lower case) to the full target paths of the Start menu
        shortcuts (all users and current user) that launch them. Installers almost always
        create one, so this finds apps wherever they were installed.
    #>
    # Resolving every shortcut takes a moment, and menus call this on each refresh:
    # reuse the result for two minutes within the session.
    if ($script:StartMenuExeMapCache -and ((Get-Date) - $script:StartMenuExeMapTime).TotalSeconds -lt 120) {
        return $script:StartMenuExeMapCache
    }
    $map = @{}
    $roots = @(
        (Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs"),
        (Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs")
    )
    # Only check targets on local fixed drives: Test-Path on an unreachable network
    # share or an empty removable drive can block for a long time.
    $fixed = @([System.IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' } |
        ForEach-Object { $_.Name.ToUpperInvariant() })
    try { $shell = New-Object -ComObject WScript.Shell } catch { return $map }
    foreach ($root in $roots) {
        if (-not (Test-Path $root)) { continue }
        foreach ($lnk in @(Get-ChildItem -Path $root -Filter *.lnk -Recurse -ErrorAction SilentlyContinue)) {
            try {
                $target = $shell.CreateShortcut($lnk.FullName).TargetPath
                if (-not $target -or $target -notmatch '\.exe$' -or $target.Length -lt 3) { continue }
                if ($fixed -notcontains $target.Substring(0, 3).ToUpperInvariant()) { continue }
                if (Test-Path -LiteralPath $target) {
                    $leaf = [System.IO.Path]::GetFileName($target).ToLowerInvariant()
                    if (-not $map.ContainsKey($leaf)) { $map[$leaf] = $target }
                }
            } catch { }
        }
    }
    $script:StartMenuExeMapCache = $map
    $script:StartMenuExeMapTime = Get-Date
    return $map
}

function Find-InstalledAppPath {
    <#
    .SYNOPSIS
        Probes explicit path, saved HKCU path, script dir, Windows Uninstall registry,
        custom registry keys, and all fixed drives for a directory containing MarkerFile.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$MarkerFile,

        [string]$AppName = "",
        [string]$OverridePath = "",
        [string]$ScriptDir = "",
        [string]$RegistryDisplayPattern = "",
        [hashtable[]]$CustomRegistryKeys = @(),
        [string[]]$DirNamePatterns = @(),

        # Uninstall registry entries already read by the caller (Get-UninstallEntries).
        # Reading the three Uninstall roots takes a while; callers that look up several
        # apps in a row should read them once and pass them in.
        [object[]]$UninstallEntries = $null
    )

    # 1. Explicit override parameter
    if ($OverridePath) {
        $trimmed = $OverridePath.Trim().Trim('"')
        if (Test-Path (Join-Path $trimmed $MarkerFile)) {
            return (Resolve-Path $trimmed).Path
        }
    }

    # 2. Previously saved per-app HKCU path
    if ($AppName) {
        $saved = Get-SavedAppPath -AppName $AppName
        if ($saved -and (Test-Path (Join-Path $saved $MarkerFile))) {
            return (Resolve-Path $saved).Path
        }
    }

    # 3. Current script directory
    if ($ScriptDir -and (Test-Path (Join-Path $ScriptDir $MarkerFile))) {
        return (Resolve-Path $ScriptDir).Path
    }

    # 4. Windows Uninstall Registry (64-bit, 32-bit WOW6432Node, HKCU)
    if ($RegistryDisplayPattern) {
        $entries = if ($null -ne $UninstallEntries) { $UninstallEntries } else { Get-UninstallEntries }
        $items = @($entries | Where-Object { $_.DisplayName -like $RegistryDisplayPattern })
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

    # 5. Custom registry keys (e.g., HKCU:\Software\Hex-Rays\IDA -> InputDirectory)
    foreach ($entry in $CustomRegistryKeys) {
        $regObj = Get-ItemProperty $entry.Path -ErrorAction SilentlyContinue
        if ($regObj -and $entry.ValueName) {
            $val = $regObj.($entry.ValueName)
            if ($val -and (Test-Path (Join-Path $val $MarkerFile))) {
                return (Resolve-Path $val).Path
            }
        }
    }

    # 6. Multi-drive heuristic directory scan (+ user LocalAppData\Programs)
    $drives = [System.IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady } | Select-Object -ExpandProperty RootDirectory
    $subContainers = @("", "Program Files", "Program Files (x86)", "MyAPP\Tool", "MyAPP\Tools", "MyAPP\Sec", "Tools", "Sec")

    $scanBases = New-Object System.Collections.Generic.List[string]
    if ($env:LOCALAPPDATA) { $scanBases.Add((Join-Path $env:LOCALAPPDATA "Programs")) }
    foreach ($drv in $drives) {
        $drvPath = $drv.FullName
        foreach ($sub in $subContainers) {
            $scanBases.Add($(if ($sub) { Join-Path $drvPath $sub } else { $drvPath }))
        }
    }

    foreach ($baseDir in $scanBases) {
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

    return $null
}

function Resolve-AppDirectory {
    <#
    .SYNOPSIS
        Finds an application directory automatically or prompts the user interactively,
        persisting the resolved path in HKCU:\Software\tool-scripts\Paths.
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
        -AppName $AppName `
        -OverridePath $OverridePath `
        -ScriptDir $ScriptDir `
        -RegistryDisplayPattern $RegistryDisplayPattern `
        -CustomRegistryKeys $CustomRegistryKeys `
        -DirNamePatterns $DirNamePatterns

    if ($found) {
        Set-SavedAppPath -AppName $AppName -Path $found | Out-Null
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
            $resolved = (Resolve-Path $custom).Path
            Set-SavedAppPath -AppName $AppName -Path $resolved | Out-Null
            return $resolved
        }
        Write-Host "  [X] 錯誤：在 '$custom' 中找不到 $MarkerFile，請重新確認！" -ForegroundColor Red
    }
}
