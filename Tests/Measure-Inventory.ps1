#Requires -Version 7.4
# Synthetic metadata only. This measures the local merge, including default
# sorting. It does not load the window, the Graph SDK or the user's settings.
[CmdletBinding()]
param(
    [ValidateRange(1, 100000)][int]$Size = 2000,
    [ValidateRange(1, 100)][int]$Warmups = 3,
    [ValidateRange(1, 1000)][int]$Trials = 12,
    [string]$ModulePath = (Join-Path (Split-Path $PSScriptRoot) 'M365Workbench.Core.psm1')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module -Name $ModulePath -Force

# Use the same complete, reverse-ordered records on every run. Keep fixture
# construction and full snapshot hashing outside the timed section.
$stamp = [DateTimeOffset]::Parse('2026-11-04T12:00:00Z')
$users = @{}
$devices = @(foreach ($i in $Size..1) {
    $id = '11111111-1111-4111-8111-{0:d12}' -f $i
    $users[$id] = @([pscustomobject]@{
        id='44444444-4444-4444-8444-444444444444'
        displayName='Demo User'
        userPrincipalName='demo@contoso.com'
    })
    [pscustomobject]@{
        id=$id
        azureADDeviceId=('22222222-2222-4222-8222-{0:d12}' -f $i)
        operatingSystem='Windows'
        deviceName=('DEMO-DEVICE-{0:d5}' -f $i)
        model='Demo'
        manufacturer='Contoso'
        osVersion='10.0.26000'
        serialNumber=('DEMO-SERIAL-{0:d5}' -f $i)
        complianceState='compliant'
        lastSyncDateTime=$stamp
        isEncrypted=$true
        enrolledDateTime=$stamp
        managementAgent='mdm'
        managedDeviceOwnerType='company'
        deviceEnrollmentType='windowsAutoEnrollment'
    }
})
$inputs = @{
    ManagedDevices = $devices
    PrimaryUsersByManagedDeviceId = $users
    LapsMetadata = @(foreach ($device in $devices) {
        [pscustomobject]@{
            id=$device.azureADDeviceId
            deviceName=$device.deviceName
            lastBackupDateTime=$stamp
            refreshDateTime=$stamp
        }
    })
    BitLockerMetadata = @(foreach ($i in $Size..1) {
        [pscustomobject]@{
            id=('33333333-3333-4333-8333-{0:d12}' -f $i)
            deviceId=$devices[$Size-$i].azureADDeviceId
            createdDateTime=$stamp
            volumeType='operatingSystemVolume'
        }
    })
    EntraDevices = @(foreach ($i in $Size..1) {
        [pscustomobject]@{
            id=('55555555-5555-4555-8555-{0:d12}' -f $i)
            deviceId=$devices[$Size-$i].azureADDeviceId
            operatingSystem='Windows'
            displayName=$devices[$Size-$i].deviceName
            accountEnabled=$true
            trustType='AzureAd'
            approximateLastSignInDateTime=$stamp
        }
    })
}

$times = [double[]]::new($Trials)
$allocated = [double[]]::new($Trials)
$hash = $null
for ($i = -$Warmups; $i -lt $Trials; $i++) {
    $before = [GC]::GetAllocatedBytesForCurrentThread()
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $rows = @(Merge-IntuneLapsDeviceData @inputs)
    $watch.Stop()
    $bytes = [GC]::GetAllocatedBytesForCurrentThread() - $before
    if ($rows.Count -ne $Size -or $rows[0].PrimaryUser -ne 'Demo User' -or
        -not $rows[0].LapsAvailable -or -not $rows[0].BitLockerAvailable) {
        throw 'The benchmark did not produce the complete fixture.'
    }
    if ($i -eq -$Warmups -or $i -eq $Trials - 1) {
        $json = ConvertTo-Json -InputObject $rows -Depth 7 -Compress -WarningAction Stop
        $digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($json)))
        $json = $null
        if ($hash -and $hash -ne $digest) { throw 'The inventory snapshot changed between trials.' }
        $hash = $digest
    }
    $rows = $null
    if ($i -ge 0) {
        $times[$i] = $watch.Elapsed.TotalMilliseconds
        $allocated[$i] = $bytes / 1MB
    }
}
function Get-Median([double[]]$Samples) {
    $ordered = @($Samples | Sort-Object)
    $mid = [int][math]::Floor(($ordered.Count - 1) / 2)
    [math]::Round(($ordered[$mid] + $ordered[$ordered.Count - 1 - $mid]) / 2, 3)
}

[pscustomobject]@{
    Rows = $Size
    Warmups = $Warmups
    Trials = $Trials
    MedianMs = Get-Median $times
    P90Ms = [math]::Round(@($times | Sort-Object)[[math]::Ceiling(0.9 * $Trials) - 1], 3)
    MedianAllocatedMiB = Get-Median $allocated
    SnapshotSha256 = $hash
}
