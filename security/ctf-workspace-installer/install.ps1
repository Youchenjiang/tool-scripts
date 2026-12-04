# ==============================================================================
# @tool-id: ctf-workspace
# @version: 1.0.0
# ==============================================================================
<#
CTF 工作區一鍵安裝程式（Windows 端）
  裝好之後這台電腦會有：WSL2 + Kali Linux、CTF 工具、HexStrike AI、Docker Desktop 與解題用映像檔、
  VS Code + Claude Code、以及工作區（skill、子 Agent、腳本、範本、MCP 設定）。

  一般用法：雙擊 install.bat（它會以系統管理員身分執行這支腳本）。
  可重複執行：已完成的部分會跳過。中途需要重新開機時，登入後會自動接續。

參數
  -KaliUser <名稱>        Kali 裡的使用者名稱（預設：Windows 使用者名稱轉小寫）
  -WorkspaceName <名稱>   工作區資料夾名稱，位於 Kali 的 ~/ctf/<名稱>（預設 workspace）
  -DistroName <名稱>      WSL 發行版名稱（預設 kali-linux）
  -SkipDocker             不安裝 Docker Desktop、不拉映像檔
  -SkipVSCode             不安裝 VS Code 與擴充套件
  -SkipPassword           不設定 Kali 密碼（測試用；沒有密碼就不能用 sudo）
  -Yes                    不詢問直接開始
#>
[CmdletBinding()]
param(
  [string]$KaliUser = '',
  [string]$WorkspaceName = 'workspace',
  [string]$DistroName = 'kali-linux',
  [switch]$SkipDocker,
  [switch]$SkipVSCode,
  [switch]$SkipPassword,
  [switch]$Yes
)
$ErrorActionPreference = 'Continue'
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$StateDir = Join-Path $env:LOCALAPPDATA 'ctf-installer'
New-Item -ItemType Directory -Force $StateDir | Out-Null
$LogFile = Join-Path $StateDir 'install.log'
$RunOnceKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
$Results = New-Object System.Collections.ArrayList

#region CommonLibLoader
$__repoRoot = Split-Path -Parent (Split-Path -Parent $Here)
$__tuiPath = Join-Path $__repoRoot "common\lib\ps\Tui.ps1"
$__hasTui = Test-Path $__tuiPath
if ($__hasTui) {
  . $__tuiPath
  Set-TuiLogFile -Path $LogFile
}
#endregion CommonLibLoader

