# Keep the raw trace on the ephemeral runner. No settings changes.
$ErrorActionPreference = 'Stop'
$state = Get-MpComputerStatus
$state | Select-Object AMRunningMode, AMProductVersion, RealTimeProtectionEnabled, OnAccessProtectionEnabled, AntivirusEnabled, AMServiceEnabled | Format-List
Get-CimInstance -ClassName Win32_Process -Filter "name='MsMpEng.exe'" |
    Select-Object Name, KernelModeTime, UserModeTime, ReadTransferCount, WriteTransferCount | Format-List
if (!$state.RealTimeProtectionEnabled) { return }
$dir = (Get-Command Get-MpPerformanceReport).Module.ModuleBase
$profilePath = Join-Path $dir 'MSFT_MpPerformanceRecording.wprp'
$trace = Join-Path $env:RUNNER_TEMP 'curl-check.etl'
$session = "CurlCheck$PID"
& wpr.exe -start "$profilePath!Scans.Light" -filemode -instancename $session
if ($LASTEXITCODE) { throw 'No scan trace' }
try {
    git archive --format=zip -o "$env:RUNNER_TEMP\files.zip" HEAD
    tar.exe -tf "$env:RUNNER_TEMP\files.zip" | Measure-Object -Line
    Start-Sleep -Seconds 2
}
finally {
    & wpr.exe -stop $trace -instancename $session
    if ($LASTEXITCODE) { throw 'Cannot finish trace' }
}
$r = Get-MpPerformanceReport -Path $trace -TopProcesses 40 -TopScans 10 -Overview -Raw
$r.Overview.PSObject.Properties | Where-Object { $_.Value -is [ValueType] } | Format-Table Name,Value
$r.TopProcesses | Measure-Object -Property Count,TotalDuration -Sum
$r.TopScans | Select-Object StartTime,EndTime,Duration | Format-Table
