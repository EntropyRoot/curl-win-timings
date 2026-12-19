# A short reference interval between passes. During the plain runs the only
# measurements outside the test job are a snapshot at each end.
param([ValidateSet('reference','begin','end')] [string]$Mode, [string]$Prefix)
$ErrorActionPreference = 'Stop'

function Read-Engine {
    $p = Get-CimInstance -ClassName Win32_Process -Filter "name='MsMpEng.exe'"
    if (!$p -or @($p).Count -ne 1) { return @{utc=[DateTime]::UtcNow.ToFileTimeUtc()} }
    return @{utc=[DateTime]::UtcNow.ToFileTimeUtc(); pid=$p.ProcessId
        cpu=([int64]$p.KernelModeTime + [int64]$p.UserModeTime)}
}

if ($Mode -eq 'reference') {
    $first = Read-Engine
    Start-Sleep -Seconds 10
    $last = Read-Engine
    @($first,$last) | ConvertTo-Json -Compress | Set-Content -Encoding Ascii "$Prefix.reference.json"
    exit 0
}
if ($Mode -eq 'end') { $r = Read-Engine }
$s = Get-MpComputerStatus
if ($Mode -eq 'begin') { $r = Read-Engine }
foreach ($name in @('AMRunningMode','AMProductVersion','AMEngineVersion',
        'AntivirusSignatureVersion','RealTimeProtectionEnabled','OnAccessProtectionEnabled',
        'BehaviorMonitorEnabled','AntivirusEnabled','AMServiceEnabled')) {
    $r[$name] = $s.$name
}
$r | ConvertTo-Json -Compress | Set-Content -Encoding Ascii "$Prefix.$Mode.json"
Write-Host "$Mode RTP=$($r.RealTimeProtectionEnabled) OnAccess=$($r.OnAccessProtectionEnabled)"
