# Task queue worker - runs inside the agent's session.
# Watches C:\Users\Public\agent-cc\jobs for *.job (plain cmd) and *.isojob (MXC isolation).
$ErrorActionPreference = 'Continue'
$root  = Split-Path -Parent $MyInvocation.MyCommand.Path
$jobs  = Join-Path $root 'jobs'
$out   = Join-Path $root 'out'
$state = Join-Path $root 'state'
foreach ($d in @($jobs, $out, $state)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
$log = Join-Path $state 'worker.log'
function W($m) { ((Get-Date).ToString('HH:mm:ss') + ' ' + ($m | Out-String).TrimEnd()) | Out-File $log -Append -Encoding utf8 }
Set-Content (Join-Path $state 'worker.pid') $PID
W ("worker started pid=" + $PID + " user=" + $env:USERNAME + " session=" + (Get-Process -Id $PID).SessionId)

$node   = 'C:\Users\User\.deepai-code\tools\node24\node.exe'
$mxcJob = Join-Path $root 'mxc-job.mjs'
if (-not (Test-Path $mxcJob)) { $mxcJob = "C:\Users\User\.deepai-code\tools\mxc-job.mjs" }

while ($true) {
  try {
    $job = Get-ChildItem $jobs -Filter *.isojob -EA SilentlyContinue | Sort-Object LastWriteTime | Select-Object -First 1
    $isIso = [bool]$job
    if (-not $job) { $job = Get-ChildItem $jobs -Filter *.job -EA SilentlyContinue | Sort-Object LastWriteTime | Select-Object -First 1 }
    if ($job) {
      $id = $job.BaseName
      $res = Join-Path $out ($id + '.out')
      $cmd = (Get-Content $job.FullName -Raw -EA SilentlyContinue); if ($null -eq $cmd) { $cmd = '' }
      W ("job: " + $id + $(if ($isIso) { ' [iso]' } else { '' }))
      $sw = [Diagnostics.Stopwatch]::StartNew()
      if ($isIso -and (Test-Path $node) -and (Test-Path $mxcJob)) {
        $tmp = Join-Path $state ($id + '.cmd'); Set-Content $tmp $cmd -Encoding ascii
        $p = Start-Process -FilePath $node -ArgumentList @($mxcJob, $tmp) -PassThru -NoNewWindow `
             -RedirectStandardOutput $res -RedirectStandardError ($res + '.err')
      } else {
        $p = Start-Process -FilePath 'cmd.exe' -ArgumentList @('/c', $cmd + ' ') -PassThru -NoNewWindow `
             -RedirectStandardOutput $res -RedirectStandardError ($res + '.err')
      }
      $deadline = (Get-Date).AddMinutes(30)
      while (-not $p.HasExited -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 1 }
      $sw.Stop()
      W ("job done: " + $id + " (" + [math]::Round($sw.Elapsed.TotalSeconds,1) + " s)")
      Set-Content (Join-Path $out ($id + '.done')) ("finished in " + [math]::Round($sw.Elapsed.TotalSeconds,1) + " s; output: " + $res)
      Remove-Item $job.FullName -Force -EA SilentlyContinue
    }
    Set-Content (Join-Path $state 'worker.heartbeat') (Get-Date).ToString('o')
  } catch { W ("loop error: " + $_.Exception.Message) }
  Start-Sleep -Seconds 2
}
