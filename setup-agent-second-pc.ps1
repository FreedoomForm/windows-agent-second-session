# Requires -RunAsAdministrator
<#
  SETUP: second interactive Windows session for an AI agent (DeepAI Code / pi).
  Idempotent - safe to re-run.
  Usage (elevated PowerShell):
    .\setup-agent-second-pc.ps1 -AgentUser agent -AgentPassword 'YourPassword123!' [-CloneTelegram]
#>
param(
  [string]$AgentUser = 'agent',
  [Parameter(Mandatory=$true)][string]$AgentPassword,
  [string]$MainUser = $env:USERNAME,
  [switch]$CloneTelegram
)
$ErrorActionPreference = 'Continue'
$machine = $env:COMPUTERNAME
$mainHome  = "C:\Users\$MainUser"
$agentHome = "C:\Users\$AgentUser"
$agentDeep = "$agentHome\.deepai-code"
$log = 'C:\Users\Public\agent-session-setup.log'
function W($m) { ((Get-Date).ToString('HH:mm:ss') + ' ' + ($m | Out-String).TrimEnd()) | Out-File $log -Append -Encoding utf8 }
W "=== setup: agent user '$AgentUser' ==="

# 1) local admin account
if (-not (Get-LocalUser -Name $AgentUser -EA SilentlyContinue)) {
  New-LocalUser -Name $AgentUser -Password (ConvertTo-SecureString $AgentPassword -AsPlainText -Force) -AccountNeverExpires -PasswordNeverExpires | Out-Null
  W "user created"
} else {
  Set-LocalUser -Name $AgentUser -Password (ConvertTo-SecureString $AgentPassword -AsPlainText -Force)
  W "user exists, password updated"
}
try { Add-LocalGroupMember -Group 'Administrators' -Member $AgentUser -EA Stop; W "added to Administrators" } catch { W ("admins: " + $_.Exception.Message) }

# 2) profile skeleton
foreach ($d in @("$agentHome",'Desktop','Documents','Downloads','AppData','AppData\Local','AppData\Roaming',
                 "$agentHome\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup",
                 '.deepai-code','.deepai-code\userdata','.deepai-code\userdata\deepai','.deepai-code\userdata\deepai\pi','.deepai-code\userdata\deepai\pi\deepai')) {
  New-Item -ItemType Directory -Force -Path (Join-Path $agentHome $d) | Out-Null
}
W "profile skeleton done"

# 3) junctions to shared agent data (no copies)
$sid = (Get-LocalUser -Name $AgentUser).SID.Value
foreach ($j in @(
  @{ link = "$agentDeep\tools";           target = "$mainHome\.deepai-code\tools" },
  @{ link = "$agentDeep\workspaces";      target = "$mainHome\.deepai-code\workspaces" },
  @{ link = "$agentDeep\userdata\memory"; target = "$mainHome\.deepai-code\userdata\memory" })) {
  if (-not (Test-Path $j.link)) { New-Item -ItemType Junction -Path $j.link -Target $j.target | Out-Null }
  W ("junction: " + $j.link + " -> " + $j.target)
}

# 4) copy only small agent configs
$piSrc = "$mainHome\.deepai-code\userdata\deepai\pi\deepai"
$piDst = "$agentDeep\userdata\deepai\pi\deepai"
New-Item -ItemType Directory -Force -Path $piDst | Out-Null
foreach ($f in @('mcp.json','APPEND_SYSTEM.md','trust.json','settings.json','models.json','models-store.json','auth.json')) {
  if (Test-Path "$piSrc\$f") { Copy-Item "$piSrc\$f" "$piDst\$f" -Force }
}
if (Test-Path "$piSrc\sessions") { Copy-Item "$piSrc\sessions" "$piDst\sessions" -Recurse -Force }
W "agent configs copied"

# 5) precise ACL grants on main user's folders (no recursion)
$agentRef = "$machine\$AgentUser"
$grants = @(
  @{ p = $mainHome;                                  r = '(RX)' },
  @{ p = "$mainHome\AppData\Local";                  r = '(RX)' },
  @{ p = "$mainHome\AppData\Local\Programs";         r = '(RX)' },
  @{ p = "$mainHome\.deepai-code";                   r = '(RX)' },
  @{ p = "$mainHome\.deepai-code\tools";             r = '(OI)(CI)(RX)' },
  @{ p = "$mainHome\.deepai-code\workspaces";        r = '(OI)(CI)(M)' },
  @{ p = "$mainHome\.deepai-code\userdata";          r = '(RX)' },
  @{ p = "$mainHome\.deepai-code\userdata\memory";   r = '(OI)(CI)(M)' },
  @{ p = "$mainHome\AppData\Local\Programs\deepai-code-desktop"; r = '(OI)(CI)(RX)' }
)
foreach ($g in $grants) {
  if (Test-Path $g.p) { & icacls.exe $g.p /grant "${agentRef}:$($g.r)" | Out-Null }
}
W "ACL grants applied (9 paths, no recursion)"

