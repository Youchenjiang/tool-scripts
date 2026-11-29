# ==============================================================================
# Common Micro-Library: Shortcut
# Provides Windows Desktop + Start Menu (Programs) dual shortcut registration
# and silent WScript VBS wrapper generation (zero console flash).
# ==============================================================================

function New-SilentVbsLauncher {
    <#
    .SYNOPSIS
        Generates a pure-ASCII VBS wrapper that launches TargetCommand silently (window style 0).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$VbsPath,

        [Parameter(Mandatory = $true)]
        [string]$TargetRelativeOrFullCommand
    )

    $vbsLines = @(
        'Set WshShell = CreateObject("WScript.Shell")',
        'Set FSO = CreateObject("Scripting.FileSystemObject")',
        'strDir = FSO.GetParentFolderName(WScript.ScriptFullName)'
    )

    if ([System.IO.Path]::IsPathRooted($TargetRelativeOrFullCommand)) {
        $vbsLines += ('WshShell.Run """" & "' + $TargetRelativeOrFullCommand + '" & """", 0, False')
    } else {
        $vbsLines += ('WshShell.Run """" & strDir & "\' + $TargetRelativeOrFullCommand + '""", 0, False')
    }

    $vbsContent = $vbsLines -join "`r`n"
    Set-Content -Path $VbsPath -Value $vbsContent -Encoding ASCII
    return $VbsPath
}

function New-DualShortcuts {
    <#
    .SYNOPSIS
        Registers Desktop and Start Menu (Programs) shortcuts for instant Windows Search launch.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ShortcutName,

        [Parameter(Mandatory = $true)]
        [string]$TargetPath,

        [string]$Arguments = "",
        [string]$WorkingDirectory = "",
        [string]$IconPath = "",
        [string]$Description = ""
    )

    $destinations = @(
        @{ Label = "桌面"; Path = Join-Path ([Environment]::GetFolderPath('Desktop')) "$ShortcutName.lnk" },
        @{ Label = "開始功能表"; Path = Join-Path ([Environment]::GetFolderPath('Programs')) "$ShortcutName.lnk" }
    )

    try {
        $wsh = New-Object -ComObject WScript.Shell
        foreach ($dst in $destinations) {
            $sc = $wsh.CreateShortcut($dst.Path)
            $sc.TargetPath = $TargetPath
            if ($Arguments) { $sc.Arguments = $Arguments }
            if ($WorkingDirectory) { $sc.WorkingDirectory = $WorkingDirectory }
            if ($IconPath -and (Test-Path $IconPath)) {
                $sc.IconLocation = "$IconPath, 0"
            }
            if ($Description) { $sc.Description = $Description }
            $sc.Save()
            Write-Host "  [+] 已建立$($dst.Label)捷徑：$($dst.Path)" -ForegroundColor Green
        }
        return $true
    } catch {
        Write-Host "  [!] 建立捷徑失敗：$($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
}

function Test-DualShortcuts {
    <#
    .SYNOPSIS
        Checks whether Desktop and Start Menu shortcuts exist for ShortcutName.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ShortcutName
    )

    $desktopPath = Join-Path ([Environment]::GetFolderPath('Desktop')) "$ShortcutName.lnk"
    $startPath   = Join-Path ([Environment]::GetFolderPath('Programs')) "$ShortcutName.lnk"

    return @{
        Desktop   = (Test-Path $desktopPath)
        StartMenu = (Test-Path $startPath)
    }
}
