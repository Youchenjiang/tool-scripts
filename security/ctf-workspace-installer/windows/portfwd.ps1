# Port forwarding from this Windows host to Kali (WSL2 NAT) for CTF reverse connections.
#   portfwd.ps1 status
#   portfwd.ps1 on  -WslIp 172.x.x.x [-Ports 4444,4445,8000,9001]
#   portfwd.ps1 off [-Ports ...]
# "on"/"off" need administrator rights; the script asks for elevation (UAC) by itself.
param(
  [ValidateSet('on','off','status')][string]$Action = 'status',
  [string]$WslIp = '',
  [string]$Ports = '4444,4445,8000,9001',
  [switch]$Elevated
)
$RuleName = 'CTF-PortFwd'
$Log = Join-Path $PSScriptRoot 'portfwd.log'
$PortList = $Ports.Split(',') | ForEach-Object { [int]$_.Trim() }

function Show-Status {
  'portproxy rules:'
  $out = netsh interface portproxy show v4tov4
  if (($out | Where-Object { $_ -match '\d' })) { $out | Where-Object { $_.Trim() } } else { '  (none)' }
  $r = Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue
  if ($r) { "firewall rule: $RuleName enabled=$($r.Enabled) ports=$(($r | Get-NetFirewallPortFilter).LocalPort -join ',')" } else { 'firewall rule: (none)' }
  'host addresses: ' + ((Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notmatch '^(127|169\.254|172\.(1[6-9]|2\d|3[01])\.)' } | ForEach-Object { "$($_.InterfaceAlias)=$($_.IPAddress)" }) -join '  ')
}

if ($Action -eq 'status') { Show-Status; exit 0 }
if ($Action -eq 'on' -and $WslIp -notmatch '^\d+\.\d+\.\d+\.\d+$') { 'ERROR: -WslIp <kali ip> is required for "on"'; exit 2 }

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  if ($Elevated) { 'ERROR: still not elevated'; exit 3 }
  Remove-Item $Log -ErrorAction SilentlyContinue
  $argList = @('-NoProfile','-ExecutionPolicy','RemoteSigned','-File',"`"$PSCommandPath`"",$Action,'-Ports',$Ports,'-Elevated')
  if ($WslIp) { $argList += @('-WslIp',$WslIp) }
  try { Start-Process powershell.exe -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList $argList -ErrorAction Stop }
  catch { 'ERROR: elevation was declined or failed - nothing changed'; exit 4 }
  if (Test-Path $Log) { Get-Content $Log }
  Show-Status
  exit 0
}

# ---- elevated part ----
& {
  foreach ($p in $PortList) { netsh interface portproxy delete v4tov4 listenaddress=0.0.0.0 listenport=$p | Out-Null }
  Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue | Remove-NetFirewallRule
  if ($Action -eq 'on') {
    foreach ($p in $PortList) {
      netsh interface portproxy add v4tov4 listenaddress=0.0.0.0 listenport=$p connectaddress=$WslIp connectport=$p | Out-Null
    }
    New-NetFirewallRule -DisplayName $RuleName -Direction Inbound -Action Allow -Protocol TCP -LocalPort $PortList -Profile Any | Out-Null
    "ON: ports $Ports -> ${WslIp} (firewall rule $RuleName added)"
  } else {
    "OFF: ports $Ports removed, firewall rule $RuleName removed"
  }
} *>&1 | Out-File -FilePath $Log -Encoding ascii