# fix ownership inside agent profile
$ag = New-Object System.Security.Principal.NTAccount($machine, $AgentUser)
foreach ($p in @($agentHome, "$agentHome\AppData", "$agentHome\AppData\Roaming", "$agentDeep")) {
  $a = Get-Acl $p; $a.SetOwner($ag); Set-Acl -LiteralPath $p -AclObject $a
}

# 6) startup: DeepAI Code + worker
$exe = "$mainHome\AppData\Local\Programs\deepai-code-desktop\DeepAI Code.exe"
Set-Content "$agentHome\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\DeepAI Code.cmd" "@echo off`r`nstart `"`" `"$exe`"" -Encoding ascii
Set-Content "$agentHome\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\Worker.cmd" "@echo off`r`nstart `"cmd`" /min `"C:\Users\Public\agent-cc\worker.cmd`"" -Encoding ascii
W "startup entries written"

# 7) task queue folder with restricted ACL
$cc = 'C:\Users\Public\agent-cc'
foreach ($d in @($cc, "$cc\jobs", "$cc\out", "$cc\state")) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
$acl = New-Object System.Security.AccessControl.DirectorySecurity
$acl.SetAccessRuleProtection($true, $false)
foreach ($s in @('S-1-5-18','S-1-5-32-544', (Get-LocalUser $MainUser -EA SilentlyContinue).SID.Value, $sid)) {
  if ($s) {
    $id = New-Object System.Security.Principal.SecurityIdentifier($s)
    $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($id,'FullControl','ContainerInherit,ObjectInherit','None','Allow')))
  }
}
$acl.SetOwner((New-Object System.Security.Principal.SecurityIdentifier((Get-LocalUser $MainUser).SID.Value)))
Set-Acl -LiteralPath $cc -AclObject $acl
Copy-Item "$PSScriptRoot\files\worker.ps1" "$cc\worker.ps1" -Force -EA SilentlyContinue
if (-not (Test-Path "$cc\worker.ps1")) { W "WARN: worker.ps1 not found next to script - copy files\worker.ps1 manually" }
Set-Content "$cc\worker.cmd" "@echo off`r`npowershell -NoProfile -ExecutionPolicy Bypass -File `"$cc\worker.ps1`"" -Encoding ascii
if (Test-Path "$PSScriptRoot\files\mxc-job.mjs") { Copy-Item "$PSScriptRoot\files\mxc-job.mjs" "$mainHome\.deepai-code\tools\mxc-job.mjs" -Force -EA SilentlyContinue }
W "task queue ready: C:\Users\Public\agent-cc"

# 8) optional: clone Telegram session (tdata without cache)
if ($CloneTelegram) {
  $src = "$mainHome\AppData\Roaming\Telegram Desktop\tdata"
  $dst = "$agentHome\AppData\Roaming\Telegram Desktop\tdata"
  if (Test-Path $src) {
    robocopy.exe $src $dst /E /XD "$src\user_data" "$src\emoji" "$src\dictionaries" "$src\dumps" "$src\temp" /R:2 /W:2 /NFL /NDL | Out-Null
    $acl2 = Get-Acl $dst; $acl2.SetOwner($ag); Set-Acl -LiteralPath $dst -AclObject $acl2
    Set-Content "$agentHome\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\Telegram.cmd" "@echo off`r`nstart `"`" `"$mainHome\AppData\Roaming\Telegram Desktop\Telegram.exe`"" -Encoding ascii
    W "Telegram session cloned (tdata, no cache)"
  } else { W "Telegram tdata not found - skip" }
}

W "=== DONE ==="
W "Next: Win+L -> 'Other user' -> log in as '$AgentUser' once."
W "The session stays active in the background afterwards. Switch back with Win+L."
Write-Host "OK. Log: $log"
Write-Host "Next: Win+L -> Other user -> $machine\$AgentUser (your password), then switch back."
