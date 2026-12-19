# Read the default state. Only counters and aggregated scan timings leave the VM.
param([ValidateSet('begin','end')] [string]$Mode, [string]$Prefix)
$ErrorActionPreference = 'Stop'
$session = 'CurlSuite' + [IO.Path]::GetFileName($Prefix).Replace('-','')
$trace = Join-Path $env:RUNNER_TEMP "$session.etl"
$marker = Join-Path $env:RUNNER_TEMP "$session.started"

function Save-State {
    $state = [ordered]@{}
    try {
        $s = Get-MpComputerStatus
        foreach ($name in @('AMRunningMode','AMProductVersion','AMEngineVersion',
                'AntivirusSignatureVersion','RealTimeProtectionEnabled','OnAccessProtectionEnabled',
                'BehaviorMonitorEnabled','AntivirusEnabled','AMServiceEnabled')) {
            $state[$name] = $s.$name
        }
    } catch { $state.statusUnavailable = $true }
    try {
        $p = Get-CimInstance -ClassName Win32_Process -Filter "name='MsMpEng.exe'"
        if ($p) {
            $state.pid = $p.ProcessId
            $state.cpu = [int64]$p.KernelModeTime + [int64]$p.UserModeTime
        }
    } catch { $state.cimUnavailable = $true }
    $state.utc = [DateTime]::UtcNow.ToFileTimeUtc()
    $state | ConvertTo-Json -Compress | Set-Content -Encoding Ascii "$Prefix.$Mode.json"
    Write-Host "$Mode RTP=$($state.RealTimeProtectionEnabled) OnAccess=$($state.OnAccessProtectionEnabled)"
}

function Read-Scans([string]$label, [datetime]$lo, [datetime]$hi) {
    $r = Get-MpPerformanceReport -Path $trace -MinEndTime $lo -MaxStartTime $hi -TopProcesses 256 -TopScans 12 -Raw -Overview
    $sum = [ordered]@{from = $lo.ToFileTime(); to = $hi.ToFileTime(); rows = @($r.TopProcesses).Count}
    $sum.start = $r.Overview.StartTime
    $sum.end = $r.Overview.EndTime
    $sum.top = @($r.TopScans | Select-Object StartTime,EndTime,Duration)
    $classes = @{}
    foreach ($p in $r.TopProcesses) {
        $key = ([string]$p.ProcessPath -split '[\\/]' | Select-Object -Last 1).ToLowerInvariant()
        if ($key -notin @('perl.exe','sh.exe','bash.exe','curl.exe','libtests.exe','units.exe',
                'tstunnel.exe','stunnel.exe','servers.exe','tasklist.exe','cmake.exe','ninja.exe',
                'ssh.exe','sshd.exe','rm.exe','cat.exe','kill.exe','system')) { $key = 'other' }
        if (!$classes.ContainsKey($key)) { $classes[$key] = @{n=0; ticks=0L; max=0L} }
        $item = $classes[$key]
        $item.n += [int]$p.Count
        $item.ticks += [int64]$p.TotalDuration
        $item.max = [Math]::Max([int64]$item.max, [int64]$p.MaxDuration)
    }
    $sum.groups = $classes
    $sum | ConvertTo-Json -Compress -Depth 6 | Set-Content -Encoding Ascii "$Prefix.$label.json"
    Write-Host "$label process groups=$($sum.rows) top scans=$($sum.top.Count)"
}

if ($Mode -eq 'begin') {
    Save-State
    try {
        $dir = (Get-Command Get-MpPerformanceReport).Module.ModuleBase
        $profilePath = Join-Path $dir 'MSFT_MpPerformanceRecording.wprp'
        & wpr.exe -start "$profilePath!Scans.Light" -filemode -instancename $session
        if (!$LASTEXITCODE) { Set-Content $marker 'started' }
    } catch { Write-Warning "Recording unavailable ($($_.Exception.GetType().Name))" }
    exit 0
}
if (Test-Path -LiteralPath $marker) {
    & wpr.exe -stop $trace -instancename $session
}
Save-State
if (Test-Path -LiteralPath $trace) {
    try {
        $q = Import-Csv "$Prefix.cpu"
        $first = $q[0]
        $origin = [int64]$first.utc - [int64]([double]$first.after_s * 1e7)
        $last = [int64]$q[-1].utc
        $client = Import-Csv "$Prefix.csv" | Where-Object { $_.name -in @('curl.exe','libtests.exe') } |
            ForEach-Object { [double]$_.end_s } | Measure-Object -Maximum
        $cut = $origin + [int64]($client.Maximum * 1e7)
        Read-Scans 'scans' ([datetime]::FromFileTime($origin)) ([datetime]::FromFileTime($last))
        if ($client.Count) {
            Read-Scans 'tail' ([datetime]::FromFileTime($cut)) ([datetime]::FromFileTime($last))
        }
    } catch {
        Write-Warning "Scan report unavailable at line $($_.InvocationInfo.ScriptLineNumber) ($($_.Exception.GetType().Name))"
    } finally {
        Remove-Item -LiteralPath $trace -Force
    }
}
exit 0
