# CPU seconds since the previous sample on a disposable Windows CI worker.
# Run in the build's tests directory. No command lines or window titles.
param(
  [Parameter(Mandatory=$true)][string]$StopFile,
  [ValidateRange(1,60)][int]$Seconds = 5,
  [switch]$ShowNames
)
$ErrorActionPreference = 'Stop'
$clock = [Diagnostics.Stopwatch]::StartNew()
$end = [IO.Path]::GetFullPath($StopFile)
$prev = @{}
$last = 0.0
$stamp = [DateTime]::MaxValue
while ($clock.Elapsed.TotalHours -lt 1) {
  $t = $clock.Elapsed.TotalSeconds
  $utc = [DateTime]::UtcNow
  $sum = $pipes = 0.0
  $n = $live = $miss = 0
  $next = @{}
  $cost = @{}
  $roles = @{}
  # The native test helpers write their Windows PID plus 2^22. A stale
  # PID file must not label a process born after the file was written.
  $files = Get-ChildItem 'log/server/*.pid','log/*/server/*.pid' -ErrorAction SilentlyContinue
  foreach ($f in $files) {
    if ($f.BaseName -notmatch '^[a-z0-9_]+$') { continue }
    try {
      $id = [int][IO.File]::ReadAllText($f.FullName) - 4194304
      if ($id -gt 0) { $roles[$id] = $f }
    } catch { continue }
  }
  foreach ($p in [Diagnostics.Process]::GetProcesses()) {
    try {
      if (!$p.Id) { continue }
      $born = $p.StartTime.ToUniversalTime()
      $key = "$($p.Id)/$($born.Ticks)"
      $cpu = $p.TotalProcessorTime.TotalSeconds
      $next[$key] = $cpu
      if ($prev.ContainsKey($key)) { $cpu -= $prev[$key] }
      elseif ($born -lt $stamp) { continue }
      $name = $p.ProcessName
      if ($name -eq 'servers') {
        $sum += $cpu
        $n++
        $f = $roles[$p.Id]
        if ($f -and $f.LastWriteTimeUtc -ge $born) {
          $name = $f.BaseName
          if ($name -match '_sock(ctrl|data|filt)') {
            $pipes += $cpu
            $live++
          }
        }
      }
      elseif (!$ShowNames -and $name -notmatch '^(curl|perl|libtests|units|tunits|sh|bash|tasklist|python|powershell)$') {
        $name = 'other'
      }
      if ($cpu -gt 0) {
        $cost["$($name -replace '[^a-zA-Z0-9_.-]','_')/$($p.Id)"] = $cpu
      }
    } catch { $miss++ }
    finally { $p.Dispose() }
  }
  if (!$prev.Count) {
    "CPU_BEGIN utc=$($utc.ToString('o')) observer=$PID lp=$([Environment]::ProcessorCount)"
  } else {
    $top = foreach ($x in ($cost.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 10)) {
      "$($x.Key)=$([math]::Round($x.Value,3))"
    }
    $ms = [math]::Round(($clock.Elapsed.TotalSeconds - $t) * 1000)
    "CPU utc=$($utc.ToString('o')) dt=$([math]::Round($t-$last,3)) scan_ms=$ms missed=$miss servers=$n cpu=$([math]::Round($sum,4)) pipes=$live pipe_cpu=$([math]::Round($pipes,4)) top=$($top -join ' ')"
  }
  if ([IO.File]::Exists($end)) { break }
  $prev = $next
  $stamp = $utc
  $last = $t
  while (($clock.Elapsed.TotalSeconds - $t) -lt $Seconds -and ![IO.File]::Exists($end)) {
    [Threading.Thread]::Sleep(200)
  }
}
"CPU_END observer_s=$([Diagnostics.Process]::GetCurrentProcess().TotalProcessorTime.TotalSeconds)"
