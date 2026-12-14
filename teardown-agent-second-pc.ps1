# Requires -RunAsAdministrator
<#
  TEARDOWN: removes the second agent session and everything tied to it.
  Usage (elevated PowerShell):
    .\teardown-agent-second-pc.ps1 -AgentUser agent [-MainUser User]
  Does NOT touch: your profile data, desk-mcp, memory MCP, installed programs.
#>
param(
  [string]$AgentUser = 'agent',
  [string]$MainUser = $env:USERNAME
)
$ErrorActionPreference = 'Continue'
$log = 'C:\Users\Public\agent-session-teardown.log'
function W($m) { ((Get-Date).ToString('HH:mm:ss') + ' ' + ($m | Out-String).TrimEnd()) | Out-File $log -Append -Encoding utf8 }
W "=== teardown: agent user '$AgentUser' ==="

# 1) log the agent off if the session is running
$sessionId = (Get-Process -EA SilentlyContinue | Where-Object { $_.ProcessName -eq 'explorer' } |
  ForEach-Object { $_.SessionId })
$sess = query.exe session 2>$null | Select-String $AgentUser
if ($sess) {
  $sidNum = ($sess -split '\s+')[2]
  W ("logoff session " + $sidNum)
  logoff.exe $sidNum 2>$null
  Start-Sleep -Seconds 3
}

# 2) remove scheduled tasks that may reference the agent
Get-ScheduledTask -EA SilentlyContinue | Where-Object {
  $_.Principal.UserId -like "*$AgentUser*"
} | ForEach-Object {
  & schtasks.exe /delete /tn $_.TaskPath$_TaskName /f 2>$null
  W ("task removed: " + $_.TaskName)
}

# 3) remove ACL grants for the agent on main user's folders
$agentRef = "$env:COMPUTERNAME\$AgentUser"
foreach ($p in @(
  "C:\Users\$MainUser",
  "C:\Users\$MainUser\AppData\Local",
  "C:\Users\$MainUser\AppData\Local\Programs",
  "C:\Users\$MainUser\.deepai-code",
  "C:\Users\$MainUser\.deepai-code\tools",
  "C:\Users\$MainUser\.deepai-code\workspaces",
  "C:\Users\$MainUser\.deepai-code\userdata",
  "C:\Users\$MainUser\.deepai-code\userdata\memory",
  "C:\Users\$MainUser\AppData\Local\Programs\deepai-code-desktop")) {
  if (Test-Path $p) { & icacls.exe $p /remove:g $agentRef 2>&1 | Out-Null }
}
W "ACL grants removed"

# 4) delete the agent profile (incl. junctions and cloned tdata)
$agentHome = "C:\Users\$AgentUser"
$profKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
Get-ChildItem $profKey -EA SilentlyContinue | ForEach-Object {
  $v = (Get-ItemProperty $_.PSPath -EA SilentlyContinue).ProfileImagePath
  if ($v -eq $agentHome) {
    Remove-Item $_.PSPath -Recurse -Force
    W ("profile registry entry removed: " + $_.PSChildName)
  }
}
if (Test-Path $agentHome) {
  # remove junctions first (they point into the main profile!)
  Get-ChildItem "$agentHome\.deepai-code" -Force -EA SilentlyContinue | Where-Object { $_.LinkType -eq 'Junction' } |
    ForEach-Object { $tgt = $_.Target; (Get-Item $_.FullName).Delete(); W ("junction removed: " + $_.Name + " -> " + $tgt) }
  Remove-Item $agentHome -Recurse -Force -EA SilentlyContinue
  if (Test-Path $agentHome) { W "WARN: profile folder not fully removed - check manually" } else { W "profile folder removed" }
}

# 5) delete task queue folder
if (Test-Path 'C:\Users\Public\agent-cc') { Remove-Item 'C:\Users\Public\agent-cc' -Recurse -Force; W "task queue removed" }

# 6) delete the account
if (Get-LocalUser -Name $AgentUser -EA SilentlyContinue) {
  Remove-LocalUser -Name $AgentUser
  W "user account deleted"
}
W "=== DONE (desk-mcp and main profile untouched) ==="
Write-Host "OK. Log: $log"
