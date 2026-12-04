<#
strays_win.ps1 [-All] [-MinAge MIN] [-Stop] -- the Windows-side supervisor
check for STRAY processes of the kbool test machinery: one pass over
Win32_Process that sees EVERY cygwin runtime at once (Git-bash, MSYS2,
Cygwin). strays.sh sees only the runtime of the bash that runs it and decides
"orphan" from cygwin sessions; this script is the coarse cross-runtime view a
supervisor (a person, or the agent that started workers) runs after a worker
ended or dropped (2026-10-16: 8 orphaned fork-storm workers and a ktests tree
ran ~5 h unnoticed).

  strays_win.ps1                 the marker processes older than -MinAge
                                 minutes (default 30), plus a count line
  strays_win.ps1 -All            every marker process, any age
  strays_win.ps1 -MinAge 10      a shorter age limit
  strays_win.ps1 -Stop           Stop-Process every marker process older than
                                 -MinAge: run it ONLY when nothing of yours
                                 is running (no agent, no gate, no sweep) --
                                 a live long run is older than the limit too

WHICH PROCESSES. Only processes whose image lies in a cygwin runtime (the
directory of the exe holds msys-2.0.dll or cygwin1.dll), never this process
or its ancestors, never a command line that names this script, never an
agent tool shell (a command line with shell-snapshots). Of those, the ones
whose command line carries a marker of strays.sh: ktests.sh, ktest_runner,
`run_test "`, forkstorm-worker:, kt_iso, __KT_END_, or the repo root (this
file's ..\..) as a whole path component in any spelling (C:\..., C:/...,
/c/..., /cygdrive/c/...; no case).

COLUMNS. Pid, Ppid (Windows), AgeMin, Runtime (the runtime's root directory),
Orphan, Cmd. Orphan = the Windows parent is gone or younger than the process.
It is ADVISORY ONLY: under cygwin a process's Windows parent is often a
short-lived exec stub, so live work looks orphaned. -Stop goes by age, not
by that column. For the exact cygwin rule run strays.sh under each bash.
#>
param([switch]$Stop, [switch]$All, [int]$MinAge = 30)

$ErrorActionPreference = 'Stop'

# the repo root and its spellings, as strays.sh builds them
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path.TrimEnd('\')
$paths = @($root, ($root -replace '\\', '/'))
if ($root -match '^([A-Za-z]):\\(.*)$') {
  $d = $Matches[1].ToLower(); $rest = $Matches[2] -replace '\\', '/'
  $paths += @("/$d/$rest", "/cygdrive/$d/$rest")
}
$marks = @('ktests.sh', 'ktest_runner', 'run_test "', 'forkstorm-worker:', 'kt_iso', '__KT_END_')

function Test-Marker([string]$cl) {
  foreach ($k in $marks) {
    if ($cl.IndexOf($k, [StringComparison]::Ordinal) -ge 0) { return $true }
  }
  # the repo path as a whole component: followed by / \ a space, a quote or the end
  foreach ($m in $paths) {
    $i = 0
    while (($i = $cl.IndexOf($m, $i, [StringComparison]::OrdinalIgnoreCase)) -ge 0) {
      $j = $i + $m.Length
      if ($j -ge $cl.Length -or '/\ "'''.IndexOf($cl[$j]) -ge 0) { return $true }
      $i = $j
    }
  }
  return $false
}

# a cygwin runtime = the exe's directory holds the runtime DLL; its root is
# that directory without a trailing \usr\bin or \bin
$rtCache = @{}
function Get-Runtime([string]$exe) {
  if (-not $exe) { return $null }
  $dir = Split-Path -Parent $exe
  if ($rtCache.ContainsKey($dir)) { return $rtCache[$dir] }
  $rt = $null
  if ((Test-Path -LiteralPath (Join-Path $dir 'msys-2.0.dll')) -or
      (Test-Path -LiteralPath (Join-Path $dir 'cygwin1.dll'))) {
    $rt = $dir -replace '\\usr\\bin$', '' -replace '\\bin$', ''
  }
  $rtCache[$dir] = $rt
  return $rt
}

$procs = Get-CimInstance Win32_Process
$byId = @{}
foreach ($p in $procs) { $byId[[int]$p.ProcessId] = $p }

# this process and its ancestors are never listed
$self = @{}
$q = [int]$PID; $n = 0
while ($byId.ContainsKey($q) -and -not $self.ContainsKey($q) -and $n++ -lt 500) {
  $self[$q] = $true
  $q = [int]$byId[$q].ParentProcessId
}

$now = Get-Date
$hits = foreach ($p in $procs) {
  if ($self.ContainsKey([int]$p.ProcessId)) { continue }
  $rt = Get-Runtime ([string]$p.ExecutablePath)
  if (-not $rt) { continue }
  $cl = [string]$p.CommandLine
  if ($cl -like '*strays_win.ps1*' -or $cl -like '*shell-snapshots*') { continue }
  if (-not (Test-Marker $cl)) { continue }
  $pp = [int]$p.ParentProcessId
  $parentAlive = $byId.ContainsKey($pp) -and ($byId[$pp].CreationDate -le $p.CreationDate)
  $one = ($cl -replace '\s+', ' ').Trim()
  [pscustomobject]@{
    Pid     = [int]$p.ProcessId
    Ppid    = $pp
    AgeMin  = [int]($now - $p.CreationDate).TotalMinutes
    Runtime = $rt
    Orphan  = -not $parentAlive
    Cmd     = $one.Substring(0, [Math]::Min(110, $one.Length))
  }
}
$hits = @($hits)
$old = @($hits | Where-Object { $_.AgeMin -ge $MinAge })

"kbool processes: $($hits.Count) total, $(@($hits | Where-Object Orphan).Count) without a Windows parent (advisory), $($old.Count) older than $MinAge min"
$show = if ($All) { $hits } else { $old }
if ($show.Count -gt 0) { $show | Format-Table -AutoSize | Out-String -Width 220 }

if ($Stop) {
  $failed = @()
  foreach ($k in $old) {
    try { Stop-Process -Id $k.Pid -Force -ErrorAction Stop } catch { $failed += $k.Pid }
  }
  "stopped: $($old.Count - $failed.Count) of $($old.Count)"
  if ($failed.Count -gt 0) { "NOT stopped: $($failed -join ' ')"; exit 1 }
}
exit 0