function Say($msg, $color = 'Gray') { Write-Host $msg -ForegroundColor $color; Add-Content -Path $LogFile -Value ("{0} {1}" -f (Get-Date -Format 'HH:mm:ss'), $msg) -Encoding UTF8 }
function Head($msg) { if ($__hasTui) { Write-Host ''; Write-TuiBanner -Title $msg } else { Say ''; Say ("=== {0} ===" -f $msg) 'Cyan' } }
function Note($name, $ok, $detail = '') { [void]$Results.Add([pscustomobject]@{ Step = $name; OK = $ok; Detail = $detail }); if ($ok) { if ($__hasTui) { Write-TuiInfo ("{0} {1}" -f $name, $detail) } else { Say ("[ OK ] {0} {1}" -f $name, $detail) 'Green' } } else { if ($__hasTui) { Write-TuiErr ("{0} {1}" -f $name, $detail) } else { Say ("[FAIL] {0} {1}" -f $name, $detail) 'Red' } } }
function Test-Admin { ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
function Invoke-Wsl { param([string[]]$WslArgs) $env:WSL_UTF8 = '1'; & wsl.exe --cd / @WslArgs 2>&1 | ForEach-Object { "$_".Trim() } }
function Last-Match($lines, $pattern) { @($lines) | Where-Object { "$_" -match $pattern } | Select-Object -Last 1 }
function Get-Distros { $env:WSL_UTF8 = '1'; (& wsl.exe -l -q 2>$null) | ForEach-Object { ("$_" -replace "`0", '').Trim() } | Where-Object { $_ } }
function To-WslPath([string]$p) { $full = (Resolve-Path $p).Path; '/mnt/' + $full.Substring(0, 1).ToLower() + ($full.Substring(2) -replace '\\', '/') }
function Request-Reboot($why) {
  $bat = Join-Path $Here 'install.bat'
  New-Item -Path $RunOnceKey -Force | Out-Null
  Set-ItemProperty -Path $RunOnceKey -Name 'CTFWorkspaceInstaller' -Value ('"{0}"' -f $bat)
  Say ''
  Say $why 'Yellow'
  Say '重新開機並登入後，安裝程式會自動接續。' 'Yellow'
  $a = Read-Host '現在重新開機嗎？(Y/N)'
  if ($a -match '^[Yy]') { Restart-Computer -Force } else { Say '請自行重新開機；登入後安裝會自動接續（或再執行一次 install.bat）。' 'Yellow' }
  exit 0
}

# ------------------------------------------------------------------ 0. 說明與同意
if (-not $KaliUser) { $KaliUser = ($env:USERNAME.ToLower() -replace '[^a-z0-9_-]', '') }
if ($KaliUser -notmatch '^[a-z_][a-z0-9_-]{0,30}$') { $KaliUser = 'ctf' }
if ($WorkspaceName -notmatch '^[A-Za-z0-9._-]+$') { Say '工作區名稱只能用英數字、點、底線、連字號。' 'Red'; exit 2 }

Head 'CTF 工作區安裝程式'
Say "安裝包位置：$Here"
Say "Kali 使用者：$KaliUser　　工作區：~/ctf/$WorkspaceName　　WSL 發行版：$DistroName"
Say ''
Say '將會進行：'
Say '  1. 啟用 WSL2 並安裝 Kali Linux（可能需要重新開機一次）'
Say '  2. 在 Kali 建立使用者（中途會請你自己輸入一組密碼）'
if (-not $SkipDocker) { Say '  3. 用 winget 安裝 Docker Desktop（第一次啟動時，需要你在它的視窗裡自行同意授權條款）' }
if (-not $SkipVSCode) { Say '  4. 用 winget 安裝 VS Code，以及 WSL、Claude Code 兩個擴充套件' }
Say '  5. 在 Kali 安裝 CTF 工具、HexStrike AI、Ghidra、.NET 等（下載量大，約 40–60 分鐘）'
Say '  6. 建立工作區，下載解題用的 Docker 映像檔（Ubuntu 四個版本與 SageMath，約 10 GB）'
Say ''
Say '注意：繼續執行代表你同意 winget 套件來源與上述軟體各自的授權條款；全程需要網路，建議系統碟至少有 60 GB 可用空間。' 'Yellow'
if (-not $Yes) {
  $go = if ($__hasTui) { Read-TuiConfirm -Prompt '開始安裝嗎？' -Default $false } else { (Read-Host '開始安裝嗎？(Y/N)') -match '^[Yy]' }
  if (-not $go) { Say '已取消，沒有做任何變更。'; exit 0 }
}
Remove-ItemProperty -Path $RunOnceKey -Name 'CTFWorkspaceInstaller' -ErrorAction SilentlyContinue

# ------------------------------------------------------------------ 1. 事前檢查
Head '事前檢查'
$os = Get-CimInstance Win32_OperatingSystem
$build = [int]$os.BuildNumber
if ($build -lt 19041) { Note 'Windows 版本' $false "組建 $build 太舊，WSL2 需要 Windows 10 2004（19041）以上"; exit 1 } else { Note 'Windows 版本' $true "$($os.Caption) 組建 $build" }
$sysDrive = Get-PSDrive -Name $env:SystemDrive.TrimEnd(':')
$freeGB = [math]::Round($sysDrive.Free / 1GB)
Note '磁碟空間' ($freeGB -ge 40) "系統碟可用 $freeGB GB$(if ($freeGB -lt 60) { '（低於建議的 60 GB）' })"
$virt = (Get-CimInstance Win32_Processor | Select-Object -First 1).VirtualizationFirmwareEnabled
$hyper = (Get-CimInstance Win32_ComputerSystem).HypervisorPresent
if (-not ($virt -or $hyper)) { Say '偵測不到 CPU 虛擬化。若稍後 WSL 啟動失敗，請到 BIOS/UEFI 開啟 Intel VT-x 或 AMD-V。' 'Yellow' }
$hasWinget = [bool](Get-Command winget.exe -ErrorAction SilentlyContinue)
if (-not $hasWinget -and -not ($SkipDocker -and $SkipVSCode)) { Say '找不到 winget。請先從 Microsoft Store 安裝「應用程式安裝程式」(App Installer)，再重新執行。' 'Red'; Note 'winget' $false; exit 1 }

# ------------------------------------------------------------------ 2. WSL2
Head 'WSL2'
$wslOk = $false
if (Get-Command wsl.exe -ErrorAction SilentlyContinue) {
  $env:WSL_UTF8 = '1'
  & wsl.exe --status *> $null
  if ($LASTEXITCODE -eq 0) { $wslOk = $true }
}
if (-not $wslOk) {
  if (-not (Test-Admin)) { Say '啟用 WSL 需要系統管理員權限，請用 install.bat 啟動。' 'Red'; exit 1 }
  Say '正在啟用 WSL（wsl --install --no-distribution）…'
  & wsl.exe --install --no-distribution 2>&1 | ForEach-Object { Say "  $_" }
  Request-Reboot '已啟用 WSL 所需的 Windows 功能，必須重新開機才能繼續。'
}
& wsl.exe --set-default-version 2 2>&1 | Out-Null
Note 'WSL2' $true

# ------------------------------------------------------------------ 3. Kali 發行版與使用者
Head "Kali Linux（$DistroName）"
if ((Get-Distros) -notcontains $DistroName) {
  Say '正在下載並安裝 Kali Linux…'
  if ($DistroName -eq 'kali-linux') { & wsl.exe --install -d kali-linux --no-launch 2>&1 | ForEach-Object { Say "  $_" } }
  else { & wsl.exe --install kali-linux --name $DistroName --no-launch 2>&1 | ForEach-Object { Say "  $_" } }
}
if ((Get-Distros) -notcontains $DistroName) { Note 'Kali 發行版' $false '安裝失敗。若剛啟用 WSL，請重新開機後再執行一次。'; exit 1 }
$rootId = Last-Match (Invoke-Wsl @('-d', $DistroName, '-u', 'root', '--', 'id', '-u')) '^\d+$'
if ("$rootId" -ne '0') { Note 'Kali 發行版' $false "無法以 root 進入 $DistroName。請先手動執行一次「wsl -d $DistroName」完成初始化，再重新執行安裝。"; exit 1 }
Note 'Kali 發行版' $true

$pkgWsl = To-WslPath $Here
$seen = Last-Match (Invoke-Wsl @('-d', $DistroName, '-u', 'root', '--', 'bash', '-c', "test -f '$pkgWsl/kali/setup-kali.sh' && echo PKG_VISIBLE")) '^PKG_VISIBLE$'
if (-not $seen) { Note '安裝包' $false "Kali 裡讀不到安裝包（$pkgWsl）。請把安裝包放在本機磁碟（例如 C:\ctf-installer）再執行。"; exit 1 }
Invoke-Wsl @('-d', $DistroName, '-u', 'root', '--', 'bash', "$pkgWsl/kali/init-user.sh", $KaliUser) | ForEach-Object { Say "  $_" }
$uid = Last-Match (Invoke-Wsl @('-d', $DistroName, '-u', 'root', '--', 'id', '-u', $KaliUser)) '^\d+$'
if (-not $uid) { Note 'Kali 使用者' $false "建立 $KaliUser 失敗"; exit 1 }
$pwState = Last-Match (Invoke-Wsl @('-d', $DistroName, '-u', 'root', '--', 'passwd', '-S', $KaliUser)) ("^" + [regex]::Escape($KaliUser) + "\s+\S")
if (-not $SkipPassword -and "$pwState" -notmatch "^\S+\s+P\b") {
  Say ''
  Say "請替 Kali 使用者「$KaliUser」設定密碼（之後用 sudo 時要輸入；輸入時畫面不會顯示）：" 'Yellow'
  & wsl.exe --cd / -d $DistroName -u root -- passwd $KaliUser
}
& wsl.exe --terminate $DistroName 2>&1 | Out-Null
if ($DistroName -eq 'kali-linux') { & wsl.exe --set-default kali-linux 2>&1 | Out-Null }
Note 'Kali 使用者' $true $KaliUser

# ------------------------------------------------------------------ 4. Windows 端的輔助腳本
Head 'Windows 端輔助腳本'
$ToolsDir = Join-Path $env:USERPROFILE 'ctf-tools'
New-Item -ItemType Directory -Force $ToolsDir | Out-Null
Copy-Item (Join-Path $Here 'windows\*.ps1') $ToolsDir -Force
$PortFwd = Join-Path $ToolsDir 'portfwd.ps1'
Note '輔助腳本' (Test-Path $PortFwd) $ToolsDir

# ------------------------------------------------------------------ 5. Docker Desktop
$DockerExe = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
$DockerCli = Join-Path $env:ProgramFiles 'Docker\Docker\resources\bin\docker.exe'
if (-not $SkipDocker) {
  Head 'Docker Desktop'
  if (-not (Test-Path $DockerExe)) {
    Say '正在用 winget 安裝 Docker Desktop…'
    & winget.exe install -e --id Docker.DockerDesktop --accept-source-agreements --accept-package-agreements 2>&1 | ForEach-Object { if ("$_".Trim()) { Add-Content -Path $LogFile -Value "  $_" -Encoding UTF8 } }
  }
  Note 'Docker Desktop 安裝' (Test-Path $DockerExe)
}

# ------------------------------------------------------------------ 6. VS Code 與擴充套件
if (-not $SkipVSCode) {
  Head 'VS Code'
  $codeCmd = @((Join-Path $env:LOCALAPPDATA 'Programs\Microsoft VS Code\bin\code.cmd'), (Join-Path $env:ProgramFiles 'Microsoft VS Code\bin\code.cmd')) | Where-Object { Test-Path $_ } | Select-Object -First 1
  if (-not $codeCmd) {
    Say '正在用 winget 安裝 VS Code…'
    & winget.exe install -e --id Microsoft.VisualStudioCode --accept-source-agreements --accept-package-agreements 2>&1 | ForEach-Object { if ("$_".Trim()) { Add-Content -Path $LogFile -Value "  $_" -Encoding UTF8 } }
    $codeCmd = @((Join-Path $env:LOCALAPPDATA 'Programs\Microsoft VS Code\bin\code.cmd'), (Join-Path $env:ProgramFiles 'Microsoft VS Code\bin\code.cmd')) | Where-Object { Test-Path $_ } | Select-Object -First 1
  }
  if ($codeCmd) {
    foreach ($ext in 'ms-vscode-remote.remote-wsl', 'anthropic.claude-code') { & $codeCmd --install-extension $ext --force 2>&1 | Out-Null }
    $exts = & $codeCmd --list-extensions 2>$null
    Note 'VS Code' $true
    Note 'VS Code 擴充套件' (($exts -contains 'ms-vscode-remote.remote-wsl') -and ($exts -contains 'anthropic.claude-code')) 'WSL、Claude Code'
  } else { Note 'VS Code' $false '安裝失敗，可稍後自行安裝' }
}

# ------------------------------------------------------------------ 7. 啟動 Docker Desktop（讓 Kali 端的安裝可以順便拉映像檔）
$dockerReady = $false
if (-not $SkipDocker -and (Test-Path $DockerExe)) {
  Head '啟動 Docker Desktop'
  if (Test-Path $DockerCli) { & $DockerCli info *> $null; if ($LASTEXITCODE -eq 0) { $dockerReady = $true } }
  if (-not $dockerReady) {
    Start-Process $DockerExe
    Say '已開啟 Docker Desktop。第一次啟動請在它的視窗裡同意授權條款（可略過登入與問卷）。' 'Yellow'
    Say '等待 Docker 引擎啟動（最多 10 分鐘）…'
    for ($i = 0; $i -lt 120 -and -not $dockerReady; $i++) {
      Start-Sleep -Seconds 5
      if (Test-Path $DockerCli) { & $DockerCli info *> $null; if ($LASTEXITCODE -eq 0) { $dockerReady = $true } }
    }
  }
  if ($dockerReady) {
    $inKali = Last-Match (Invoke-Wsl @('-d', $DistroName, '--', 'bash', '-lc', 'docker version --format ok 2>/dev/null')) '^ok$'
    if (-not $inKali) {
      Say "Docker 引擎已啟動，但 $DistroName 裡還不能用 docker。" 'Yellow'
      Say "請到 Docker Desktop → Settings → Resources → WSL integration，開啟 $DistroName 後按 Apply & restart。" 'Yellow'
      Read-Host '設定好後按 Enter 繼續（要略過也直接按 Enter）' | Out-Null
    }
    Note 'Docker 引擎' $true
  } else { Note 'Docker 引擎' $false '10 分鐘內沒有啟動；映像檔稍後可在工作區執行 ./up.sh 後補拉' }
}

# ------------------------------------------------------------------ 8. Kali 端安裝（最久的一步）
Head 'Kali 端安裝（工具、HexStrike、工作區）'
Say '這一步要 40–60 分鐘，請讓視窗保持開啟、電腦不要進入睡眠。進度會持續顯示；紀錄在 Kali 的 /var/log/ctf-install.log。'
& wsl.exe --cd / -d $DistroName -u root -- bash "$pkgWsl/kali/setup-kali.sh" $KaliUser $WorkspaceName $pkgWsl ($PortFwd -replace '\\', '/') $DistroName $(if ($SkipDocker) { '1' } else { '0' })
$kaliRc = $LASTEXITCODE
Note 'Kali 端安裝' ($kaliRc -eq 0) $(if ($kaliRc -ne 0) { '有步驟失敗，見上方 [FAIL] 行；可再執行一次 install.bat 補裝' })

# ------------------------------------------------------------------ 9. 在 WSL 端安裝 Claude Code 擴充套件、建立桌面捷徑
if (-not $SkipVSCode) {
  Invoke-Wsl @('-d', $DistroName, '--', 'bash', '-lc', 'command -v code >/dev/null 2>&1 && code --install-extension anthropic.claude-code --force >/dev/null 2>&1; true') | Out-Null
}
$wsUnc = "\\wsl.localhost\$DistroName\home\$KaliUser\ctf\$WorkspaceName"
$batSrc = Join-Path $wsUnc 'start-windows.bat'
if (Test-Path $batSrc) {
  $desktop = [Environment]::GetFolderPath('Desktop')
  Copy-Item $batSrc (Join-Path $desktop 'CTF 工作區.bat') -Force
  Note '桌面捷徑' $true 'CTF 工作區.bat'
}

# ------------------------------------------------------------------ 結果
Head '安裝結果'
foreach ($r in $Results) { Say ("  {0} {1} {2}" -f $(if ($r.OK) { '[ OK ]' } else { '[FAIL]' }), $r.Step, $r.Detail) $(if ($r.OK) { 'Green' } else { 'Red' }) }
Say ''
Say '接下來：'
Say '  1. 雙擊桌面的「CTF 工作區.bat」：啟動 Docker 與 HexStrike、跑環境檢查、開啟 VS Code。'
Say '  2. 在 VS Code 的 Claude Code 面板登入你的帳號（第一次使用需要）。'
Say "  3. 填寫工作區的 docs/比賽資訊.md，之後輸入 /autopilot 或直接貼題目。"
Say ''
Say "工作區位置：$wsUnc"
Say "安裝紀錄：$LogFile"
if (@($Results | Where-Object { -not $_.OK }).Count -gt 0) { exit 1 } else { exit 0 }
