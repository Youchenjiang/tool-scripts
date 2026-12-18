# Build the teammate kit: workspace.tar.gz from workspace/, a credential / personal-data scan, eof-teammate-kit.zip, loose manuals.
#   powershell -NoProfile -ExecutionPolicy Bypass -File build-kit.ps1 -OutDir <folder>
param(
  [string]$OutDir = (Join-Path $PSScriptRoot 'dist'),
  [string]$ZipName = 'eof-teammate-kit.zip',
  [string[]]$ExtraForbidden = @()     # extra strings that must not appear anywhere (e.g. the builder's user name)
)
$ErrorActionPreference = 'Stop'
$Here = $PSScriptRoot
New-Item -ItemType Directory -Force $OutDir | Out-Null
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("eofkit_" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $tmp | Out-Null
try {
  # 1. workspace tarball (LF everywhere, no caches)
  Get-ChildItem (Join-Path $Here 'workspace') -Recurse -Force -Directory -Filter '__pycache__' | Remove-Item -Recurse -Force
  Get-ChildItem (Join-Path $Here 'workspace') -Recurse -Force -File | Where-Object { [IO.File]::ReadAllBytes($_.FullName) -contains 13 } | ForEach-Object { throw "CRLF in workspace file: $($_.FullName)" }
  $tar = Join-Path $Here 'workspace.tar.gz'
  if (Test-Path $tar) { Remove-Item $tar }
  & tar.exe -czf $tar -C (Join-Path $Here 'workspace') .
  if ($LASTEXITCODE -ne 0) { throw 'tar failed' }

  # 2. stage
  $stage = Join-Path $tmp 'eof-teammate-kit'
  New-Item -ItemType Directory $stage | Out-Null
  foreach ($f in 'install.bat', 'install-extras.bat', 'preflight.bat', 'install.ps1', 'workspace.tar.gz', 'README.md', 'README.zh-TW.md') { Copy-Item (Join-Path $Here $f) $stage }
  Copy-Item (Join-Path $Here 'kali') (Join-Path $stage 'kali') -Recurse
  Copy-Item (Join-Path $Here 'windows') (Join-Path $stage 'windows') -Recurse
  foreach ($f in 'eof-manual.zh-TW.md', 'eof-team-rules.zh-TW.md') { Copy-Item (Join-Path $Here "docs\$f") $stage }

  # 3. scan staged files and the tarball contents for credentials / personal data
  $x = Join-Path $tmp 'ws'; New-Item -ItemType Directory $x | Out-Null
  & tar.exe -xzf (Join-Path $stage 'workspace.tar.gz') -C $x
  $bad = @('BEGIN [A-Z ]*PRIVATE KEY', 'PrivateKey\s*=', '(?i)\bpassword\s*[:=]\s*\S{4,}', '(?i)(api[_-]?key|secret|CTF_TOKEN)\s*=\s*[A-Za-z0-9_\-]{8,}', 'sk-ant-[A-Za-z0-9]', 'ghp_[A-Za-z0-9]{20}', 'C:\\Users\\[A-Za-z0-9_.-]+', '@gmail\.com', 'eofq_peer', '\b10\.13\.\d+\.\d+') + $ExtraForbidden
  # technique-reference skills (ctf-*) contain example passwords / IPs / e-mails by nature: only the hard secrets and personal strings apply there
  $strict = @('BEGIN [A-Z ]*PRIVATE KEY', 'PrivateKey\s*=', 'sk-ant-[A-Za-z0-9]', 'ghp_[A-Za-z0-9]{20}', 'eofq_peer') + $ExtraForbidden
  $hits = New-Object System.Collections.ArrayList
  foreach ($root in $stage, $x) {
    Get-ChildItem $root -Recurse -File -Force | ForEach-Object {
      if ($_.Extension -in '.conf', '.pem', '.key', '.pfx', '.ovpn') { [void]$hits.Add("forbidden file type: $($_.FullName)"); return }
      if ($_.Name -eq 'workspace.tar.gz') { return }
      $txt = [IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)
      $pats = if ($_.FullName -match '\\.claude\\skills\\ctf-') { $strict } else { $bad }
      foreach ($p in $pats) { if ($txt -match $p) { [void]$hits.Add("$($_.FullName.Substring($root.Length)) matches /$p/ : $($Matches[0])") } }
    }
  }
  if ($hits.Count) { $hits | ForEach-Object { Write-Host "SCAN HIT: $_" -ForegroundColor Red }; throw "credential/personal-data scan failed ($($hits.Count) hits)" }
  Write-Host 'scan: clean' -ForegroundColor Green

  # 4. zip (forward-slash entry names)
  Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
  $zip = Join-Path $OutDir $ZipName
  if (Test-Path $zip) { Remove-Item $zip }
  $fs = [IO.File]::Create($zip); $za = New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create)
  Get-ChildItem $stage -Recurse -File | ForEach-Object {
    $rel = 'eof-teammate-kit/' + $_.FullName.Substring($stage.Length + 1).Replace('\', '/')
    [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($za, $_.FullName, $rel, [IO.Compression.CompressionLevel]::Optimal)
  }
  $za.Dispose(); $fs.Dispose()
  foreach ($f in 'eof-manual.zh-TW.md', 'eof-team-rules.zh-TW.md') { Copy-Item (Join-Path $Here "docs\$f") $OutDir -Force }
  $sha = (Get-FileHash $zip -Algorithm SHA256).Hash
  Write-Host ("zip: {0}  ({1:N0} bytes)  sha256 {2}" -f $zip, (Get-Item $zip).Length, $sha)
  [IO.File]::WriteAllText((Join-Path $OutDir 'SHA256.txt'), "$sha  $ZipName`r`n")
} finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
